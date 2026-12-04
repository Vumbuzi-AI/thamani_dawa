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

  test "first scanned shipper locks the pallet GLN and another destination leaves it unchanged",
       %{token: token, organization: organization, shipper: first} do
    same =
      pallet_ready_shipper_fixture(organization.id,
        from_gln: first.from_gln,
        to_gln: first.to_gln
      )

    elsewhere =
      pallet_ready_shipper_fixture(organization.id,
        from_gln: first.from_gln,
        to_gln: ThamaniDawa.Gln.generate!()
      )

    opened =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)

    id = opened["data"]["id"]

    accepted =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{id}/scans", %{raw: first.code})
      |> json_response(200)

    assert accepted["data"]["to_gln"] == first.to_gln
    assert length(accepted["data"]["shippers"]) == 1

    rejected =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{id}/scans", %{raw: elsewhere.code})
      |> json_response(422)

    assert rejected["error"]["code"] == "different_destination"

    retained =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/#{id}")
      |> json_response(200)

    assert retained["data"] == accepted["data"]

    combined =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{id}/scans", %{raw: same.code})
      |> json_response(200)

    assert combined["data"]["to_gln"] == first.to_gln
    assert length(combined["data"]["shippers"]) == 2
  end

  test "mobile pallet scanning rejects address-only destinations without setting a destination",
       %{token: token, organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id)

    shipper
    |> Ecto.Changeset.change(
      to_gln: nil,
      to_address: "Market Road",
      to_city: "Nairobi",
      to_country: "KE"
    )
    |> ThamaniDawa.Repo.update!()

    opened =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)

    id = opened["data"]["id"]

    rejected =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{id}/scans", %{raw: shipper.code})
      |> json_response(422)

    assert rejected["error"]["code"] == "missing_destination"

    retained =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/#{id}")
      |> json_response(200)

    assert retained["data"]["to_gln"] == nil
    assert retained["data"]["shippers"] == []

    assert {:ok, _} =
             ThamaniDawa.Manufacturing.Operations.capture_shipper_scan(
               organization.id,
               String.to_integer(id),
               shipper.code
             )

    blocked_mint =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{id}/mint")
      |> json_response(422)

    assert blocked_mint["error"]["code"] == "missing_destination"

    resumed =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/#{id}")
      |> json_response(200)

    assert resumed["data"]["stage"] == "scanning"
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

  test "release closes an untouched pallet and frees a scanned shipper", %{
    token: token,
    shipper: shipper
  } do
    opened =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)

    id = opened["data"]["id"]

    build_conn()
    |> authed(token)
    |> delete(~p"/api/v1/manufacturer/pallets/#{id}")
    |> response(204)

    current =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/current")
      |> json_response(200)

    assert current["data"] == nil

    reopened =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)

    next_id = reopened["data"]["id"]
    refute next_id == id

    build_conn()
    |> authed(token)
    |> post(~p"/api/v1/manufacturer/pallets/#{next_id}/scans", %{raw: shipper.code})
    |> json_response(200)

    build_conn()
    |> authed(token)
    |> delete(~p"/api/v1/manufacturer/pallets/#{next_id}")
    |> response(204)

    again =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets")
      |> json_response(200)

    rescanned =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{again["data"]["id"]}/scans", %{raw: shipper.code})
      |> json_response(200)

    assert length(rescanned["data"]["shippers"]) == 1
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
