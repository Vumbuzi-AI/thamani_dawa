defmodule ThamaniDawaWeb.Api.V1.DistributorShipmentControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Repo

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)
    product = ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: organization.id})

    unit =
      received_unit_fixture(organization.id, warehouse.id, user.id, %{
        product: product,
        batch_no: "LOTA"
      })

    {:ok, shipment} =
      Distributor.create_shipment(organization.id, user, %{
        "order_number" => "PO-4418",
        "origin_gln" => warehouse.gln,
        "destination_gln" => destination.gln,
        "pick_list" => %{
          "0" => %{
            "gtin" => product.gtin,
            "batch" => "LOTA",
            "quantity" => "1",
            "shipper_number" => "1"
          }
        }
      })

    caps =
      [:dist_view, :dist_shipment_prepare, :dist_pack_shipper, :dist_shipment_dispatch]
      |> Enum.map(&Catalog.key_string/1)

    mobile =
      organization.id
      |> mobile_user_fixture(%{"capabilities" => caps})
      |> MobileUser.pin_changeset("4321")
      |> Repo.update!()

    %{shipment: shipment, mobile: mobile, unit: unit, product: product}
  end

  test "prepare, a locked scan, and the contents slip", %{
    conn: conn,
    shipment: shipment,
    mobile: mobile,
    unit: unit,
    product: product
  } do
    authed = sign_in(conn, mobile)

    selected = post(authed.(), ~p"/api/v1/distributor/shipments/#{shipment.id}/select")
    assert json_response(selected, 200)["data"]["id"] == shipment.id

    prepared = post(authed.(), ~p"/api/v1/distributor/shipments/#{shipment.id}/packing/prepare")
    body = json_response(prepared, 200)["data"]
    assert [shipper] = body["shippers"]
    assert shipper["sequence"] == 1
    assert shipper["name"] == "Shipper 1"

    assert [%{"batch" => "LOTA", "packed" => 0, "quantity" => 1, "status" => "short"}] =
             shipper["lines"]

    slip = get(authed.(), ~p"/api/v1/distributor/shippers/#{shipper["id"]}/packing-slip")
    assert json_response(slip, 422)["error"]["code"] == "shipper_incomplete"

    missing =
      post(authed.(), ~p"/api/v1/distributor/shippers/#{shipper["id"]}/scans", %{
        "raw_data_matrix" => data_matrix_for(unit)
      })

    assert json_response(missing, 422)["error"]["code"] == "line_required"

    scanned =
      post(authed.(), ~p"/api/v1/distributor/shippers/#{shipper["id"]}/scans", %{
        "raw_data_matrix" => data_matrix_for(unit),
        "line" => %{"gtin" => product.gtin, "batch" => "LOTA"}
      })

    payload = json_response(scanned, 201)["data"]
    assert payload["active_line"]["packed"] == 1
    assert payload["active_line"]["status"] == "complete"
    assert payload["shipper_complete"] == true

    printed = get(authed.(), ~p"/api/v1/distributor/shippers/#{shipper["id"]}/packing-slip")
    slip_body = json_response(printed, 200)["data"]
    assert slip_body["sscc"] == nil
    assert slip_body["unit_count"] == 1
    assert slip_body["note"] =~ "approved"
    assert hd(slip_body["serials"]) == unit.serial
  end

  defp sign_in(_conn, %MobileUser{} = mobile) do
    login =
      build_conn()
      |> put_req_header("x-device-id", "packer-device")
      |> post(~p"/api/v1/distributor/login", %{"username" => mobile.username, "pin" => "4321"})

    token = json_response(login, 200)["access_token"]

    fn ->
      build_conn()
      |> put_req_header("x-device-id", "packer-device")
      |> put_req_header("authorization", "Bearer " <> token)
    end
  end
end
