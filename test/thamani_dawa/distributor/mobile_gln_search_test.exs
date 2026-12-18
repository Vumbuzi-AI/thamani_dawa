defmodule ThamaniDawa.Distributor.MobileGlnSearchTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  setup do
    distributor = distributor_organization_fixture()
    {:ok, _distributor} = Organizations.set_gs1_api_key(distributor, "gs1-secret")
    site = warehouse_fixture(distributor.id)

    user =
      mobile_user_fixture(distributor.id, %{
        "site_id" => site.id,
        "capabilities" => [Catalog.key_string(:dist_receive)]
      })

    %{user: user}
  end

  test "a receiver can search GS1 companies by name", %{user: user} do
    auth = sign_in(user)

    hits =
      auth.()
      |> get(~p"/api/v1/distributor/glns?q=Afya")
      |> json_response(200)
      |> Map.fetch!("data")

    assert %{
             "gln" => "0614141000784",
             "name" => "Afya Test Org · Test Licensee",
             "address" => "Nairobi, Kenya"
           } = Enum.find(hits, &(&1["gln"] == "0614141000784"))

    assert json_response(get(auth.(), ~p"/api/v1/distributor/glns?q=A"), 200)["data"] == []
  end

  defp sign_in(user) do
    user = user |> MobileUser.pin_changeset("4321") |> Repo.update!()

    login =
      build_conn()
      |> put_req_header("x-device-id", "gln-search-device")
      |> post(~p"/api/v1/distributor/login", %{
        "username" => user.username,
        "pin" => "4321"
      })

    token = json_response(login, 200)["access_token"]

    fn ->
      build_conn()
      |> put_req_header("x-device-id", "gln-search-device")
      |> put_req_header("authorization", "Bearer " <> token)
    end
  end
end
