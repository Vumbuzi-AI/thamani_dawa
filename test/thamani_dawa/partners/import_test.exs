defmodule ThamaniDawa.Partners.ImportTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.{Partners, Repo}
  alias ThamaniDawa.Distributor.SerialReservation
  alias ThamaniDawa.Partners.{Import, ImportWorker, Job, ParcelAllocationWorker, Shipment}

  setup do
    org = distributor_organization_fixture()
    site = warehouse_fixture(org.id)
    dest = destination_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: site.id})
    first = received_unit_fixture(org.id, site.id, user.id)
    second = received_unit_fixture(org.id, site.id, user.id, %{product: first.product})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        namespace: "importer",
        role: :distributor,
        site_ids: [site.id],
        grants: ~w(imports:write orders:write shipments:write jobs:read)
      })

    %{integration: integration, site: site, dest: dest, first: first, second: second}
  end

  test "preview has no reservations, submission holds a bad shipment, and corrections replay successes",
       ctx do
    valid = entry(ctx, "one", ctx.first.serial)
    invalid = entry(ctx, "two", "not-on-hand")
    {:ok, preview} = submit(ctx, "preview", "validate", [valid, invalid])
    assert :ok = perform_preview_or_import(preview)
    assert %Job{state: "complete_with_errors"} = Repo.get!(Job, preview)
    assert Enum.map(Import.results(preview), & &1.state) == ["ready", "held"]
    assert Repo.aggregate(SerialReservation, :count) == 0
    assert Repo.aggregate(Shipment, :count) == 0

    {:ok, submission} = submit(ctx, "submit", "submit", [valid, invalid])
    run_to_completion(submission)
    assert Enum.map(Import.results(submission), & &1.state) == ["complete", "held"]
    assert Repo.aggregate(SerialReservation, :count) == 1
    assert Repo.aggregate(Shipment, :count) == 1

    corrected = entry(ctx, "two", ctx.second.serial)
    {:ok, retry} = submit(ctx, "corrected", "submit", [valid, corrected])
    run_to_completion(retry)
    assert Enum.map(Import.results(retry), & &1.state) == ["complete", "complete"]
    assert Repo.aggregate(SerialReservation, :count) == 2
    assert Repo.aggregate(Shipment, :count) == 2
    assert Enum.all?(Repo.all(Shipment), &(&1.physical_state == "awaiting_dispatch"))
  end

  test "rechecks mutable stock following a validate submission", ctx do
    input = entry(ctx, "one", ctx.first.serial)
    {:ok, preview} = submit(ctx, "check", "validate", [input])
    assert :ok = perform_preview_or_import(preview)
    assert [%Import{state: "ready"}] = Import.results(preview)

    ctx.first |> Ecto.Changeset.change(status: :quarantined) |> Repo.update!()
    {:ok, submission} = submit(ctx, "submit", "submit", [input])
    assert :ok = perform_preview_or_import(submission)
    assert [%Import{state: "held"}] = Import.results(submission)
    assert Repo.aggregate(SerialReservation, :count) == 0
  end

  defp entry(ctx, reference, serial) do
    %{
      "order" => %{
        "external_order_id" => "order-" <> reference,
        "ship_from_gln" => ctx.site.gln,
        "destination_gln" => ctx.dest.gln,
        "lines" => [%{"gtin" => ctx.first.gtin, "quantity" => 1}]
      },
      "shipment" => %{
        "external_shipment_id" => "shipment-" <> reference,
        "parcels" => [
          %{
            "external_parcel_id" => "parcel-" <> reference,
            "items" => [%{"gtin" => ctx.first.gtin, "serial" => serial}]
          }
        ]
      }
    }
  end

  defp submit(ctx, key, mode, entries) do
    assert {:ok, {202, %{"data" => %{"id" => id}}, _location}} =
             Import.create(ctx.integration, key, %{
               "mode" => mode,
               "ship_from_gln" => ctx.site.gln,
               "entries" => entries
             })

    {:ok, id}
  end

  defp run_to_completion(id) do
    assert {:snooze, 5} = perform_preview_or_import(id)

    for %Import{state: "allocating", data: data} <- Import.results(id) do
      assert :ok =
               ParcelAllocationWorker.perform(%Oban.Job{
                 args: %{"job_id" => data["allocation_job_id"]}
               })
    end

    assert :ok = perform_preview_or_import(id)
    assert :ok = perform_preview_or_import(id)
  end

  defp perform_preview_or_import(id), do: ImportWorker.perform(%Oban.Job{args: %{"job_id" => id}})
end
