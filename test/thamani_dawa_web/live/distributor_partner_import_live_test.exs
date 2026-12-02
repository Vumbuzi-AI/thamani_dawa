defmodule ThamaniDawaWeb.DistributorPartnerImportLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.{Partners, Repo, Sites}
  alias ThamaniDawa.Distributor.SerialReservation
  alias ThamaniDawa.Partners.{ImportWorker, Job, ParcelAllocationWorker}

  test "an authorized Distributor can preview, submit and retrieve results in the browser", %{
    conn: conn
  } do
    user = distributor_user_fixture(%{roles: [:admin, :distributor]})
    site = Sites.get_site!(user.organization_id, user.current_site_id)
    destination = destination_fixture(user.organization_id)
    batch = received_unit_fixture(user.organization_id, site.id, user.id)

    {:ok, _integration} =
      Partners.create_integration(user.organization_id, %{
        namespace: "browser-import",
        role: :distributor,
        site_ids: [site.id],
        grants: ~w(imports:write orders:write shipments:write jobs:read)
      })

    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/distributor/orders/import")

    headers =
      ~w(external_order_id external_shipment_id external_parcel_id ship_from_gln destination_gln gtin serial)

    row = [
      "PO-WEB",
      "SHIP-WEB",
      "PARCEL-WEB",
      site.gln,
      destination.gln,
      batch.gtin,
      batch.serial
    ]

    csv = [headers, row] |> NimbleCSV.RFC4180.dump_to_iodata() |> IO.iodata_to_binary()
    form = "#partner-manifest-upload"

    upload =
      file_input(view, form, :manifest, [%{name: "manifest.csv", content: csv, type: "text/csv"}])

    assert render_upload(upload, "manifest.csv") =~ "Manifest CSV"
    assert view |> element(form) |> render_submit() =~ "1 ready"
    assert Repo.aggregate(SerialReservation, :count) == 0
    assert view |> element("#submit-partner-manifest") |> render_click() =~ "Import status"

    job = Repo.get_by!(Job, kind: "import_submit")
    assert {:snooze, 5} = ImportWorker.perform(%Oban.Job{args: %{"job_id" => job.id}})
    allocation = Repo.get_by!(Job, kind: "allocate_parcels")
    assert :ok = ParcelAllocationWorker.perform(%Oban.Job{args: %{"job_id" => allocation.id}})
    assert :ok = ImportWorker.perform(%Oban.Job{args: %{"job_id" => job.id}})

    {:ok, completed, _html} = live(conn, ~p"/distributor/orders/import?#{[job: job.id]}")
    assert has_element?(completed, "#download-partner-manifest-results", "Download results")
    assert has_element?(completed, "#partner-manifest-results", "SHIP-WEB")
    assert Repo.aggregate(SerialReservation, :count) == 1
  end
end
