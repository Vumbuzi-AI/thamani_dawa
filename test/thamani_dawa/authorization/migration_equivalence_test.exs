defmodule ThamaniDawa.Authorization.MigrationEquivalenceTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.Authorization.{Catalog, OrgRole, Seed, UserOrgRole}
  alias ThamaniDawa.Repo

  @legacy_exclusions [
    :mfg_batch_complete,
    :org_team_view,
    :org_team_manage,
    :org_roles_manage,
    :org_settings,
    :dist_billing,
    :integrations_manage
  ]

  @packer_capabilities [
    :mfg_view,
    :mfg_aggregate_shipper,
    :mfg_aggregate_pallet,
    :mfg_batch_parties_edit
  ]

  @seed_tables [
    %{models: [:manufacturer], staff_role: :manufacturer},
    %{models: [:distributor], staff_role: :distributor},
    %{models: [:manufacturer, :distributor], staff_role: :manufacturer}
  ]

  test "seeding each supported model table produces the expected roles, assignments and packer access" do
    for %{models: models, staff_role: staff_role} <- @seed_tables do
      org = organization_fixture(%{operating_models: models})
      admin = user_fixture(%{organization_id: org.id})
      staff = staff_fixture(%{organization_id: org.id, role: staff_role})

      Repo.delete_all(from ur in UserOrgRole, where: ur.user_id == ^staff.id)

      packer =
        Repo.update!(
          Ecto.Changeset.change(
            mobile_user_fixture(org.id, %{"capabilities" => ["mfg.view"]}),
            capabilities: []
          )
        )

      Seed.seed_organization(org)

      expected_presets = Catalog.preset_keys_for(models)
      roles = Repo.all(from r in OrgRole, where: r.organization_id == ^org.id)

      assert MapSet.new(Enum.map(roles, &String.to_existing_atom(&1.preset_key))) ==
               MapSet.new(expected_presets)

      for preset <- expected_presets do
        role = Enum.find(roles, &(&1.preset_key == Atom.to_string(preset)))
        expected = Enum.map(Catalog.preset_capabilities(preset, models), &Catalog.key_string/1)

        assert MapSet.new(role.capabilities) == MapSet.new(expected)
        assert role.protected == (preset == :organization_admin)
      end

      assignments =
        Repo.all(
          from ur in UserOrgRole,
            join: r in OrgRole,
            on: r.id == ur.org_role_id,
            where: ur.organization_id == ^org.id,
            select: {ur.user_id, r.preset_key}
        )

      assert {admin.id, "organization_admin"} in assignments
      assert {staff.id, "operator_legacy"} in assignments

      expected_packer =
        Enum.map(Catalog.expand(@packer_capabilities), &Catalog.key_string/1)

      assert Repo.reload(packer).capabilities == expected_packer
    end
  end

  test "non-trading organizations only receive shared presets and no packer access" do
    org = organization_fixture(%{operating_models: [:pharmacy, :laboratory]})
    admin = user_fixture(%{organization_id: org.id})

    packer =
      Repo.update!(
        Ecto.Changeset.change(
          mobile_user_fixture(org.id, %{"capabilities" => ["mfg.view"]}),
          capabilities: []
        )
      )

    Seed.seed_organization(org)

    roles = Repo.all(from r in OrgRole, where: r.organization_id == ^org.id)

    assert MapSet.new(Enum.map(roles, & &1.preset_key)) ==
             MapSet.new(["organization_admin", "operator_legacy"])

    for role <- roles do
      assert Enum.all?(role.capabilities, fn capability ->
               Catalog.get(Catalog.normalize(capability)).module in [:org, :integrations]
             end)
    end

    assignments =
      Repo.all(
        from ur in UserOrgRole,
          join: r in OrgRole,
          on: r.id == ur.org_role_id,
          where: ur.organization_id == ^org.id,
          select: {ur.user_id, r.preset_key}
      )

    assert {admin.id, "organization_admin"} in assignments

    refute Enum.any?(assignments, fn {_user_id, preset_key} -> preset_key == "operator_legacy" end)

    assert Repo.reload(packer).capabilities == []
  end

  test "legacy and packer capabilities match the captured equivalence tables" do
    for models <- [[:manufacturer], [:distributor], [:manufacturer, :distributor]] do
      expected_legacy =
        Catalog.expand(
          Enum.map(
            Enum.reject(Catalog.entries_for_models(models), &(&1.key in @legacy_exclusions)),
            & &1.key
          )
        )

      assert MapSet.new(Catalog.preset_capabilities(:operator_legacy, models)) ==
               MapSet.new(expected_legacy)
    end

    assert MapSet.new(Catalog.preset_capabilities(:packer_full, [])) ==
             MapSet.new(Catalog.expand(@packer_capabilities))

    assert MapSet.new(Catalog.preset_capabilities(:organization_admin, [:manufacturer])) ==
             MapSet.new(
               Catalog.expand(Enum.map(Catalog.entries_for_models([:manufacturer]), & &1.key))
             )
  end
end
