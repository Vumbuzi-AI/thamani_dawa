defmodule ThamaniDawa.Authorization.SecurityPhase0Test do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileAuth
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.UserAuth

  setup do
    Repo.clear_audit_actor()
    on_exit(fn -> Repo.clear_audit_actor() end)
    :ok
  end

  test "removing the last active admin's role is rejected" do
    admin = user_fixture()
    actor = staff_fixture(%{organization_id: admin.organization_id, role: :pharmacist})
    Repo.put_audit_actor(actor)

    assert {:error, :last_active_admin} =
             Accounts.update_user(admin.organization_id, admin.id, %{roles: [:distributor]})
  end

  test "an admin cannot remove their own admin role when another admin exists" do
    admin = user_fixture()
    other = user_fixture(%{organization_id: admin.organization_id})
    Repo.put_audit_actor(admin)

    assert {:error, :cannot_demote_self} =
             Accounts.update_user(admin.organization_id, admin.id, %{roles: [:distributor]})

    assert :admin in Repo.reload(admin).roles
    assert :admin in other.roles
  end

  test "deactivating a user broadcasts a disconnect and their next LiveView event is rejected", %{
    conn: conn
  } do
    admin = user_fixture()
    other = user_fixture(%{organization_id: admin.organization_id})
    Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, Accounts.user_disconnect_topic(other.id))

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(other)
    {:ok, view, _html} = live(conn, ~p"/org/team")

    assert {:ok, _user} =
             Accounts.set_user_active(admin.organization_id, admin.id, other.id, false)

    assert_receive "disconnect"

    assert {:error, {:redirect, %{to: "/"}}} =
             view
             |> form("form[phx-change='search']", search: "nobody")
             |> render_change()
  end

  test "a packer API call is rejected after the packer is deactivated" do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    {packer, pin} = manufacturer_packer_fixture(organization.id, site_id: site.id)

    token =
      build_conn()
      |> put_req_header("accept", "application/json")
      |> put_req_header("x-device-id", "phase0-device")
      |> post(~p"/api/v1/manufacturer/login", %{username: packer.username, pin: pin})
      |> json_response(200)
      |> Map.fetch!("access_token")

    assert {:ok, _} = Distributor.set_mobile_user_active(packer, false)

    conn =
      build_conn()
      |> put_req_header("accept", "application/json")
      |> put_req_header("x-device-id", "phase0-device")
      |> put_req_header("authorization", "Bearer " <> token)
      |> get(~p"/api/v1/manufacturer/batches")

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
    assert {:error, :invalid_token} = MobileAuth.authenticate(token)
  end
end
