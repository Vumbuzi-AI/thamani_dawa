defmodule ThamaniDawaWeb.ManufacturerEpcisLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.UserAuth

  test "manufacturer events only require the manufacturer TNT key", %{conn: conn} do
    organization =
      manufacturer_organization_fixture(%{
        operating_models: [:manufacturer, :distributor, :pharmacy]
      })

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        roles: [:admin, :manufacturer]
      })

    {:ok, _organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {product, batch, event} = batch_event_fixture(organization, "pending")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    refute has_element?(view, "#epcis-api-keys-link")
    assert has_element?(view, "#epcis-batch-#{batch.id}")
    assert has_element?(view, "#epcis-batch-title-#{batch.id}", batch.batch_no)
    assert has_element?(view, "#send-epcis-batch-#{batch.id}:not([disabled])")
    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{event.id}", "Pending")
    assert_batch_card_header(view, batch, product)
    refute has_element?(view, "#epcis-send-now")
    refute has_element?(view, "#epcis-mode-automatic")
    refute has_element?(view, "#epcis-mode-manual")
  end

  test "batch rows hide the per-event send, resubmit and discard controls", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {:ok, _organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {product, batch, pending} = batch_event_fixture(organization, "pending")
    rejected = insert_event(organization.id, "rejected", batch.id)

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{pending.id}")
    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{rejected.id}")
    assert_batch_card_header(view, batch, product)
    assert has_element?(view, "#send-epcis-batch-#{batch.id}")
    refute has_element?(view, "#send-epcis-event-#{pending.id}")
    refute has_element?(view, "#send-epcis-event-#{rejected.id}")
    refute has_element?(view, "#resubmit-epcis-event-#{rejected.id}")
    refute has_element?(view, "#discard-epcis-event-#{rejected.id}")
  end

  test "status tabs filter each batch's events", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {_product, batch, pending} = batch_event_fixture(organization, "pending")
    rejected = insert_event(organization.id, "rejected", batch.id)

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    view |> element("#epcis-status-tab-attention") |> render_click()

    assert has_element?(view, "#epcis-status-tab-attention.is-active")
    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{rejected.id}")
    refute has_element?(view, "#epcis-batch-#{batch.id}-event-#{pending.id}")

    view |> element("#epcis-status-tab-sent") |> render_click()
    refute has_element?(view, "#epcis-batch-#{batch.id}")
  end

  test "batch sending enqueues one forced batch-scoped job after confirmation", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {:ok, _organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {_product, batch, event} = batch_event_fixture(organization, "pending")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    view |> element("#send-epcis-batch-#{batch.id}") |> render_click()
    assert has_element?(view, "#send-epcis-batch-#{batch.id}-confirm")

    view |> element("#send-epcis-batch-#{batch.id}-confirm") |> render_click()

    assert has_element?(view, "#flash-group .td-toast", "Sending 1 pending event")
    refute has_element?(view, "#send-epcis-batch-#{batch.id}-confirm")
    assert Repo.reload!(event).status == "pending"

    jobs =
      Oban.Job
      |> Repo.all()
      |> Enum.filter(
        &(&1.worker == "ThamaniDawa.Epcis.SubmissionWorker" and &1.args["batch_id"] == batch.id)
      )

    assert [%Oban.Job{args: args}] = jobs
    assert args["organization_id"] == organization.id
    assert args["batch_id"] == batch.id
    assert args["forced"] == true
  end

  test "batch sending without a manufacturer TNT key is refused", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {_product, batch, _event} = batch_event_fixture(organization, "pending")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#send-epcis-batch-#{batch.id}[disabled]")

    render_click(view, "send_batch", %{"id" => batch.id})

    assert has_element?(view, "#flash-group .td-toast", "PPB TNT API key")
    refute Enum.any?(Repo.all(Oban.Job), &(&1.args["batch_id"] == batch.id))
  end

  test "batch-number search replaces the status filter", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {:ok, _organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {_first_product, first_batch, _first_event} = batch_event_fixture(organization, "pending")
    {_second_product, second_batch, _second_event} = batch_event_fixture(organization, "pending")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, ".td-card #epcis-batch-search-form.td-table-search.is-full")

    assert has_element?(
             view,
             "#epcis-batch-search-form input[placeholder='Search by batch number']"
           )

    refute has_element?(view, "#epcis-status-filters")
    refute has_element?(view, "#status-filter-dropdown-button")
    refute has_element?(view, "#status-filter-dropdown-menu")
    refute has_element?(view, "#epcis-filter-all")
    refute has_element?(view, "#epcis-filter-all", "All events")

    assert has_element?(view, "#epcis-batch-#{first_batch.id}")
    assert has_element?(view, "#epcis-batch-#{second_batch.id}")

    render_change(view, "search", %{"search" => first_batch.batch_no})

    assert has_element?(view, "#epcis-batch-#{first_batch.id}")
    refute has_element?(view, "#epcis-batch-#{second_batch.id}")

    render_change(view, "search", %{"search" => ""})

    assert has_element?(view, "#epcis-batch-#{first_batch.id}")
    assert has_element?(view, "#epcis-batch-#{second_batch.id}")
  end

  test "batch event groups are paginated ten at a time", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})

    for _index <- 1..11 do
      batch_event_fixture(organization, "pending")
    end

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#epcis-batches-pagination", "1 to 10 of 11 batches")

    view
    |> element("#epcis-batches-pagination button[aria-label='Next page']")
    |> render_click()

    assert has_element?(view, "#epcis-batches-pagination", "11 to 11 of 11 batches")

    assert has_element?(
             view,
             "#epcis-batches-pagination button[aria-label='Next page'][disabled]"
           )
  end

  test "admins do not see a reporting policy control", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      AccountsFixtures.staff_fixture(%{
        organization_id: organization.id,
        site_ids: [site.id],
        roles: [:admin, :manufacturer]
      })

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    refute has_element?(view, "#epcis-reporting-policy")
    refute has_element?(view, "#epcis-policy-on-batch-completion")
    refute has_element?(view, "#epcis-policy-immediate")

    refute Map.has_key?(
             Organizations.get_organization!(organization.id),
             :manufacturer_reporting_policy
           )
  end

  test "operators do not see the reporting policy control", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    refute has_element?(view, "#epcis-reporting-policy")
    refute has_element?(view, "#epcis-policy-on-batch-completion")
    refute has_element?(view, "#epcis-policy-immediate")
  end

  test "shows a banner while the manufacturer tier is paused", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})

    {:ok, organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {:ok, _organization} = Organizations.pause_epcis_tier(organization, "manufacturer", "bad key")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#epcis-tier-paused")
  end

  test "events tied to no batch show in an unbatched group that can be sent", %{conn: conn} do
    organization = manufacturer_organization_fixture()

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        roles: [:admin, :manufacturer]
      })

    {:ok, _organization} = Organizations.set_epcis_api_key(organization, "manufacturer", "key")
    {_product, batch, batched} = batch_event_fixture(organization, "pending")
    orphan = insert_event(organization.id, "pending")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{batched.id}")
    assert has_element?(view, "#epcis-batch-unbatched")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{orphan.id}")
    assert has_element?(view, "#send-epcis-batch-unbatched:not([disabled])")

    view |> element("#epcis-status-tab-sent") |> render_click()
    refute has_element?(view, "#epcis-batch-unbatched")

    view |> element("#epcis-status-tab-pending") |> render_click()
    view |> element("#send-epcis-batch-unbatched") |> render_click()
    view |> element("#send-epcis-batch-unbatched-confirm") |> render_click()

    assert Enum.any?(
             Repo.all(Oban.Job),
             &(&1.worker == "ThamaniDawa.Epcis.SubmissionWorker" and
                 &1.args["organization_id"] == organization.id and &1.args["unbatched"] == true and
                 &1.args["forced"] == true)
           )
  end

  test "blocked events show on the manufacturer reporting UI as not sent", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    user = manufacturer_user_fixture(%{organization_id: organization.id})
    {_product, batch, blocked} = batch_event_fixture(organization, "blocked")

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis")

    assert has_element?(view, "#epcis-batch-#{batch.id}")
    assert has_element?(view, "#epcis-batch-#{batch.id}-event-#{blocked.id}", "Not sent")
    refute has_element?(view, "#epcis-filter-blocked")
  end

  defp assert_batch_card_header(view, batch, product) do
    details_id = "epcis-batch-details-#{batch.id}"

    assert has_element?(view, "#epcis-batch-title-#{batch.id}", batch.batch_no)
    assert has_element?(view, "#epcis-batch-#{batch.id} .td-key-row-meta", product.name)
    assert has_element?(view, "#epcis-batch-#{batch.id} .td-mono", product.gtin)

    assert has_element?(
             view,
             ~s(#toggle-epcis-batch-#{batch.id}[aria-expanded='false'][aria-controls='#{details_id}'])
           )

    assert has_element?(view, "##{details_id}:not(.is-open)")
    assert has_element?(view, "#send-epcis-batch-#{batch.id}")
    refute has_element?(view, "#epcis-batch-#{batch.id} .td-key-row-actions .td-badge")
    refute has_element?(view, "#epcis-batch-#{batch.id} .td-tnt-toolbar")
    refute has_element?(view, "#epcis-batch-#{batch.id} .td-note")
  end

  test "the site filter narrows events to one site and hides the location column", %{conn: conn} do
    organization = manufacturer_organization_fixture()

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        roles: [:admin, :manufacturer]
      })

    site_a = manufacturing_site_fixture(organization.id)
    site_b = manufacturing_site_fixture(organization.id)
    product = manufacturer_product_fixture(organization.id)
    batch_a = manufacturer_batch_fixture(organization.id, product.id)
    batch_b = manufacturer_batch_fixture(organization.id, product.id)
    event_a = insert_event(organization.id, "accepted", batch_a.id, site_a.gln)
    event_b = insert_event(organization.id, "accepted", batch_b.id, site_b.gln)

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/epcis?site_id=")

    assert has_element?(view, "#epcis-site-chip-site")
    assert has_element?(view, "#epcis-batch-#{batch_a.id}-event-#{event_a.id}")
    assert has_element?(view, "#epcis-batch-#{batch_b.id}-event-#{event_b.id}")
    assert has_element?(view, "th", "Location")

    render_click(view, "set_site", %{"value" => site_a.gln})

    assert has_element?(view, "#epcis-batch-#{batch_a.id}-event-#{event_a.id}")
    refute has_element?(view, "#epcis-batch-#{batch_b.id}-event-#{event_b.id}")
    refute has_element?(view, "th", "Location")
  end

  defp batch_event_fixture(organization, status) do
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)
    {product, batch, insert_event(organization.id, status, batch.id)}
  end

  defp insert_event(organization_id, status, batch_id \\ nil, gln \\ nil) do
    %OutboxEvent{
      organization_id: organization_id,
      manufacturer_batch_id: batch_id,
      event_id: Ecto.UUID.generate(),
      event_type: "packing",
      participant_tier: "manufacturer",
      payload: event_payload(gln || default_site_gln(organization_id)),
      occurred_at: DateTime.utc_now() |> DateTime.truncate(:second),
      status: status,
      source_type: "manufacturer_shipper_sscc",
      source_id: -1
    }
    |> Repo.insert!()
  end

  defp default_site_gln(organization_id) do
    organization_id |> ThamaniDawa.Sites.list_sites() |> List.first() |> then(&(&1 && &1.gln))
  end

  defp event_payload(nil), do: %{"bizStep" => "packing"}

  defp event_payload(gln) do
    {:ok, urn} = ThamaniDawa.Epcis.Urn.sgln(gln, 7)
    %{"bizStep" => "packing", "bizLocation" => %{"id" => urn}}
  end
end
