defmodule ThamaniDawaWeb.Api.V1.ManufacturerPalletApiTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing

  @device "test-device-pallet"

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    {packer, pin} = manufacturer_packer_fixture(organization.id, site_id: site.id)
    token = access_token(packer.username, pin)
    shipper = pallet_ready_shipper_fixture(organization.id, from_gln: site.gln)

    %{
      organization: organization,
      token: token,
      shipper: shipper
    }
  end

  test "create opens a draft and resumes the same draft", %{token: token} do
    first =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(201)
      |> Map.fetch!("data")

    again =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)
      |> Map.fetch!("data")

    assert again["id"] == first["id"]
    assert again["status"] == "draft"

    shown =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/#{first["id"]}")
      |> json_response(200)
      |> Map.fetch!("data")

    assert shown["id"] == first["id"]
    assert shown["shippers"] == []
  end

  test "destinations groups only loose eligible shippers and searches destination fields", %{
    token: token,
    shipper: shipper
  } do
    response =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/destinations?search=Warehouse")
      |> json_response(200)
      |> get_in(["data", "destinations"])

    assert [%{"gln" => gln, "shipper_count" => 1, "shippers" => [row]}] = response
    assert gln == shipper.to_gln
    assert row["sscc"] == shipper.code

    no_sscc_search =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/destinations?search=#{shipper.code}")
      |> json_response(200)

    assert no_sscc_search["data"]["destinations"] == []
  end

  test "scan claims a shipper and repeats safely", %{token: token, shipper: shipper} do
    box_id = open_pallet(token)

    claimed =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/scans", %{raw: shipper.code})
      |> json_response(201)
      |> Map.fetch!("data")

    assert claimed["sscc"] == shipper.code
    assert claimed["count"] == shipper.count_of_trade_items

    repeated =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/scans", %{raw: shipper.code})
      |> json_response(200)
      |> Map.fetch!("data")

    assert repeated["sscc"] == shipper.code

    shown =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/#{box_id}")
      |> json_response(200)
      |> Map.fetch!("data")

    assert length(shown["shippers"]) == 1
    assert shown["to_gln"] == shipper.to_gln
  end

  test "save requires an idempotency key, then mints once", %{
    organization: organization,
    token: token,
    shipper: shipper
  } do
    box_id = open_pallet(token)

    build_conn()
    |> authed(token)
    |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/scans", %{raw: shipper.code})
    |> json_response(201)

    conn =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/save", %{order_number: "PO-1"})

    assert json_response(conn, 400)["error"]["code"] == "bad_request"

    key = Ecto.UUID.generate()

    saved =
      build_conn()
      |> authed(token)
      |> put_req_header("idempotency-key", key)
      |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/save", %{order_number: "PO-API"})
      |> json_response(200)
      |> Map.fetch!("data")

    assert saved["status"] == "saved"
    assert String.match?(saved["sscc"], ~r/^\d{18}$/)
    assert saved["order_number"] == "PO-API"

    pallet =
      organization.id
      |> Manufacturing.list_pallets()
      |> Enum.find(&(&1.code == saved["sscc"]))

    assert pallet.order_number == "PO-API"
    assert Enum.map(pallet.shipper_ssccs, & &1.id) == [shipper.id]

    requests = length(MemberApiStub.pallet_requests())

    again =
      build_conn()
      |> authed(token)
      |> put_req_header("idempotency-key", key)
      |> post(~p"/api/v1/manufacturer/pallets/#{box_id}/save", %{order_number: "PO-API"})
      |> json_response(200)
      |> Map.fetch!("data")

    assert again["sscc"] == saved["sscc"]
    assert length(MemberApiStub.pallet_requests()) == requests
  end

  test "a packer cannot read another organization's draft", %{token: token} do
    box_id = open_pallet(token)
    other_site = manufacturing_site_fixture(manufacturer_organization_fixture().id)

    {other, other_pin} =
      manufacturer_packer_fixture(other_site.organization_id, site_id: other_site.id)

    other_token = access_token(other.username, other_pin)

    conn =
      build_conn()
      |> authed(other_token)
      |> get(~p"/api/v1/manufacturer/pallets/#{box_id}")

    assert json_response(conn, 404)["error"]["code"] == "not_found"
  end

  test "manufacturer API authentication is required", %{organization: organization} do
    site = manufacturing_site_fixture(organization.id)
    {packer, pin} = manufacturer_packer_fixture(organization.id, site_id: site.id)
    token = access_token(packer.username, pin)
    box_id = open_pallet(token)

    conn =
      build_conn()
      |> put_req_header("x-device-id", @device)
      |> get(~p"/api/v1/manufacturer/pallets/#{box_id}")

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
  end

  defp open_pallet(token) do
    build_conn()
    |> authed(token)
    |> post(~p"/api/v1/manufacturer/pallets")
    |> json_response(201)
    |> Map.fetch!("data")
    |> Map.fetch!("id")
  end

  defp login(conn, username, pin) do
    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("x-device-id", @device)
    |> post(~p"/api/v1/manufacturer/login", %{username: username, pin: pin})
  end

  defp access_token(username, pin) do
    json_response(login(build_conn(), username, pin), 200)["access_token"]
  end

  defp authed(conn, token) do
    conn
    |> put_req_header("accept", "application/json")
    |> put_req_header("x-device-id", @device)
    |> put_req_header("authorization", "Bearer " <> token)
  end
end
