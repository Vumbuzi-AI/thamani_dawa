defmodule ThamaniDawa.Distributor.MobileReceivePlatformPalletTest do
  use ThamaniDawa.DataCase, async: true

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor.MobileApi
  alias ThamaniDawa.Distributor.Packing
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Repo

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)

    caps =
      [:distributor]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(&Catalog.key_string(&1.key))

    packer =
      mobile_user_fixture(organization.id, %{
        "site_id" => warehouse.id,
        "capabilities" => caps
      })

    maker = manufacturer_organization_fixture()

    pallet =
      Repo.insert!(%Pallet{
        organization_id: maker.id,
        code: sscc(),
        status: "completed",
        from_gln: Gln.generate!(),
        from_company_name: "Factory",
        from_address: "12 Industrial Road"
      })

    shippers =
      Enum.map([["A1", "A2"], ["B1", "B2", "B3"]], fn serials ->
        maker.id
        |> pallet_ready_shipper_fixture()
        |> Ecto.Changeset.change(packed_serials: serials, manufacturer_pallet_id: pallet.id)
        |> Repo.update!()
      end)

    %{
      organization: organization,
      user: user,
      warehouse: warehouse,
      destination: destination,
      packer: packer,
      pallet: pallet,
      shippers: shippers
    }
  end

  test "a Thamani pallet received from the app keeps its shippers and serials", ctx do
    assert {:ok, %{number: _}} =
             MobileApi.receive_sealed_shipper(ctx.packer, ctx.pallet.code, Ecto.UUID.generate())

    top =
      Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: ctx.pallet.code)

    assert top.kind == :pallet

    children =
      Repo.all(
        from u in LogisticUnit, where: u.parent_logistic_unit_id == ^top.id, select: u.sscc
      )

    assert Enum.sort(children) == ctx.shippers |> Enum.map(& &1.code) |> Enum.sort()

    assert Repo.aggregate(
             from(s in StockSerial, where: s.organization_id == ^ctx.organization.id),
             :count
           ) == 5

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    assert [%{sscc: code, kind: :pallet, shippers: 2, packs: 5}] =
             Packing.received_units(shipment)

    assert code == ctx.pallet.code
  end

  test "the repair migration rebuilds a pallet received the old flat way", ctx do
    # The old receive: one flat :case unit and a batch with no stock serials.
    {:ok, receipt} =
      ThamaniDawa.GoodsReceipts.receive_delivery(
        ctx.organization.id,
        ctx.user.id,
        [
          %{
            attrs: %{
              "product_id" => nil,
              "site_id" => ctx.warehouse.id,
              "gtin" => hd(ctx.shippers).gtin,
              "batch_no" => hd(ctx.shippers).batch,
              "manufacture_date" => hd(ctx.shippers).production_date,
              "expiry_date" => hd(ctx.shippers).expiry_date,
              "quantity" => 5,
              "sscc" => ctx.pallet.code,
              "serials" => []
            }
          }
        ],
        Ecto.UUID.generate(),
        %{gln: ctx.pallet.from_gln, company: "Factory", address: "12 Industrial Road"}
      )

    flat = Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: ctx.pallet.code)
    assert flat.kind == :case
    assert flat.goods_receipt_id == receipt.id

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    assert Packing.received_units(shipment) == []

    [{migration, _}] =
      Code.require_file(
        "priv/repo/migrations/20261210073226_rebuild_flat_received_platform_pallets.exs"
      )

    Enum.each(migration.statements(), &Repo.query!/1)

    assert [%{sscc: code, kind: :pallet, shippers: 2, packs: 5}] =
             Packing.received_units(shipment)

    assert code == ctx.pallet.code
  end
end
