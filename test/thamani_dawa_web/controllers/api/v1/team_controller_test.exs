defmodule ThamaniDawaWeb.Api.V1.TeamControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization

  setup do
    organization = distributor_organization_fixture()
    admin = user_fixture(%{organization_id: organization.id})
    assign_legacy_capabilities(admin)
    warehouse = warehouse_fixture(organization.id)

    receiving =
      find_or_create_preset_role(organization.id, :receiving_officer, [:distributor])

    {:ok, admin: admin, organization: organization, warehouse: warehouse, receiving: receiving}
  end

  test "the team and roles carry what each person may do", ctx do
    roles = ctx.admin |> auth() |> get(~p"/api/v1/org/roles") |> json_response(200)
    receiving = Enum.find(roles["data"], &(&1["id"] == ctx.receiving.id))
    assert receiving["name"] == "Receiving Officer"
    assert Enum.sort(receiving["capabilities"]) == ["dist.receive", "dist.view"]
    assert receiving["member_count"] == 0

    me = ctx.admin |> auth() |> get(~p"/api/v1/me") |> json_response(200)
    assert "org.roles.manage" in me["data"]["capabilities"]
    assert "dist.receive" in me["data"]["capabilities"]
    assert me["data"]["capabilities"] == Enum.sort(me["data"]["capabilities"])

    team = ctx.admin |> auth() |> get(~p"/api/v1/org/team") |> json_response(200)
    listed = Enum.find(team["data"], &(&1["id"] == ctx.admin.id))
    assert listed["org_role_ids"] == Authorization.assigned_role_ids(ctx.admin)
  end

  test "an invite assigns org roles, and a roles-only update keeps sites", ctx do
    invited =
      ctx.admin
      |> auth()
      |> post(
        ~p"/api/v1/org/team",
        Jason.encode!(%{
          name: "Achieng Otieno",
          email: "achieng#{System.unique_integer([:positive])}@example.com",
          roles: ["distributor"],
          site_ids: [ctx.warehouse.id],
          org_role_ids: [ctx.receiving.id]
        })
      )
      |> json_response(201)

    assert invited["data"]["org_role_ids"] == [ctx.receiving.id]
    assert invited["data"]["capabilities"] == ["dist.receive", "dist.view"]
    id = invited["data"]["id"]

    cleared =
      ctx.admin
      |> auth()
      |> patch(~p"/api/v1/org/team/#{id}", Jason.encode!(%{org_role_ids: []}))
      |> json_response(200)

    assert cleared["data"]["org_role_ids"] == []
    assert cleared["data"]["capabilities"] == []

    assert Enum.map(ThamaniDawa.Repo.preload(get_user(ctx, id), :sites).sites, & &1.id) ==
             [ctx.warehouse.id]

    unknown =
      ctx.admin
      |> auth()
      |> patch(~p"/api/v1/org/team/#{id}", Jason.encode!(%{org_role_ids: [0]}))
      |> json_response(422)

    assert unknown["error"]["code"] == "invalid_role"

    self_edit =
      ctx.admin
      |> auth()
      |> patch(
        ~p"/api/v1/org/team/#{ctx.admin.id}",
        Jason.encode!(%{org_role_ids: [ctx.receiving.id]})
      )
      |> json_response(403)

    assert self_edit["error"]["code"] == "cannot_edit_self"
  end

  test "staff need org_team_view to see the team and org_roles_manage to change it", ctx do
    viewer_role =
      role_fixture(ctx.organization.id, "Team viewer", ["org.team.view"])

    staff =
      distributor_user_fixture(%{organization_id: ctx.organization.id, site_id: ctx.warehouse.id})

    ctx.admin
    |> auth()
    |> patch(~p"/api/v1/org/team/#{staff.id}", Jason.encode!(%{org_role_ids: []}))
    |> json_response(200)

    staff |> auth() |> get(~p"/api/v1/org/team") |> json_response(403)

    {:ok, _} =
      Authorization.assign_roles(
        Authorization.scope_for_user(ctx.admin),
        staff,
        [viewer_role.id]
      )

    staff |> auth() |> get(~p"/api/v1/org/team") |> json_response(200)
    staff |> auth() |> get(~p"/api/v1/org/roles") |> json_response(403)

    staff
    |> auth()
    |> patch(~p"/api/v1/org/team/#{ctx.admin.id}", Jason.encode!(%{name: "Renamed"}))
    |> json_response(403)
  end

  defp role_fixture(organization_id, name, capabilities) do
    %ThamaniDawa.Authorization.OrgRole{}
    |> ThamaniDawa.Authorization.OrgRole.changeset(%{name: name, capabilities: capabilities})
    |> Ecto.Changeset.put_change(:organization_id, organization_id)
    |> ThamaniDawa.Repo.insert!()
  end

  defp get_user(ctx, id), do: ThamaniDawa.Accounts.get_user!(ctx.organization.id, id)

  defp auth(user) do
    conn =
      post(build_conn(), ~p"/api/v1/login", %{email: user.email, password: valid_user_password()})

    token = json_response(conn, 200)["access_token"]

    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", "test-#{System.unique_integer([:positive])}")
  end
end
