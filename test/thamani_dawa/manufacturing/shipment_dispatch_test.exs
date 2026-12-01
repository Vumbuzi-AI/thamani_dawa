defmodule ThamaniDawa.Manufacturing.ShipmentDispatchTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.Urn
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{Pallet, Shipment, ShipmentItem, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    origin = manufacturing_site_fixture(organization.id)
    destination = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    %{
      organization: organization,
      origin: origin,
      destination: destination,
      user: user
    }
  end

  defp shipment_attrs(ctx, opts) do
    %{
      "origin_gln" => ctx.origin.gln,
      "destination_gln" => Keyword.get(opts, :destination_gln, ctx.destination.gln),
      "order_number" =>
        Keyword.get(opts, :order_number, "MO-#{System.unique_integer([:positive])}")
    }
  end

  defp create(ctx, selections, opts \\ []) do
    Manufacturing.create_shipment(
      ctx.organization.id,
      ctx.user,
      shipment_attrs(ctx, opts),
      selections
    )
  end

  defp shipping_events(organization_id) do
    Enum.filter(Outbox.pending_for_organization(organization_id), &(&1.event_type == "shipping"))
  end

  test "ineligible free-standing shippers are rejected without writing anything", ctx do
    statuses = [
      {"available", :shipper_not_completed},
      {"blocked", :shipper_blocked},
      {"in_transit", :shipper_in_transit},
      {"completed", :empty_shipper}
    ]

    Enum.each(statuses, fn {status, reason} ->
      count = if status == "completed", do: 0, else: 4
      shipper = pallet_ready_shipper_fixture(ctx.organization.id, status: status, count: count)

      assert {:error, {:ineligible, [{{:shipper, id}, ^reason}]}} =
               create(ctx, [{:shipper, shipper.id}])

      assert id == shipper.id
    end)

    assert Repo.aggregate(Shipment, :count, :id) == 0
    assert Repo.aggregate(ShipmentItem, :count, :id) == 0
  end

  test "a shipper sitting on a pallet cannot be dispatched on its own", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    pallet = pallet_from_shippers_fixture(ctx.organization.id, ctx.user, [shipper])
    shipper = Repo.get!(ShipperSscc, shipper.id)

    assert {:error, {:ineligible, [{{:shipper, id}, :on_pallet}]}} =
             create(ctx, [{:shipper, shipper.id}])

    assert id == shipper.id
    assert pallet.id == shipper.manufacturer_pallet_id
    assert Repo.aggregate(Shipment, :count, :id) == 0
  end

  test "a pallet with a shipper that is not completed is rejected", ctx do
    first = pallet_ready_shipper_fixture(ctx.organization.id)
    second = pallet_ready_shipper_fixture(ctx.organization.id)
    pallet = pallet_from_shippers_fixture(ctx.organization.id, ctx.user, [first, second])

    from(s in ShipperSscc, where: s.id == ^second.id)
    |> Repo.update_all(set: [status: "blocked"])

    assert {:error, {:ineligible, [{{:pallet, id}, :shipper_blocked}]}} =
             create(ctx, [{:pallet, pallet.id}])

    assert id == pallet.id
    assert Repo.aggregate(Shipment, :count, :id) == 0
  end

  test "a shipment with only part of a pallet is refused at dispatch", ctx do
    first = pallet_ready_shipper_fixture(ctx.organization.id)
    second = pallet_ready_shipper_fixture(ctx.organization.id)
    pallet = pallet_from_shippers_fixture(ctx.organization.id, ctx.user, [first, second])

    assert {:ok, shipment} = create(ctx, [{:pallet, pallet.id}])

    [item | _] =
      Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)

    {:ok, _item} = Repo.delete(item)

    assert {:error, :partial_pallet} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert Repo.reload!(shipment).status == "draft"
    assert shipping_events(ctx.organization.id) == []
  end

  test "a pallet plus free-standing shippers dispatch as top-level units", ctx do
    first = pallet_ready_shipper_fixture(ctx.organization.id)
    second = pallet_ready_shipper_fixture(ctx.organization.id)
    pallet = pallet_from_shippers_fixture(ctx.organization.id, ctx.user, [first, second])
    free = pallet_ready_shipper_fixture(ctx.organization.id)

    assert {:ok, shipment} = create(ctx, [{:pallet, pallet.id}, {:shipper, free.id}])

    assert {:ok, approved} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert approved.status == "approved"
    assert approved.shipped_by_id == ctx.user.id

    [event] = shipping_events(ctx.organization.id)

    expected =
      [pallet.code, free.code]
      |> Enum.map(fn code ->
        {:ok, urn} = Urn.sscc(code, 7)
        urn
      end)
      |> Enum.sort()

    assert event.payload["epcList"] |> Enum.sort() == expected

    for id <- [first.id, second.id, free.id] do
      assert "in_transit" == Repo.get!(ShipperSscc, id).status
    end

    assert "in_transit" == Repo.get!(Pallet, pallet.id).status
  end

  test "mixed products and batches can ship in one consignment", ctx do
    first = pallet_ready_shipper_fixture(ctx.organization.id, batch: "BATCH-ONE")
    second = pallet_ready_shipper_fixture(ctx.organization.id, batch: "BATCH-TWO")

    assert {:ok, shipment} = create(ctx, [{:shipper, first.id}, {:shipper, second.id}])

    assert {:ok, _approved} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    items = Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)

    assert Enum.sort(Enum.map(items, & &1.manufacturer_shipper_sscc_id)) ==
             Enum.sort([first.id, second.id])
  end

  test "cancelling a draft releases its units for a new draft", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    assert {:ok, shipment} = create(ctx, [{:shipper, shipper.id}])

    assert {:ok, cancelled} =
             Manufacturing.cancel_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert cancelled.status == "cancelled"
    assert cancelled.cancelled_by_id == ctx.user.id

    assert Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id) ==
             []

    assert {:ok, _reused} = create(ctx, [{:shipper, shipper.id}])
  end

  test "an approved shipment cannot be cancelled", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    assert {:ok, shipment} = create(ctx, [{:shipper, shipper.id}])

    assert {:ok, _approved} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:error, {:invalid_state, "approved"}} =
             Manufacturing.cancel_shipment(ctx.organization.id, ctx.user, shipment.id)
  end

  test "a double dispatch produces one approval and one shipping event", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    assert {:ok, shipment} = create(ctx, [{:shipper, shipper.id}])

    assert {:ok, _approved} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:error, {:invalid_state, "approved"}} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert length(shipping_events(ctx.organization.id)) == 1
  end

  test "two drafts cannot claim the same shipper", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    assert {:ok, _shipment} = create(ctx, [{:shipper, shipper.id}])

    assert {:error, {:ineligible, [{{:shipper, id}, :on_shipment}]}} =
             create(ctx, [{:shipper, shipper.id}])

    assert id == shipper.id
    assert Repo.aggregate(Shipment, :count, :id) == 1
  end

  test "the shipping event carries both source and destination parties", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    assert {:ok, shipment} = create(ctx, [{:shipper, shipper.id}])

    assert {:ok, _approved} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    [event] = shipping_events(ctx.organization.id)
    assert Map.has_key?(event.payload, "sourceList")
    assert Map.has_key?(event.payload, "destinationList")

    assert [
             %{"type" => "owning_party", "source" => source_owner},
             %{"type" => "location", "source" => source_location}
           ] = event.payload["sourceList"]

    assert source_owner == source_location

    assert [
             %{"type" => "owning_party", "destination" => _destination_owner},
             %{"type" => "location", "destination" => _destination_location}
           ] = event.payload["destinationList"]
  end

  test "external destinations require an order reference", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)
    external_gln = Gln.generate!()

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{"gln" => external_gln, "company" => "Downstream Ltd", "address" => "Nairobi"}
    ])

    assert {:error, changeset} =
             create(ctx, [{:shipper, shipper.id}],
               destination_gln: external_gln,
               order_number: nil
             )

    assert Keyword.has_key?(changeset.errors, :order_number)
    assert Repo.aggregate(Shipment, :count, :id) == 0
  end
end
