defmodule ThamaniDawaWeb.Api.V1.DistributorReturnControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Repo

  setup do
    organization = distributor_organization_fixture()
    warehouse = warehouse_fixture(organization.id)
    supplier = destination_fixture(organization.id)

    mobile =
      organization.id
      |> mobile_user_fixture(%{
        "capabilities" => [Catalog.key_string(:dist_returns)]
      })
      |> MobileUser.pin_changeset("4321")
      |> Repo.update!()

    viewer =
      organization.id
      |> mobile_user_fixture(%{"capabilities" => [Catalog.key_string(:dist_view)]})
      |> MobileUser.pin_changeset("4321")
      |> Repo.update!()

    %{
      organization: organization,
      warehouse: warehouse,
      supplier: supplier,
      mobile: mobile,
      viewer: viewer
    }
  end

  test "lists customer and supplier returns, and creates a supplier return", %{
    conn: conn,
    organization: organization,
    warehouse: warehouse,
    supplier: supplier,
    mobile: mobile
  } do
    {:ok, customer} =
      Customers.create_customer(organization.id, %{
        "name" => "Kisumu Pharmacy",
        "customer_type" => "pharmacy"
      })

    {:ok, customer_return} =
      CustomerReturns.create_return(organization.id, %{
        "customer_id" => customer.id,
        "site_id" => warehouse.id,
        "reason" => "damaged"
      })

    authed = sign_in(conn, mobile)

    listed = get(authed.(), ~p"/api/v1/distributor/returns")
    assert [row] = json_response(listed, 200)["data"]
    assert row["direction"] == "customer"
    assert row["reference"] == "CR-#{customer_return.id}"
    assert row["party"] == "Kisumu Pharmacy"
    assert row["reason"] == "damaged"
    assert row["status"] == "draft"
    assert row["units"] == 0
    assert row["customer_return_id"] == customer_return.id
    assert row["shipment_id"] == nil

    created =
      post(authed.(), ~p"/api/v1/distributor/returns", %{
        "site_id" => warehouse.id,
        "destination_gln" => supplier.gln,
        "reason" => "damaged",
        "order_number" => "RMA-9"
      })

    body = json_response(created, 201)["data"]
    assert body["is_return"] == true
    assert body["return_reason"] == "damaged"
    assert body["order_number"] == "RMA-9"
    assert body["status"] == "draft"
    assert body["destination_gln"] == supplier.gln
    assert body["goods_receipt_id"] == nil
    assert body["id"]

    supplier_only = get(authed.(), ~p"/api/v1/distributor/returns?direction=supplier")
    assert [supplier_row] = json_response(supplier_only, 200)["data"]
    assert supplier_row["direction"] == "supplier"
    assert supplier_row["reference"] == "RMA-9"
    assert supplier_row["shipment_id"] == body["id"]
    assert supplier_row["customer_return_id"] == nil
    assert supplier_row["reason"] == "damaged"
    assert supplier_row["status"] == "draft"
    assert supplier_row["units"] == 0
  end

  test "a packer without dist_returns is forbidden", %{
    conn: conn,
    viewer: viewer,
    warehouse: warehouse
  } do
    authed = sign_in(conn, viewer)

    listed = get(authed.(), ~p"/api/v1/distributor/returns")
    assert json_response(listed, 403)["error"]["code"] == "forbidden"

    assert json_response(listed, 403)["error"]["message"] ==
             "You do not have permission for this action."

    created =
      post(authed.(), ~p"/api/v1/distributor/returns", %{
        "site_id" => warehouse.id,
        "destination_gln" => "6160000000001",
        "reason" => "damaged",
        "order_number" => "RMA-NO"
      })

    assert json_response(created, 403)["error"]["code"] == "forbidden"

    assert json_response(created, 403)["error"]["message"] ==
             "You do not have permission for this action."
  end

  test "a return needs a known reason and warehouse", %{
    conn: conn,
    mobile: mobile,
    warehouse: warehouse,
    supplier: supplier
  } do
    authed = sign_in(conn, mobile)

    bad_reason =
      post(authed.(), ~p"/api/v1/distributor/returns", %{
        "site_id" => warehouse.id,
        "destination_gln" => supplier.gln,
        "reason" => "bored",
        "order_number" => "RMA-9"
      })

    assert json_response(bad_reason, 422)["error"]["code"] == "invalid_reason"
    assert json_response(bad_reason, 422)["error"]["message"] == "Choose a reason."

    bad_site =
      post(authed.(), ~p"/api/v1/distributor/returns", %{
        "site_id" => 0,
        "destination_gln" => supplier.gln,
        "reason" => "damaged",
        "order_number" => "RMA-9"
      })

    assert json_response(bad_site, 422)["error"]["code"] == "site_not_found"

    assert json_response(bad_site, 422)["error"]["message"] ==
             "Choose the warehouse the stock leaves from."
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
