defmodule ThamaniDawa.Manufacturing.BulkPackTest do
  use ThamaniDawa.DataCase, async: true

  import Ecto.Query
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{BulkPack, BulkPackRun, Serial, ShipperSscc}

  @destination_gln "0614141000784"

  setup do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    admin = staff_fixture(%{organization_id: organization.id, role: :admin, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        from_gln: site.gln,
        to_gln: @destination_gln,
        pack_quantity: 25,
        packs_per_shipper: 10
      })

    now = DateTime.utc_now(:second)

    Repo.insert_all(
      Serial,
      for n <- 1..25 do
        %{
          organization_id: organization.id,
          manufacturer_product_id: product.id,
          manufacturer_batch_id: batch.id,
          serial: "BULK#{String.pad_leading(Integer.to_string(n), 3, "0")}",
          inserted_at: now,
          updated_at: now
        }
      end
    )

    %{
      scope: ThamaniDawa.Authorization.scope_for_user(admin),
      organization: organization,
      product: product,
      batch: batch,
      attrs: %{"from_gln" => site.gln, "to_gln" => @destination_gln},
      site: site
    }
  end

  defp shippers(ctx) do
    Repo.all(
      from s in ShipperSscc,
        where: s.organization_id == ^ctx.organization.id and s.batch == ^ctx.batch.batch_no,
        order_by: [asc: s.id]
    )
  end

  test "packs every unpacked serial in serial order into groups, the balance last", ctx do
    assert {:ok, run} =
             BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs, site_gln: ctx.site.gln)

    assert run.total_serials == 25
    assert BulkPackRun.expected_shippers(run) == 3

    Oban.drain_queue(queue: :gs1, with_recursion: true)

    assert [first, second, last] = shippers(ctx)
    assert first.count_of_trade_items == 10
    assert second.count_of_trade_items == 10
    assert last.count_of_trade_items == 5
    assert first.packed_serials == Enum.map(1..10, &"BULK#{String.pad_leading("#{&1}", 3, "0")}")
    assert List.last(last.packed_serials) == "BULK025"

    run = Repo.reload!(run)
    assert run.status == "completed"
    assert run.shippers_created == 3
    assert run.serials_packed == 25
    assert Manufacturing.count_unpacked_serials(ctx.organization.id, ctx.batch.id) == 0
  end

  test "other shipper creation on the batch waits while a run is going", ctx do
    assert {:ok, _run} = BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs)

    assert {:error, :bulk_pack_running} =
             Manufacturing.pack_serials_into_shipper(
               ctx.organization.id,
               ctx.product,
               ctx.batch,
               ["BULK001"],
               ctx.attrs
             )

    assert {:error, :bulk_pack_running} = BulkPack.start(ctx.scope, ctx.batch, 5, ctx.attrs)
  end

  test "a GS1 outage is retried with the same group, then packing carries on", ctx do
    assert {:ok, run} = BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs)

    MemberApiStub.fail_next(:unavailable)
    assert {:retry, :unavailable} = BulkPack.pack_next_group(run.id)
    assert %{status: "running", shippers_created: 0, last_error: error} = Repo.reload!(run)
    assert error =~ "retrying"

    assert :continue = BulkPack.pack_next_group(run.id)
    assert %{shippers_created: 1, last_error: nil} = Repo.reload!(run)
  end

  test "a GS1 rejection fails the run and keeps the reason", ctx do
    assert {:ok, run} = BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs)

    MemberApiStub.fail_next({:invalid, "Plan allocation exhausted"})
    assert :done = BulkPack.pack_next_group(run.id)

    assert %{status: "failed", last_error: "Plan allocation exhausted"} = Repo.reload!(run)
    refute BulkPack.running?(ctx.organization.id, ctx.batch.id)
  end

  test "stopping a run leaves the remaining serials unpacked", ctx do
    assert {:ok, run} = BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs)
    assert :continue = BulkPack.pack_next_group(run.id)

    assert :ok = BulkPack.cancel(ctx.scope, run.id)
    assert :done = BulkPack.pack_next_group(run.id)

    assert length(shippers(ctx)) == 1
    assert Manufacturing.count_unpacked_serials(ctx.organization.id, ctx.batch.id) == 15
  end

  test "refuses a group size below one and a batch with nothing to pack", ctx do
    assert {:error, :invalid_group_size} = BulkPack.start(ctx.scope, ctx.batch, 0, ctx.attrs)

    Repo.update_all(from(s in Serial, where: s.manufacturer_batch_id == ^ctx.batch.id),
      set: [status: "damaged"]
    )

    assert {:error, :nothing_to_pack} = BulkPack.start(ctx.scope, ctx.batch, 10, ctx.attrs)
  end
end
