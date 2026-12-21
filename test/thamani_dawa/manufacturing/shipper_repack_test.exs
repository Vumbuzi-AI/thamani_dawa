defmodule ThamaniDawa.Manufacturing.ShipperRepackTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)
    shipper = pallet_ready_shipper_fixture(organization.id, batch: batch.batch_no)

    {:ok, _} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, keep} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "KEEP-1"})

    {:ok, move} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "MOVE-1"})

    %{
      organization: organization,
      scope: Authorization.scope_for_user(user),
      shipper: Repo.get!(ShipperSscc, shipper.id),
      keep: keep.serial,
      move: move.serial
    }
  end

  test "moves selected serials into a new shipper and reports unpack then pack", ctx do
    assert {:ok, destination} =
             Manufacturing.repack_shipper(ctx.scope, ctx.shipper.id, [ctx.move], "Wrong shipper")

    source = Repo.get!(ShipperSscc, ctx.shipper.id)
    destination = ShipperSscc |> Repo.get!(destination.id) |> Repo.preload(:serials)

    source_serials =
      Repo.all(from s in Serial, where: s.manufacturer_shipper_sscc_id == ^source.id)

    assert destination.code != source.code
    assert destination.status == "completed"
    assert destination.to_gln == source.to_gln
    assert Enum.map(destination.serials, & &1.serial) == [ctx.move]
    assert Enum.map(source_serials, & &1.serial) == [ctx.keep]
    assert source.packed_serials == [ctx.keep]
    assert source.status == "completed"
    assert [%{"sscc" => source_code, "serials" => [moved]}] = MemberApiStub.unpack_requests()
    assert source_code == source.code
    assert moved == ctx.move

    events =
      Repo.all(
        from e in OutboxEvent,
          where: e.organization_id == ^ctx.organization.id,
          order_by: [asc: e.occurred_at, asc: e.id]
      )

    unpack = Enum.find(events, &(&1.event_type == "unpacking"))
    pack = Enum.find(events, &(&1.event_type == "packing" and &1.source_id == destination.id))

    assert unpack.source_type == "manufacturer_repack"
    assert unpack.payload["action"] == "DELETE"
    assert unpack.payload["bizStep"] == "unpacking"
    assert pack.payload["action"] == "ADD"
    assert pack.payload["bizStep"] == "packing"
    assert DateTime.compare(unpack.occurred_at, pack.occurred_at) == :lt
  end

  test "emptying a shipper blocks it and keeps its SSCC", ctx do
    assert {:ok, destination} =
             Manufacturing.repack_shipper(
               ctx.scope,
               ctx.shipper.id,
               [ctx.keep, ctx.move],
               "Rebuild the case"
             )

    source = Repo.get!(ShipperSscc, ctx.shipper.id)
    assert source.code != destination.code
    assert source.packed_serials == []
    assert source.status == "blocked"
    assert source.blocked_reason == "Emptied by unpack/repack"
  end

  test "a second submit of the same pending unpack reuses the GS1 key", ctx do
    MemberApiStub.fail_next(:unavailable)

    assert {:error, :unavailable} =
             Manufacturing.repack_shipper(ctx.scope, ctx.shipper.id, [ctx.move], "Retry me")

    assert {:ok, destination} =
             Manufacturing.repack_shipper(ctx.scope, ctx.shipper.id, [ctx.move], "Retry me")

    assert destination.status == "completed"
    assert [%{"serials" => [moved]}, %{"serials" => [moved]}] = MemberApiStub.unpack_requests()
    assert moved == ctx.move
  end

  test "refuses a shipper that is already on a pallet", ctx do
    pallet = insert_pallet(ctx.organization.id)

    ctx.shipper
    |> Ecto.Changeset.change(manufacturer_pallet_id: pallet.id)
    |> Repo.update!()

    assert {:error, :shipper_in_use} =
             Manufacturing.repack_shipper(ctx.scope, ctx.shipper.id, [ctx.move], "On a pallet")
  end

  test "requires a reason", ctx do
    assert {:error, :reason_required} =
             Manufacturing.repack_shipper(ctx.scope, ctx.shipper.id, [ctx.move], "  ")
  end

  defp insert_pallet(organization_id) do
    number = rem(System.unique_integer([:positive]), 1_000_000_000)
    suffix = number |> Integer.to_string() |> String.pad_leading(9, "0")
    body = "06160000" <> suffix
    code = body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))

    Repo.insert!(%Pallet{organization_id: organization_id, code: code})
  end

  test "relocate moves every serial into a new SSCC with the new parties", ctx do
    parties = %{from_gln: "6164000000010", to_gln: "6164000000027", to_company_name: "New Co"}

    assert {:ok, destination} =
             Manufacturing.relocate_shipper(ctx.scope, ctx.shipper.id, parties, "Wrong GLN")

    destination = Repo.get!(ShipperSscc, destination.id)
    source = Repo.get!(ShipperSscc, ctx.shipper.id)

    assert destination.from_gln == "6164000000010"
    assert destination.to_gln == "6164000000027"
    assert destination.to_company_name == "New Co"
    assert Enum.sort(destination.packed_serials) == Enum.sort([ctx.keep, ctx.move])
    assert source.packed_serials == []
    assert source.status == "blocked"

    assert [%{"from" => %{"gln" => "6164000000010"}, "to" => %{"gln" => "6164000000027"}}] =
             MemberApiStub.unpack_requests()

    pack =
      Repo.one(
        from e in OutboxEvent,
          where: e.event_type == "packing" and e.source_id == ^destination.id
      )

    assert pack.payload["bizLocation"]["id"] == "urn:epc:id:sgln:6164000.00001.0"
  end

  test "relocate rejects invalid or identical GLNs", ctx do
    assert {:error, :invalid_gln} =
             Manufacturing.relocate_shipper(
               ctx.scope,
               ctx.shipper.id,
               %{from_gln: "6164000000011", to_gln: "6164000000027"},
               "x"
             )

    assert {:error, :same_party} =
             Manufacturing.relocate_shipper(
               ctx.scope,
               ctx.shipper.id,
               %{from_gln: "6164000000010", to_gln: "6164000000010"},
               "x"
             )

    assert MemberApiStub.unpack_requests() == []
  end
end
