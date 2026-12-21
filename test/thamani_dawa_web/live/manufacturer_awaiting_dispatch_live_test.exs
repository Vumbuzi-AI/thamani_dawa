defmodule ThamaniDawaWeb.ManufacturerAwaitingDispatchLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Manufacturing.SsccBatch
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = organization_fixture(operating_models: [:manufacturer])
    {:ok, _prefix} = Organizations.add_gs1_prefix(organization, %{prefix: "0614141"})
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    %{
      conn: log_in_user(conn, user),
      organization: organization,
      user: user,
      origin: origin,
      destination: destination
    }
  end

  defp loose_shipper(ctx, opts \\ []) do
    ctx.organization.id
    |> pallet_ready_shipper_fixture(Keyword.put_new(opts, :to_gln, ctx.destination.gln))
    |> move_shipper_to_site(ctx.origin)
  end

  defp complete_batch(organization_id, batch_no) do
    Batch
    |> Repo.get_by!(organization_id: organization_id, batch_no: batch_no)
    |> Ecto.Changeset.change(status: "completed")
    |> Repo.update!()
  end

  defp link_batch(shipper, batch) do
    Repo.insert!(%SsccBatch{
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_batch_id: batch.id
    })
  end

  test "a batch is not offered whole when one of its shippers also holds another batch", ctx do
    mixed = loose_shipper(ctx, batch: "LOTMIXA")
    batch = complete_batch(ctx.organization.id, "LOTMIXA")
    _other = loose_shipper(ctx, batch: "LOTMIXB")
    other = complete_batch(ctx.organization.id, "LOTMIXB")
    link_batch(mixed, batch)
    link_batch(mixed, other)

    batch_ids =
      Enum.map(Manufacturing.list_awaiting_dispatch(ctx.organization.id).batches, & &1.batch.id)

    refute batch.id in batch_ids
  end

  test "awaiting stock filters by batch and date and groups by batch", ctx do
    a = loose_shipper(ctx, batch: "LOTFILTA")
    b = loose_shipper(ctx, batch: "LOTFILTB")

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    assert has_element?(view, "#awaiting-filter-lot-LOTFILTA")

    view |> element("#awaiting-filter-lot-LOTFILTA") |> render_click()
    assert has_element?(view, "#awaiting-shipper-#{a.id}")
    refute has_element?(view, "#awaiting-shipper-#{b.id}")

    view |> element("#awaiting-clear-filters") |> render_click()
    assert has_element?(view, "#awaiting-shipper-#{b.id}")

    {:ok, view, _html} =
      live(
        ctx.conn,
        ~p"/manufacturer/shipments?date=custom&date_from=2000-01-01&date_to=2000-01-02"
      )

    refute has_element?(view, "#awaiting-shipper-#{a.id}")

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments?group=batch")
    assert has_element?(view, "#awaiting-groups")
    refute has_element?(view, "#awaiting-dispatch")
  end

  test "a packed loose shipper waits for dispatch and leaves the list once dispatched", ctx do
    shipper = loose_shipper(ctx)

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    assert has_element?(view, "#awaiting-shipper-#{shipper.id}")

    view |> element("#awaiting-kind-pallet") |> render_click()
    assert_patch(view, ~p"/manufacturer/shipments?kind=pallet&tab=awaiting")
    refute has_element?(view, "#awaiting-shipper-#{shipper.id}")

    view |> element("#awaiting-kind-shipper") |> render_click()
    assert has_element?(view, "#awaiting-shipper-#{shipper.id}")

    view |> element("#awaiting-kind-all") |> render_click()
    assert has_element?(view, "#awaiting-shipper-#{shipper.id}")

    view |> element("#dispatch-shipper-#{shipper.id}") |> render_click()
    assert has_element?(view, "#dispatch-details")
    assert has_element?(view, "#dispatch-form")
    assert has_element?(view, "#dispatch-destination-gln", ctx.destination.gln)
    refute has_element?(view, "#dispatch_destination_gln")

    view
    |> form("#dispatch-form")
    |> render_submit()

    refute has_element?(view, "#awaiting-shipper-#{shipper.id}")

    shipper = Repo.get!(ShipperSscc, shipper.id)
    assert shipper.status == "in_transit"
    assert %DateTime{} = shipper.shipped_at
    assert shipper.manufacturer_shipment_id
  end

  test "shippers on a completed pallet are listed only under the pallet", ctx do
    {:ok, pallet} =
      manufacturer_pallet_fixture(ctx.organization.id, %{
        "code" => "006141410000000017",
        "status" => "completed",
        "from_gln" => ctx.origin.gln,
        "to_gln" => ctx.destination.gln
      })

    shipper = pallet_ready_shipper_fixture(ctx.organization.id, pallet: pallet)

    %{pallets: pallets, shippers: shippers} =
      Manufacturing.list_awaiting_dispatch(ctx.organization.id)

    assert Enum.map(pallets, & &1.id) == [pallet.id]
    refute Enum.any?(shippers, &(&1.id == shipper.id))
  end

  test "clicking a pallet shows its shippers and each shipper's serials", ctx do
    {:ok, pallet} =
      manufacturer_pallet_fixture(ctx.organization.id, %{
        "code" => "006141410000000017",
        "status" => "completed",
        "from_gln" => ctx.origin.gln,
        "to_gln" => ctx.destination.gln
      })

    [a, b] =
      for {batch, serial} <- [{"LOTVIEWA", "SER-A"}, {"LOTVIEWB", "SER-B"}] do
        ctx.organization.id
        |> pallet_ready_shipper_fixture(pallet: pallet, batch: batch)
        |> Ecto.Changeset.change(packed_serials: [serial])
        |> Repo.update!()
      end

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    view |> element("#awaiting-pallet-#{pallet.id}") |> render_click()
    assert has_element?(view, "#unit-view-tab-details.is-active")
    assert has_element?(view, "#dispatch-details", pallet.code)

    view |> element("#unit-view-tab-shippers") |> render_click()
    assert has_element?(view, "#unit-view-shipper-#{a.id}", a.code)

    view |> element("#unit-view-shipper-#{b.id}") |> render_click()
    assert has_element?(view, "#unit-view-serials-shipper", b.code)
    assert has_element?(view, "#unit-view-serials", "SER-B")
    refute has_element?(view, "#unit-view-serials", "SER-A")

    view |> element("#dispatch-start") |> render_click()
    assert has_element?(view, "#dispatch-form")
    refute has_element?(view, "#unit-view-tabs")
  end

  test "clicking a loose shipper shows its serials", ctx do
    shipper =
      ctx
      |> loose_shipper()
      |> Ecto.Changeset.change(packed_serials: ["SER-LOOSE"])
      |> Repo.update!()

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    view |> element("#awaiting-shipper-#{shipper.id}") |> render_click()
    refute has_element?(view, "#unit-view-tab-shippers")

    view |> element("#unit-view-tab-serials") |> render_click()
    assert has_element?(view, "#unit-view-serials", "SER-LOOSE")
  end

  test "a completed batch is offered whole and dispatching it ships every SSCC", ctx do
    first = loose_shipper(ctx, batch: "LOTWHOLE")
    batch = complete_batch(ctx.organization.id, "LOTWHOLE")
    second = loose_shipper(ctx, batch: "LOTOTHER")
    link_batch(first, batch)
    Repo.update!(Ecto.Changeset.change(second, manufacturer_batch_id: batch.id))

    %{batches: [listed]} = Manufacturing.list_awaiting_dispatch(ctx.organization.id)
    assert listed.batch.id == batch.id

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments?kind=batch")
    view |> element("#awaiting-batch-#{batch.id}") |> render_click()
    view |> element("#unit-view-tab-shippers") |> render_click()
    assert has_element?(view, "#unit-view-shipper-#{first.id}")
    assert has_element?(view, "#unit-view-shipper-#{second.id}")

    view |> element("#dispatch-batch-#{batch.id}") |> render_click()

    view
    |> form("#dispatch-form")
    |> render_submit()

    for shipper <- [first, second] do
      assert %DateTime{} = Repo.get!(ShipperSscc, shipper.id).shipped_at
    end
  end

  test "a batch is not offered whole once one of its shippers has shipped", ctx do
    first = loose_shipper(ctx, batch: "LOTSPLIT")
    batch = complete_batch(ctx.organization.id, "LOTSPLIT")
    second = loose_shipper(ctx, batch: "LOTSPLIT2")
    Repo.update!(Ecto.Changeset.change(second, manufacturer_batch_id: batch.id))
    Repo.update!(Ecto.Changeset.change(first, manufacturer_batch_id: batch.id))

    assert [_] = Manufacturing.list_awaiting_dispatch(ctx.organization.id).batches

    {:ok, _shipment} =
      Manufacturing.dispatch_unit(ctx.organization.id, ctx.user, {:shipper, first.id}, %{
        "destination_gln" => "0000000000000"
      })

    assert Manufacturing.list_awaiting_dispatch(ctx.organization.id).batches == []
  end

  test "expired stock is marked and cannot be dispatched, and is not counted as ready", ctx do
    ready = loose_shipper(ctx, batch: "LOTREADY")

    expired =
      ctx
      |> loose_shipper(batch: "LOTEXPIRED")
      |> Ecto.Changeset.change(expiry_date: ~D[2020-01-01])
      |> Repo.update!()

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    assert has_element?(view, "#dispatch-shipper-#{ready.id}")
    refute has_element?(view, "#dispatch-shipper-#{expired.id}")
    assert has_element?(view, "#blocked-shipper-#{expired.id}", "Expired")
    assert has_element?(view, "#awaiting-blocked-note", "1 item")

    view |> element("#awaiting-shipper-#{expired.id}") |> render_click()
    assert has_element?(view, "#dispatch-blocked")
    refute has_element?(view, "#dispatch-start")
  end

  test "the blocked list agrees with the dispatch check", ctx do
    {:ok, pallet} =
      manufacturer_pallet_fixture(ctx.organization.id, %{
        "code" => "006141410000000017",
        "status" => "completed",
        "from_gln" => ctx.origin.gln,
        "to_gln" => ctx.destination.gln
      })

    ctx.organization.id
    |> pallet_ready_shipper_fixture(pallet: pallet)
    |> Ecto.Changeset.change(status: "blocked")
    |> Repo.update!()

    ready = loose_shipper(ctx, batch: "LOTREADY")
    blocked = Manufacturing.list_awaiting_dispatch(ctx.organization.id).blocked

    assert blocked == %{{:pallet, pallet.id} => :shipper_blocked}

    assert {:error, :shipper_blocked} =
             Manufacturing.shipment_unit_eligibility(ctx.organization.id, pallet)

    assert :ok = Manufacturing.shipment_unit_eligibility(ctx.organization.id, ready)
  end

  test "the dispatched count goes up after a dispatch", ctx do
    shipper = loose_shipper(ctx)
    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    assert has_element?(view, "#awaiting-glance-dispatched", "0")

    view |> element("#dispatch-shipper-#{shipper.id}") |> render_click()
    view |> form("#dispatch-form") |> render_submit()

    assert has_element?(view, "#awaiting-glance-dispatched", "1")
    assert has_element?(view, "#shipments-dispatched-tab", "1")

    view |> element("#shipments-dispatched-tab") |> render_click()
    assert has_element?(view, "#shipments-dispatched-tab", "1")
  end

  test "a unit packed without a destination asks for one before dispatch", ctx do
    shipper =
      ctx
      |> loose_shipper()
      |> Ecto.Changeset.change(
        to_gln: nil,
        to_company_name: nil,
        to_address: nil,
        to_city: nil,
        order_number: nil
      )
      |> Repo.update!()

    {:ok, view, _html} = live(ctx.conn, ~p"/manufacturer/shipments")
    view |> element("#dispatch-shipper-#{shipper.id}") |> render_click()

    assert has_element?(view, "#dispatch-destination-picker")
    assert has_element?(view, "#dispatch-confirm[disabled]")

    view
    |> element("#dispatch-destination-gln-input")
    |> render_keyup(%{"value" => ctx.destination.gln})

    render_async(view)
    view |> element("#dispatch-destination-gln-option-#{ctx.destination.gln}") |> render_click()
    assert has_element?(view, "#dispatch-confirm:not([disabled])")
    view |> form("#dispatch-form", dispatch: %{order_number: "PO-NYERI-1"}) |> render_submit()

    refute has_element?(view, "#awaiting-shipper-#{shipper.id}")

    shipment =
      Repo.get!(
        ThamaniDawa.Manufacturing.Shipment,
        Repo.get!(ShipperSscc, shipper.id).manufacturer_shipment_id
      )

    assert shipment.destination_gln == ctx.destination.gln
    assert shipment.destination_company == ctx.destination.name
  end
end
