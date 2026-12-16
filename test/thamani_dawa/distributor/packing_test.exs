defmodule ThamaniDawa.Distributor.PackingTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.ProductsFixtures

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)
    product = ProductsFixtures.product_fixture(%{organization_id: organization.id})

    %{
      organization: organization,
      user: user,
      warehouse: warehouse,
      destination: destination,
      product: product
    }
  end

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  defp line(ctx, serials) do
    %{
      gtin: ctx.product.gtin,
      product_name: "Amoxil",
      batch_no: "LOTP",
      production_date: ~D[2026-01-01],
      expiry_date: Date.add(Date.utc_today(), 400),
      serials: serials
    }
  end

  defp receive_pallet(ctx, shippers) do
    contents = %{
      sscc: sscc(),
      kind: :pallet,
      source: :platform,
      origin: nil,
      lines: [],
      cases: Enum.map(shippers, &%{sscc: sscc(), lines: [line(ctx, &1)]})
    }

    origin = %{gln: Gln.generate!(), company: "Factory"}
    scope = Authorization.scope_for_user(ctx.user)
    {:ok, _receipt} = GoodsReceipts.receive_sscc(scope, ctx.warehouse, contents, origin)
    contents
  end

  defp claimed_draft(ctx) do
    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    mobile_user = mobile_user_fixture(ctx.organization.id)
    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
    {shipment, mobile_user}
  end

  defp unit_status(ctx, code),
    do: Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: code).status

  defp serial_status(ctx, serial),
    do: Repo.get_by!(StockSerial, organization_id: ctx.organization.id, serial: serial).status

  defp approve(ctx, shipment) do
    case Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id) do
      {:ok, approved} -> Distributor.ship_shipment(ctx.organization.id, ctx.user, approved.id)
      other -> other
    end
  end

  test "a pallet shipped as received gets a new SSCC and retires the original", ctx do
    pallet = receive_pallet(ctx, [["P1", "P2"], ["P3"]])
    {shipment, mobile_user} = claimed_draft(ctx)

    assert {:ok, shipper} = Distributor.add_unit(mobile_user, shipment.id, pallet.sscc)
    assert shipper.kind == "existing_pallet"
    assert shipper.sscc == nil
    assert length(shipper.items) == 3

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, approved} = approve(ctx, shipment)
    assert approved.status == "approved"

    assert [new_sscc] = Enum.map(approved.shippers, & &1.sscc)
    assert is_binary(new_sscc) and new_sscc != pallet.sscc
    assert length(MemberApiStub.create_requests()) == 1
    assert unit_status(ctx, pallet.sscc) == :decommissioned
    assert Enum.all?(pallet.cases, &(unit_status(ctx, &1.sscc) == :decommissioned))
    assert serial_status(ctx, "P3") == :shipped

    assert Repo.exists?(
             from e in OutboxEvent,
               where: e.organization_id == ^ctx.organization.id and e.event_type == "packing"
           )

    assert Repo.exists?(
             from e in OutboxEvent,
               where: e.organization_id == ^ctx.organization.id and e.event_type == "unpacking"
           )
  end

  test "a received pallet put on a new pallet goes on as its shippers", ctx do
    pallet = receive_pallet(ctx, [["N1"], ["N2"]])
    {shipment, mobile_user} = claimed_draft(ctx)

    assert {:ok, %Shipper{kind: "new_pallet"} = new_pallet} =
             Distributor.add_unit(mobile_user, shipment.id, pallet.sscc, "new_pallet")

    shippers = Repo.all(from sh in Shipper, where: sh.parent_shipper_id == ^new_pallet.id)
    assert length(shippers) == 2
    assert Enum.all?(shippers, &(&1.kind == "existing_shipper"))

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, approved} = approve(ctx, shipment)
    assert Enum.all?(approved.shippers, &is_binary(&1.sscc))
    assert length(MemberApiStub.pallet_requests()) == 1
  end

  test "a shipper taken off a pallet opens the pallet, and can't be added twice", ctx do
    pallet = receive_pallet(ctx, [["S1"], ["S2"]])
    [first, _second] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)

    assert {:ok, %Shipper{kind: "existing_shipper"}} =
             Distributor.add_unit(mobile_user, shipment.id, first.sscc)

    assert {:error, :already_in_shipment} =
             Distributor.add_unit(mobile_user, shipment.id, pallet.sscc)

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, _} = approve(ctx, shipment)

    assert unit_status(ctx, first.sscc) == :decommissioned
    assert unit_status(ctx, pallet.sscc) == :disaggregated
    assert serial_status(ctx, "S2") == :in_stock

    {next, mobile_user} = claimed_draft(ctx)
    assert {:error, :unit_opened} = Distributor.add_unit(mobile_user, next.id, pallet.sscc)
  end

  test "break bulk mints a new shipper SSCC and opens the source shipper", ctx do
    pallet = receive_pallet(ctx, [["B1", "B2"]])
    [source] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)
    {:ok, shipper} = Distributor.create_shipper(mobile_user, shipment.id, %{})

    batch = Repo.get_by!(StockSerial, organization_id: ctx.organization.id, serial: "B1")
    batch = Repo.preload(batch, :batch).batch

    raw =
      "01#{ctx.product.gtin}17#{Calendar.strftime(batch.expiry_date, "%y%m%d")}10LOTP" <>
        <<29>> <> "21B1"

    assert {:ok, item} =
             Distributor.scan_item(mobile_user, shipper.id, %{"raw_data_matrix" => raw})

    assert item.production_date == ~D[2026-01-01]

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, _} = approve(ctx, shipment)

    assert [%Shipper{sscc: new_sscc}] =
             Repo.all(from s in Shipper, where: s.shipment_id == ^shipment.id)

    assert is_binary(new_sscc) and new_sscc != source.sscc
    assert unit_status(ctx, source.sscc) == :disaggregated
    assert unit_status(ctx, pallet.sscc) == :disaggregated
    assert serial_status(ctx, "B1") == :shipped
    assert serial_status(ctx, "B2") == :in_stock

    assert Repo.exists?(
             from e in OutboxEvent,
               where: e.organization_id == ^ctx.organization.id and e.event_type == "unpacking"
           )
  end

  test "shippers wrapped onto a new pallet get a pallet SSCC; only the pallet ships", ctx do
    pallet = receive_pallet(ctx, [["W1"], ["W2"]])
    [first, second] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)

    {:ok, a} = Distributor.add_unit(mobile_user, shipment.id, first.sscc)
    {:ok, b} = Distributor.add_unit(mobile_user, shipment.id, second.sscc)
    assert {:ok, new_pallet} = Distributor.wrap_in_pallet(mobile_user, shipment.id, [a.id, b.id])
    assert new_pallet.kind == "new_pallet"

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, _} = approve(ctx, shipment)

    minted = Repo.get!(Shipper, new_pallet.id)
    assert is_binary(minted.sscc)

    shipping =
      Repo.one!(
        from e in OutboxEvent,
          where: e.organization_id == ^ctx.organization.id and e.event_type == "shipping"
      )

    assert [_one_pallet] = shipping.payload["epcList"]
  end

  test "mobile can add shippers to a pallet and take them off again", ctx do
    pallet = receive_pallet(ctx, [["M1"], ["M2"], ["M3"]])
    [first, second, third] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)

    {:ok, a} = Distributor.add_unit(mobile_user, shipment.id, first.sscc)
    {:ok, b} = Distributor.add_unit(mobile_user, shipment.id, second.sscc)
    {:ok, c} = Distributor.add_unit(mobile_user, shipment.id, third.sscc)
    {:ok, new_pallet} = Distributor.wrap_in_pallet(mobile_user, shipment.id, [a.id])

    assert {:ok, _} = Distributor.add_to_pallet(mobile_user, new_pallet.id, [b.id, c.id])
    assert Repo.get!(Shipper, c.id).parent_shipper_id == new_pallet.id

    assert {:error, :invalid_shipper} =
             Distributor.add_to_pallet(mobile_user, new_pallet.id, [b.id])

    assert {:ok, _} = Distributor.remove_from_pallet(mobile_user, b.id)
    assert is_nil(Repo.get!(Shipper, b.id).parent_shipper_id)

    {:ok, _} = Distributor.remove_from_pallet(mobile_user, a.id)
    {:ok, _} = Distributor.remove_from_pallet(mobile_user, c.id)
    assert is_nil(Repo.get(Shipper, new_pallet.id))
  end

  test "mobile can palletise shippers after approval, until ship-out", ctx do
    pallet = receive_pallet(ctx, [["P1"], ["P2"]])
    [first, second] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)

    {:ok, a} = Distributor.add_unit(mobile_user, shipment.id, first.sscc)
    {:ok, b} = Distributor.add_unit(mobile_user, shipment.id, second.sscc)

    assert {:error, :not_approved} =
             Distributor.palletise_approved(mobile_user, shipment.id, [a.id, b.id])

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)
    assert {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:ok, %{pallet: new_pallet}} =
             Distributor.palletise_approved(mobile_user, shipment.id, [a.id, b.id])

    assert is_binary(new_pallet.sscc)
    assert Repo.get!(Shipper, a.id).parent_shipper_id == new_pallet.id

    assert {:error, :invalid_shipper} =
             Distributor.palletise_approved(mobile_user, shipment.id, [a.id])

    {:ok, _} = Distributor.ship_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:error, :already_shipped} =
             Distributor.palletise_approved(mobile_user, shipment.id, [a.id])
  end

  test "a GS1 failure keeps minted SSCCs, releases the claim, and a retry finishes", ctx do
    pallet = receive_pallet(ctx, [["R1"], ["R2"]])
    [first, second] = pallet.cases
    {shipment, mobile_user} = claimed_draft(ctx)

    {:ok, a} = Distributor.add_unit(mobile_user, shipment.id, first.sscc)
    {:ok, b} = Distributor.add_unit(mobile_user, shipment.id, second.sscc)
    {:ok, wrapped} = Distributor.wrap_in_pallet(mobile_user, shipment.id, [a.id, b.id])
    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)

    MemberApiStub.fail_next(:timeout)
    assert {:error, {:gs1, :timeout}} = approve(ctx, shipment)

    reloaded = Distributor.get_shipment!(ctx.organization.id, shipment.id)
    assert reloaded.status == "submitted"
    assert is_nil(reloaded.approval_started_at)
    assert is_nil(Repo.get!(Shipper, wrapped.id).sscc)

    assert {:ok, approved} = approve(ctx, shipment)
    assert approved.status == "approved"
    assert {:already_approved, _} = approve(ctx, shipment)
  end

  test "a second approval while one is running is refused", ctx do
    pallet = receive_pallet(ctx, [["C1"]])
    {shipment, mobile_user} = claimed_draft(ctx)
    {:ok, _} = Distributor.add_unit(mobile_user, shipment.id, pallet.sscc)
    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)

    shipment
    |> Ecto.Changeset.change(approval_started_at: DateTime.utc_now(:second))
    |> Repo.update!()

    assert {:error, :approval_in_progress} = approve(ctx, shipment)
  end

  test "units of a whole unit can't be removed or moved one by one", ctx do
    pallet = receive_pallet(ctx, [["U1"]])
    {shipment, mobile_user} = claimed_draft(ctx)
    {:ok, whole} = Distributor.add_unit(mobile_user, shipment.id, pallet.sscc)
    [item] = whole.items

    assert {:error, :whole_unit} = Distributor.delete_item(mobile_user, item.id)
  end

  test "a shipper received short ships pack by pack and settles what never turned up", ctx do
    case_sscc = sscc()

    contents = %{
      sscc: sscc(),
      kind: :pallet,
      source: :platform,
      origin: nil,
      lines: [],
      cases: [%{sscc: case_sscc, lines: [line(ctx, ["S1", "S2", "S3", "S4", "S5"])]}]
    }

    scope = Authorization.scope_for_user(ctx.user)

    {:ok, _receipt} =
      GoodsReceipts.receive_counted(
        scope,
        ctx.warehouse,
        [contents],
        %{gln: Gln.generate!(), company: "Factory"},
        %{GoodsReceipts.line_key(case_sscc, 0) => %{received: 3, damaged: 0}}
      )

    {shipment, mobile_user} = claimed_draft(ctx)
    shipment = Repo.get!(ThamaniDawa.Distributor.Shipment, shipment.id)

    assert [%{packs: 3}] = Distributor.Packing.search_products(shipment, "")
    assert {:error, :unit_short} = Distributor.add_unit(mobile_user, shipment.id, case_sscc)

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    unit = Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: case_sscc)
    [%{batch_id: batch_id}] = Distributor.Packing.product_stock(shipment, ctx.product.id)

    assert [%{packs: 3, opened?: true}] = Distributor.Packing.received_units(shipment)
    assert Distributor.Packing.in_stock_count(unit.id) == 3

    assert {:error, :unit_short} =
             Distributor.add_packs(
               ctx.organization.id,
               shipment.id,
               %{batch_id: batch_id, logistic_unit_id: unit.id},
               1
             )

    packs = Enum.map(["S1", "S2", "S3"], &%{gtin: ctx.product.gtin, serial: &1})

    assert {:ok, _} =
             Distributor.create_break_bulk_shipper(ctx.organization.id, shipment.id, packs)

    assert {:ok, _} =
             Distributor.submit_packed_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:ok, _} = approve(ctx, shipment)

    assert Enum.map(["S1", "S2", "S3"], &serial_status(ctx, &1)) == [:shipped, :shipped, :shipped]
    assert Enum.map(["S4", "S5"], &serial_status(ctx, &1)) == [:not_found, :not_found]
    assert unit_status(ctx, case_sscc) == :decommissioned
  end

  test "portal break bulk mixes packs from several shippers and keeps what is left", ctx do
    pallet = receive_pallet(ctx, [["M1", "M2"], ["M3"]])
    [first, second] = pallet.cases

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    code = fn serial -> "01#{ctx.product.gtin}21#{serial}" end

    assert {:ok, pack} =
             Distributor.break_bulk_lookup(ctx.organization.id, shipment.id, code.("M1"))

    assert pack.source_sscc == first.sscc
    assert pack.source_in_stock == 2

    assert {:error, :not_in_stock} =
             Distributor.break_bulk_lookup(ctx.organization.id, shipment.id, code.("ZZ9"))

    packs = [%{gtin: ctx.product.gtin, serial: "M1"}, %{gtin: ctx.product.gtin, serial: "M3"}]

    assert {:ok, shipper} =
             Distributor.create_break_bulk_shipper(ctx.organization.id, shipment.id, packs)

    assert shipper.kind == "new_shipper"
    assert length(shipper.items) == 2

    assert {:error, :already_in_shipment} =
             Distributor.break_bulk_lookup(ctx.organization.id, shipment.id, code.("M1"))

    assert {:ok, _} =
             Distributor.submit_packed_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert {:ok, _} = approve(ctx, shipment)

    assert unit_status(ctx, first.sscc) == :disaggregated
    assert unit_status(ctx, second.sscc) == :decommissioned
    assert unit_status(ctx, pallet.sscc) == :disaggregated
    assert serial_status(ctx, "M2") == :in_stock
  end
end
