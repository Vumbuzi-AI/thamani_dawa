defmodule ThamaniDawa.Distributor.MobileUnitsTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor.{MobileReceipts, MobileUnits}
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Manufacturing.{Serial, Shipment, ShipmentItem, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    distributor = distributor_organization_fixture()
    site = warehouse_fixture(distributor.id)
    other_site = warehouse_fixture(distributor.id)

    user =
      mobile_user_fixture(distributor.id, %{
        "site_id" => site.id,
        "capabilities" => [Catalog.key_string(:dist_receive)]
      })

    manufacturer = manufacturer_organization_fixture()
    product = manufacturer_product_fixture(manufacturer.id)
    batch = manufacturer_batch_fixture(manufacturer.id, product.id)
    origin = manufacturing_site_fixture(manufacturer.id)
    serial = "LOOSE#{System.unique_integer([:positive])}"
    code = "BOX#{System.unique_integer([:positive])}"

    shipper =
      Repo.insert!(%ShipperSscc{
        organization_id: manufacturer.id,
        code: code,
        manufacturer_batch_id: batch.id,
        gtin: product.gtin,
        batch: batch.batch_no
      })

    Repo.insert!(%Serial{
      organization_id: manufacturer.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id,
      manufacturer_shipper_sscc_id: shipper.id,
      serial: serial,
      status: "available"
    })

    shipment =
      Repo.insert!(%Shipment{
        organization_id: manufacturer.id,
        reference: "SRC#{System.unique_integer([:positive])}",
        order_number: "PO-UNITS",
        status: "approved",
        origin_gln: origin.gln,
        origin_company: "Sender",
        destination_gln: site.gln,
        destination_company: "Warehouse",
        shipped_at: DateTime.utc_now(:second)
      })

    Repo.insert!(%ShipmentItem{
      manufacturer_shipment_id: shipment.id,
      manufacturer_shipper_sscc_id: shipper.id
    })

    attrs = %{
      "site_id" => site.id,
      "origin_gln" => origin.gln,
      "posting_key" => Ecto.UUID.generate(),
      "units" => [
        %{
          "gtin" => product.gtin,
          "serial" => serial,
          "batch_no" => batch.batch_no,
          "expiry_date" => Date.to_iso8601(batch.expiry_date)
        }
      ]
    }

    %{
      user: user,
      site: site,
      other_site: other_site,
      attrs: attrs,
      distributor: distributor,
      manufacturer: manufacturer,
      product: product,
      shipment: shipment
    }
  end

  test "posts once, returns the same receipt on retry, and audits the actual mobile operator",
       %{user: user, attrs: attrs, distributor: distributor} do
    assert {:ok, first} = MobileUnits.post(user, attrs)
    assert first.needs_review
    assert first.received_by_mobile_user_id == user.id
    assert {:ok, second} = MobileUnits.post(user, attrs)
    assert second.receipt_id == first.receipt_id
    assert Repo.aggregate(GoodsReceipt, :count) == 1
    assert Repo.aggregate(StockSerial, :count) == 1

    assert {:ok, [%{id: receipt_id, items: [%{quantity: 1}]}]} =
             MobileReceipts.list(user)

    assert receipt_id == first.receipt_id
    assert {:ok, %{id: ^receipt_id}} = MobileReceipts.detail(user, first.receipt_id)

    assert Repo.get_by!(GoodsReceipt, id: first.receipt_id).received_by_id == nil

    assert Repo.exists?(
             from a in ThamaniDawa.AuditLog,
               where: a.organization_id == ^distributor.id and a.mobile_user_id == ^user.id
           )
  end

  test "rejects damaged/quarantined input and duplicate units before stock is posted",
       %{user: user, attrs: attrs} do
    for condition <- ["damaged", "quarantine"] do
      assert {:error, :invalid_condition} =
               MobileUnits.post(
                 user,
                 put_in(attrs, ["units", Access.at(0), "condition"], condition)
               )
    end

    assert {:error, :duplicate_scan} =
             MobileUnits.post(user, %{attrs | "units" => attrs["units"] ++ attrs["units"]})

    assert {:error, :invalid_scan} =
             MobileUnits.post(
               user,
               put_in(attrs, ["units", Access.at(0), "expiry_date"], 12345)
             )

    assert Repo.aggregate(GoodsReceipt, :count) == 0
  end

  test "enforces destination and assigned site", %{
    user: user,
    attrs: attrs,
    other_site: other_site
  } do
    assert {:ok, first} = MobileUnits.post(user, attrs)

    assert {:error, :already_received} =
             MobileUnits.post(user, %{attrs | "posting_key" => Ecto.UUID.generate()})

    assert {:ok, retry} = MobileUnits.post(user, attrs)
    assert retry.receipt_id == first.receipt_id
    assert Repo.aggregate(GoodsReceipt, :count) == 1
    assert Repo.aggregate(StockSerial, :count) == 1

    assert {:error, :not_assigned} = MobileUnits.post(user, %{attrs | "site_id" => other_site.id})

    assert {:error, :unknown_serial} =
             MobileUnits.post(user, %{attrs | "origin_gln" => other_site.gln})
  end

  test "posts two verified lots atomically and refuses a repeat under another key",
       %{
         user: user,
         attrs: attrs,
         manufacturer: manufacturer,
         product: product,
         shipment: shipment
       } do
    other_batch = manufacturer_batch_fixture(manufacturer.id, product.id)
    other_serial = "LOT2#{System.unique_integer([:positive])}"

    shipper =
      Repo.insert!(%ShipperSscc{
        organization_id: manufacturer.id,
        code: "B#{System.unique_integer([:positive])}",
        manufacturer_batch_id: other_batch.id
      })

    Repo.insert!(%Serial{
      organization_id: manufacturer.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: other_batch.id,
      manufacturer_shipper_sscc_id: shipper.id,
      serial: other_serial,
      status: "available"
    })

    Repo.insert!(%ShipmentItem{
      manufacturer_shipment_id: shipment.id,
      manufacturer_shipper_sscc_id: shipper.id
    })

    second = %{
      "gtin" => product.gtin,
      "serial" => other_serial,
      "batch_no" => other_batch.batch_no,
      "expiry_date" => Date.to_iso8601(other_batch.expiry_date)
    }

    mixed = %{attrs | "units" => attrs["units"] ++ [second]}
    invalid = %{mixed | "units" => attrs["units"] ++ [%{second | "batch_no" => "WRONG"}]}
    assert {:error, :invalid_scan} = MobileUnits.post(user, invalid)
    assert Repo.aggregate(GoodsReceipt, :count) == 0
    assert {:ok, receipt} = MobileUnits.post(user, mixed)
    assert receipt.units == 2
    assert Repo.aggregate(StockSerial, :count) == 2

    assert {:error, :already_received} =
             MobileUnits.post(user, %{mixed | "posting_key" => Ecto.UUID.generate()})

    assert Repo.aggregate(GoodsReceipt, :count) == 1

    assert {:ok, [%{items: [%{quantity: 1}, %{quantity: 1}]}]} =
             MobileReceipts.list(user)
  end

  test "mobile HTTP endpoints resolve, post, retry and read the site receipt",
       %{user: user, attrs: attrs} do
    user = user |> MobileUser.pin_changeset("4321") |> Repo.update!()

    login =
      build_conn()
      |> put_req_header("x-device-id", "unit-device")
      |> post(~p"/api/v1/distributor/login", %{
        "username" => user.username,
        "pin" => "4321"
      })

    token = json_response(login, 200)["access_token"]

    auth = fn ->
      build_conn()
      |> put_req_header("x-device-id", "unit-device")
      |> put_req_header("authorization", "Bearer " <> token)
    end

    unit = hd(attrs["units"])

    resolved =
      post(
        auth.(),
        ~p"/api/v1/distributor/receiving/units/resolve",
        Map.merge(unit, Map.take(attrs, ["origin_gln", "site_id"]))
      )

    assert json_response(resolved, 200)["data"]["serial"] == unit["serial"]
    first = post(auth.(), ~p"/api/v1/distributor/receiving/units", attrs)
    id = json_response(first, 201)["data"]["receipt_id"]

    assert json_response(post(auth.(), ~p"/api/v1/distributor/receiving/units", attrs), 201)[
             "data"
           ]["receipt_id"] == id

    assert [%{"id" => ^id}] =
             json_response(get(auth.(), ~p"/api/v1/distributor/receiving/receipts"), 200)["data"]

    assert json_response(get(auth.(), ~p"/api/v1/distributor/receiving/receipts/#{id}"), 200)[
             "data"
           ]["id"] == id
  end
end
