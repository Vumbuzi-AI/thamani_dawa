defmodule ThamaniDawaWeb.Api.V1.ManufacturerPalletShipApiTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Repo

  @device "test-device-pallet-ship"

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    destination = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})

    {packer, pin} =
      manufacturer_packer_fixture(organization.id, %{
        "capabilities" => Catalog.default_mobile_capabilities(:manufacturer),
        site_id: site.id
      })

    token = access_token(packer.username, pin)

    %{
      organization: organization,
      site: site,
      destination: destination,
      user: user,
      token: token
    }
  end

  test "ready lists a completed unshipped pallet and hides one already shipped", %{
    organization: organization,
    site: site,
    destination: destination,
    user: user,
    token: token
  } do
    ready =
      completed_pallet(organization.id, user, site.gln, destination.gln, batch: "LOTREADY")

    shipped =
      completed_pallet(organization.id, user, site.gln, destination.gln, batch: "LOTGONE")

    assert {:ok, %Shipment{}} =
             Manufacturing.dispatch_unit(organization.id, user, {:pallet, shipped.id}, %{})

    response =
      build_conn()
      |> authed(token)
      |> get(~p"/api/v1/manufacturer/pallets/ready")
      |> json_response(200)
      |> Map.fetch!("data")

    ids = Enum.map(response, & &1["id"])
    assert ready.id in ids
    refute shipped.id in ids

    row = Enum.find(response, &(&1["id"] == ready.id))
    assert row["sscc"] == ready.code
    assert row["order_number"] == ready.order_number
    assert row["shipper_count"] == 1
    assert row["from_gln"] == ready.from_gln
    assert row["from_name"] == ready.from_company_name
    assert row["from_address"] == ready.from_address
    assert row["to_gln"] == ready.to_gln
    assert row["to_name"] == ready.to_company_name
    assert row["to_address"] == ready.to_address

    assert [%{"sscc" => sscc, "gtin" => gtin, "batch" => "LOTREADY", "expiry_date" => expiry}] =
             row["shippers"]

    assert is_binary(sscc)
    assert is_binary(gtin)
    assert is_binary(expiry)
  end

  test "ship dispatches a completed pallet and rejects a second ship", %{
    organization: organization,
    site: site,
    destination: destination,
    user: user,
    token: token
  } do
    pallet =
      completed_pallet(organization.id, user, site.gln, destination.gln, batch: "LOTSHIP")

    shipped =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{pallet.id}/ship")
      |> json_response(200)
      |> Map.fetch!("data")

    assert shipped["sscc"] == pallet.code
    assert shipped["status"] == "approved"
    assert shipped["order_number"] == pallet.order_number
    assert shipped["destination_gln"] == destination.gln
    assert is_binary(shipped["reference"])
    assert is_integer(shipped["id"])

    shipment = Manufacturing.get_shipment!(organization.id, shipped["id"])
    assert is_nil(shipment.created_by_id)
    assert is_nil(shipment.shipped_by_id)

    again =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{pallet.id}/ship")
      |> json_response(422)

    assert again["error"]["code"] == "already_shipped"
  end

  test "ship rejects a pallet with no destination", %{
    organization: organization,
    site: site,
    destination: destination,
    user: user,
    token: token
  } do
    pallet =
      completed_pallet(organization.id, user, site.gln, destination.gln, batch: "LOTNODEST")

    pallet
    |> Ecto.Changeset.change(
      to_gln: nil,
      to_company_name: nil,
      to_address: nil,
      to_city: nil,
      to_country: nil
    )
    |> Repo.update!()

    rejected =
      build_conn()
      |> authed(token)
      |> post(~p"/api/v1/manufacturer/pallets/#{pallet.id}/ship")
      |> json_response(422)

    assert rejected["error"]["code"] in ["validation_failed", "destination_unresolved"]
  end

  defp completed_pallet(organization_id, user, from_gln, to_gln, opts) do
    shipper =
      pallet_ready_shipper_fixture(organization_id,
        from_gln: from_gln,
        to_gln: to_gln,
        batch: Keyword.fetch!(opts, :batch)
      )

    pallet_from_shippers_fixture(organization_id, user, [shipper])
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
