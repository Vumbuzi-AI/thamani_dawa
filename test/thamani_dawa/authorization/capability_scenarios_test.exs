defmodule ThamaniDawa.Authorization.CapabilityScenariosTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Ecto.Query
  import Plug.Test
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Authorization.{Catalog, UserOrgRole}
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.Plugs.{RequireCapability, RequirePackerCapability}

  setup do
    Repo.clear_audit_actor()
    on_exit(fn -> Repo.clear_audit_actor() end)
    :ok
  end

  test "A: admins and superadmins receive every capability for their modules" do
    org = organization_fixture(%{operating_models: [:manufacturer, :distributor]})
    admin = user_fixture(%{organization_id: org.id})
    scope = Authorization.scope_for_user(admin)

    expected = Catalog.admin_capabilities([:manufacturer, :distributor])

    assert MapSet.equal?(scope.capabilities, MapSet.new(expected))
    assert Authorization.can?(scope, :mfg_batch_complete)
    assert Authorization.can?(scope, :dist_billing)
    assert Authorization.can?(scope, :integrations_manage)
    assert Authorization.can?(scope, :org_roles_manage)

    superadmin = superadmin_fixture()
    superadmin_scope = Authorization.scope_for_user(superadmin)

    assert MapSet.equal?(superadmin_scope.capabilities, MapSet.new(Catalog.keys()))
  end

  test "B: unknown keys, inactive users and unrelated modules are denied by default" do
    org = organization_fixture(%{operating_models: [:pharmacy, :laboratory]})
    admin = user_fixture(%{organization_id: org.id})
    scope = Authorization.scope_for_user(admin)

    refute Authorization.can?(scope, :mfg_view)
    refute Authorization.can?(scope, :dist_view)
    refute Authorization.can?(scope, :not_a_capability)
    refute Authorization.can?(scope, "not.a.capability")
    refute Authorization.can?(nil, :mfg_view)
    assert Authorization.authorize(scope, :mfg_batch_complete) == {:error, :forbidden}

    inactive =
      admin
      |> Ecto.Changeset.change(is_active: false)
      |> Repo.update!()

    refute Authorization.can?(Authorization.scope_for_user(inactive), :org_team_view)
  end

  test "C: scopes load role assignments and role edits fresh from the database" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin = user_fixture(%{organization_id: org.id})
    admin_scope = Authorization.scope_for_user(admin)
    staff = staff_without_roles(org, :manufacturer)

    refute Authorization.can?(Authorization.scope_for_user(staff), :mfg_view)

    {:ok, printer} =
      Authorization.create_role(admin_scope, %{
        "name" => "Printer",
        "capabilities" => ["mfg.view", "mfg.labels.print"]
      })

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [printer.id])

    scope = Authorization.scope_for_user(staff)
    assert Authorization.can?(scope, :mfg_labels_print)
    assert Authorization.can?(scope, :mfg_view)

    assert {:ok, _updated} =
             Authorization.update_role(admin_scope, printer, %{"capabilities" => ["mfg.view"]})

    scope = Authorization.scope_for_user(staff)
    assert Authorization.can?(scope, :mfg_view)
    refute Authorization.can?(scope, :mfg_labels_print)

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [])

    refute Authorization.can?(Authorization.scope_for_user(staff), :mfg_view)
  end

  test "D: stored dotted strings round-trip and implied reads are expanded" do
    assert Catalog.normalize("mfg.shipment.dispatch") == :mfg_shipment_dispatch
    assert Catalog.key_string(:mfg_shipment_dispatch) == "mfg.shipment.dispatch"

    assert MapSet.new(Catalog.expand([:mfg_shipment_dispatch])) ==
             MapSet.new([:mfg_shipment_dispatch, :mfg_shipment_prepare, :mfg_view])

    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    staff = staff_without_roles(org, :manufacturer)

    {:ok, dispatcher} =
      Authorization.create_role(admin_scope, %{
        "name" => "Dispatcher",
        "capabilities" => ["mfg.shipment.dispatch"]
      })

    assert MapSet.new(dispatcher.capabilities) ==
             MapSet.new(["mfg.shipment.dispatch", "mfg.shipment.prepare", "mfg.view"])

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [dispatcher.id])
    scope = Authorization.scope_for_user(staff)

    assert Authorization.can?(scope, :mfg_shipment_dispatch)
    assert Authorization.can?(scope, :mfg_shipment_prepare)
    assert Authorization.can?(scope, :mfg_view)
  end

  test "E: delegation cannot grant capabilities the actor does not hold" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    actor = staff_without_roles(org, :manufacturer)
    other = staff_without_roles(org, :manufacturer)

    {:ok, manager} = create_role(admin_scope, "Manager", [:org_roles_manage])
    {:ok, completer} = create_role(admin_scope, "Completer", [:mfg_batch_complete])

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, actor, [manager.id])
    actor_scope = Authorization.scope_for_user(actor)

    assert Authorization.can?(actor_scope, :org_roles_manage)
    refute Authorization.can?(actor_scope, :mfg_batch_complete)

    assert Authorization.create_role(actor_scope, %{
             "name" => "Too Powerful",
             "capabilities" => ["mfg.batch.complete"]
           }) == {:error, :cannot_grant_unheld_capability}

    assert Authorization.create_role(actor_scope, %{
             "name" => "Unknown",
             "capabilities" => ["not.a.capability"]
           }) == {:error, :unknown_capability}

    assert Authorization.assign_roles(actor_scope, other, [completer.id]) ==
             {:error, :cannot_grant_unheld_capability}
  end

  test "F: users cannot edit their own roles or assign a superadmin role" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    staff = staff_without_roles(org, :manufacturer)

    assert Authorization.assign_roles(admin_scope, admin_scope.user, []) ==
             {:error, :cannot_edit_self}

    {:ok, superadmin_role} = create_role(admin_scope, "Superadmin", [:mfg_view])

    assert Authorization.assign_roles(admin_scope, staff, [superadmin_role.id]) ==
             {:error, :superadmin_not_assignable}
  end

  test "G: the last holder of roles management cannot lose it" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    manager_user = staff_without_roles(org, :manufacturer)
    other_manager = staff_without_roles(org, :manufacturer)

    {:ok, manager_role} = create_role(admin_scope, "Manager", [:org_roles_manage])

    assert {:ok, _assigned} =
             Authorization.assign_roles(admin_scope, manager_user, [manager_role.id])

    assert Authorization.assign_roles(admin_scope, manager_user, []) ==
             {:error, :last_roles_manager}

    assert {:ok, _assigned} =
             Authorization.assign_roles(admin_scope, other_manager, [manager_role.id])

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, manager_user, [])
  end

  test "H: protected presets cannot be deleted and custom role deletion is audited" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    protected = find_or_create_preset_role(org.id, :organization_admin, [:manufacturer])

    assert Authorization.delete_role(admin_scope, protected) == {:error, :protected_role}

    staff = staff_without_roles(org, :manufacturer)
    {:ok, printer} = create_role(admin_scope, "Printer", [:mfg_view])
    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [printer.id])
    assert {:ok, _deleted} = Authorization.delete_role(admin_scope, printer)

    assert Authorization.assigned_role_ids(staff) == []
    assert Enum.all?(Authorization.list_roles(org.id), &(&1.id != printer.id))

    [audit | _] = audits(org, "role_deleted")

    assert audit.user_id == admin_scope.user.id
    assert audit.table_name == "org_roles"
    assert audit.record_id == printer.id
    assert audit.previous_state["capabilities"] || audit.previous_state[:capabilities]
  end

  test "I: role, assignment and mobile capability changes carry before/after audit state" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    staff = staff_without_roles(org, :manufacturer)

    {:ok, printer} = create_role(admin_scope, "Printer", [:mfg_view])

    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [printer.id])

    [created] = audits(org, "role_created")
    assert created.user_id == admin_scope.user.id
    assert created.new_state["name"] || created.new_state[:name]

    [assigned] = audits(org, "role_assigned")
    assert assigned.record_id == staff.id
    assert assigned.previous_state["roles"] || assigned.previous_state[:roles] == []

    packer =
      mobile_user_fixture(org.id, %{
        "capabilities" => ["mfg.view"]
      })

    Repo.put_audit_actor(admin_scope.user)

    assert {:ok, updated} =
             Distributor.update_mobile_user(packer, %{
               "capabilities" => ["mfg.view", "mfg.aggregate.shipper"]
             })

    [changed] = audits(org, "mobile_capabilities_changed")

    assert changed.user_id == admin_scope.user.id
    assert changed.record_id == updated.id
    assert changed.table_name == "distributor_mobile_users"

    assert changed.previous_state["capabilities"] ||
             changed.previous_state[:capabilities] == ["mfg.view"]

    assert changed.new_state["capabilities"] || changed.new_state[:capabilities]
  end

  test "J: sensitive context functions, exports and their plugs require capabilities" do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    admin_scope = scope_for_org_admin(org)
    staff = staff_without_roles(org, :manufacturer)
    {:ok, viewer} = create_role(admin_scope, "Viewer", [:mfg_view])
    assert {:ok, _assigned} = Authorization.assign_roles(admin_scope, staff, [viewer.id])
    viewer_scope = Authorization.scope_for_user(staff)

    assert Manufacturing.complete_batch(viewer_scope, org.id, 1) == {:error, :forbidden}

    denied_conn = conn(:get, "/")
    denied_conn = Plug.Conn.assign(denied_conn, :current_scope, viewer_scope)
    denied_conn = RequireCapability.call(denied_conn, :mfg_labels_print)

    assert denied_conn.halted
    assert denied_conn.status == 403

    allowed_conn = conn(:get, "/")
    allowed_conn = Plug.Conn.assign(allowed_conn, :current_scope, admin_scope)
    allowed_conn = RequireCapability.call(allowed_conn, :mfg_labels_print)

    refute allowed_conn.halted

    assert :ok = Authorization.audit_export(admin_scope, "export_serials", 42)

    [audit | _] = audits(org, "export_serials")

    assert audit.user_id == admin_scope.user.id
    assert audit.table_name == "exports"
    assert audit.record_id == 42
  end

  test "K: packer capabilities are explicit and enforced per API action" do
    org = organization_fixture(%{operating_models: [:manufacturer]})

    packer =
      mobile_user_fixture(org.id, %{
        "capabilities" => ["mfg.view", "mfg.batch.parties.edit"]
      })

    assert Authorization.can_packer?(packer, :mfg_batch_parties_edit)
    assert Authorization.can_packer?(packer, :mfg_view)
    refute Authorization.can_packer?(packer, :mfg_batch_complete)
    assert Authorization.authorize_packer(packer, :mfg_batch_complete) == {:error, :forbidden}

    allowed_conn = conn(:post, "/")
    allowed_conn = Plug.Conn.put_private(allowed_conn, :phoenix_action, :parties)
    allowed_conn = Plug.Conn.assign(allowed_conn, :current_mobile_user, packer)

    allowed_conn =
      RequirePackerCapability.call(allowed_conn, %{
        parties: :mfg_batch_parties_edit,
        create_box: :mfg_aggregate_shipper
      })

    refute allowed_conn.halted

    denied_conn = conn(:post, "/")
    denied_conn = Plug.Conn.put_private(denied_conn, :phoenix_action, :create_box)
    denied_conn = Plug.Conn.assign(denied_conn, :current_mobile_user, packer)

    denied_conn =
      RequirePackerCapability.call(denied_conn, %{
        parties: :mfg_batch_parties_edit,
        create_box: :mfg_aggregate_shipper
      })

    assert denied_conn.halted
    assert denied_conn.status == 403

    unmapped_conn = conn(:post, "/")
    unmapped_conn = Plug.Conn.put_private(unmapped_conn, :phoenix_action, :unlisted_action)
    unmapped_conn = Plug.Conn.assign(unmapped_conn, :current_mobile_user, packer)
    unmapped_conn = RequirePackerCapability.call(unmapped_conn, %{parties: :mfg_view})

    assert unmapped_conn.halted
    assert unmapped_conn.status == 403

    changeset =
      MobileUser.changeset(%MobileUser{}, %{
        "name" => "Packer",
        "username" => "packer-#{System.unique_integer([:positive])}",
        "email" => "packer-#{System.unique_integer([:positive])}@example.com",
        "phone" => "0712000000",
        "capabilities" => ["not.a.capability"]
      })

    assert changeset.errors[:capabilities]

    empty =
      MobileUser.changeset(%MobileUser{}, %{
        "name" => "Packer",
        "username" => "packer-#{System.unique_integer([:positive])}",
        "email" => "packer-#{System.unique_integer([:positive])}@example.com",
        "phone" => "0712000000",
        "capabilities" => []
      })

    assert empty.errors[:capabilities]
  end

  defp scope_for_org_admin(org) do
    admin = user_fixture(%{organization_id: org.id})
    Authorization.scope_for_user(admin)
  end

  defp staff_without_roles(org, role) do
    user = staff_fixture(%{organization_id: org.id, role: role})

    Repo.delete_all(from ur in UserOrgRole, where: ur.user_id == ^user.id)

    user
  end

  defp create_role(scope, name, capabilities) do
    Authorization.create_role(scope, %{
      "name" => name,
      "capabilities" => Enum.map(capabilities, &Catalog.key_string/1)
    })
  end

  defp audits(org, action) do
    Repo.all(
      from a in AuditLog,
        where: a.organization_id == ^org.id and a.action == ^action,
        order_by: [desc: a.id]
    )
  end
end
