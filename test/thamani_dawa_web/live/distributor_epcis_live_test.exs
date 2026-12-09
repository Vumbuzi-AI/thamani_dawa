defmodule ThamaniDawaWeb.DistributorEpcisLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})

    conn =
      conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)

    %{conn: conn, distributor: distributor}
  end

  test "lists outbox events with their status", %{conn: conn, distributor: distributor} do
    accepted = insert_event(distributor.organization_id, "accepted")
    pending = insert_event(distributor.organization_id, "pending")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-batch-unbatched-event-#{accepted.id}", "Sent")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{pending.id}", "Pending")
  end

  test "hides events from other tiers", %{conn: conn, distributor: distributor} do
    own = insert_event(distributor.organization_id, "accepted")

    other_tier =
      distributor.organization_id |> insert_event("accepted") |> tier!("manufacturer")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-batch-unbatched-event-#{own.id}")
    refute has_element?(view, "#epcis-batch-unbatched-event-#{other_tier.id}")
  end

  test "filters events by status and can return to all events", %{
    conn: conn,
    distributor: distributor
  } do
    accepted = insert_event(distributor.organization_id, "accepted")
    pending = insert_event(distributor.organization_id, "pending")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    view |> element("#epcis-status-tab-pending") |> render_click()

    assert has_element?(view, "#epcis-status-tab-pending.is-active")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{pending.id}", "Pending")
    refute has_element?(view, "#epcis-batch-unbatched-event-#{accepted.id}")

    view |> element("#epcis-status-tab-all") |> render_click()

    assert has_element?(view, "#epcis-status-tab-all.is-active")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{accepted.id}", "Sent")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{pending.id}", "Pending")
  end

  test "groups rejected and blocked events under needs attention", %{
    conn: conn,
    distributor: distributor
  } do
    rejected = insert_event(distributor.organization_id, "rejected")
    accepted = insert_event(distributor.organization_id, "accepted")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    view |> element("#epcis-status-tab-attention") |> render_click()
    assert has_element?(view, "#epcis-batch-unbatched-event-#{rejected.id}")
    refute has_element?(view, "#epcis-batch-unbatched-event-#{accepted.id}")

    view |> element("#epcis-status-tab-sent") |> render_click()
    assert has_element?(view, "#epcis-batch-unbatched-event-#{accepted.id}")
    refute has_element?(view, "#epcis-batch-unbatched-event-#{rejected.id}")
  end

  test "warns when hub submission is disabled", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")
    assert has_element?(view, "#epcis-submission-disabled")
  end

  test "shows reporting controls and points to API keys when none is saved", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-reporting-controls")
    assert has_element?(view, "#epcis-mode-automatic[aria-pressed='true']")
    assert has_element?(view, "#epcis-send-now[disabled]")
    refute has_element?(view, "#epcis-api-key-settings")
    assert has_element?(view, "#epcis-api-keys-link", "Integrations")
  end

  test "refuses to send events while no TNT API key is saved", %{
    conn: conn,
    distributor: distributor
  } do
    org = ThamaniDawa.Organizations.get_organization!(distributor.organization_id)
    {:ok, _} = ThamaniDawa.Organizations.update_epcis_submission_mode(org, "manual")
    pending = insert_event(distributor.organization_id, "pending")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-send-now[disabled]")
    view |> element("#send-epcis-event-#{pending.id}") |> render_click()
    view |> element("#send-epcis-event-#{pending.id}-confirm") |> render_click()

    assert ThamaniDawa.Repo.reload!(pending).status == "pending"
  end

  test "flags a halted queue when a rejected event blocks the org", %{
    conn: conn,
    distributor: distributor
  } do
    rejected = insert_event(distributor.organization_id, "rejected")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-queue-halted")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{rejected.id}", "Failed")
    assert has_element?(view, "#discard-epcis-event-#{rejected.id}", "Discard")
    assert has_element?(view, "#resubmit-epcis-event-#{rejected.id}", "Resubmit anyway")
  end

  test "opening a rejected event shows the overview, with the Hub response one tab away", %{
    conn: conn,
    distributor: distributor
  } do
    rejected = insert_event(distributor.organization_id, "rejected")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    view |> element("#inspect-epcis-event-#{rejected.id}") |> render_click()

    assert has_element?(view, "#epcis-inspect-overview")
    view |> element("#epcis-inspect-tab-issues") |> render_click()
    assert has_element?(view, "#epcis-payload-modal", "MISSING_NEEDED_FIELDS")
  end

  test "discarding a rejected event removes it and clears the halt", %{
    conn: conn,
    distributor: distributor
  } do
    rejected = insert_event(distributor.organization_id, "rejected")
    pending = insert_event(distributor.organization_id, "pending")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-queue-halted")

    view |> element("#discard-epcis-event-#{rejected.id}") |> render_click()
    view |> element("#discard-epcis-event-#{rejected.id}-confirm") |> render_click()

    assert ThamaniDawa.Repo.get(OutboxEvent, rejected.id) == nil
    refute has_element?(view, "#epcis-batch-unbatched-event-#{rejected.id}")
    refute has_element?(view, "#epcis-queue-halted")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{pending.id}", "Pending")
    assert has_element?(view, "#flash-group .td-toast.is-success", "discarded")
  end

  test "resubmitting a rejected event requeues it with the same eventID", %{
    conn: conn,
    distributor: distributor
  } do
    rejected = insert_event(distributor.organization_id, "rejected")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    view |> element("#resubmit-epcis-event-#{rejected.id}") |> render_click()
    view |> element("#resubmit-epcis-event-#{rejected.id}-confirm") |> render_click()

    assert [%OutboxEvent{} = event] = Outbox.pending_for_organization(distributor.organization_id)
    assert event.id == rejected.id
    assert event.event_id == rejected.event_id

    assert has_element?(view, "#flash-group .td-toast.is-success", "requeued")
    refute has_element?(view, ".alert-info")
  end

  test "blocked events are absent from the distributor reporting UI", %{
    conn: conn,
    distributor: distributor
  } do
    blocked = insert_event(distributor.organization_id, "blocked")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    refute has_element?(view, "#epcis-batch-unbatched-event-#{blocked.id}")
    refute has_element?(view, "#resubmit-epcis-event-#{blocked.id}")
    refute has_element?(view, "#epcis-filter-blocked")
  end

  test "warning events surface their stored warnings", %{conn: conn, distributor: distributor} do
    event = insert_event(distributor.organization_id, "warning")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    assert has_element?(view, "#epcis-batch-unbatched-event-#{event.id}", "Sent with warnings")
    view |> element("#inspect-epcis-event-#{event.id}") |> render_click()
    assert has_element?(view, "#epcis-inspect-overview")
    view |> element("#epcis-inspect-tab-issues") |> render_click()
    assert has_element?(view, "#epcis-payload-modal", "UNKNOWN_SGLN")
    assert has_element?(view, "#epcis-payload-modal", "Location is not registered")
  end

  test "groups events by the batch they cover", %{conn: conn, distributor: distributor} do
    lot_event =
      distributor.organization_id
      |> insert_event("accepted")
      |> Ecto.Changeset.change(
        payload: %{
          "bizStep" => "decommissioning",
          "bizLocation" => %{"id" => site_urn(distributor.organization_id)},
          "quantityList" => [
            %{"epcClass" => "urn:epc:class:lgtin:6160001.000001.LOT-GROUP-1", "quantity" => 5}
          ]
        }
      )
      |> ThamaniDawa.Repo.update!()

    loose = insert_event(distributor.organization_id, "pending")

    {:ok, view, _html} = live(conn, ~p"/distributor/epcis")

    group_id = "b#{:erlang.phash2({"06160001000011", "LOT-GROUP-1"})}"
    assert has_element?(view, "#epcis-batch-title-#{group_id}", "Batch LOT-GROUP-1")
    assert has_element?(view, "#epcis-batch-#{group_id}-event-#{lot_event.id}")
    assert has_element?(view, "#epcis-batch-unbatched-event-#{loose.id}")

    view |> element("#epcis-batch-search-form") |> render_change(%{"search" => "group-1"})

    assert has_element?(view, "#epcis-batch-#{group_id}-event-#{lot_event.id}")
    refute has_element?(view, "#epcis-batch-unbatched-event-#{loose.id}")
  end

  defp tier!(event, tier) do
    event |> Ecto.Changeset.change(participant_tier: tier) |> ThamaniDawa.Repo.update!()
  end

  defp site_urn(organization_id) do
    [site | _] = ThamaniDawa.Sites.list_sites(organization_id)
    {:ok, urn} = ThamaniDawa.Epcis.Urn.sgln(site.gln, 7)
    urn
  end

  defp insert_event(organization_id, status) do
    response =
      case status do
        "warning" ->
          %{
            "warnings" => [
              %{
                "code" => "UNKNOWN_SGLN",
                "message" => "Location is not registered",
                "severity" => "warning"
              }
            ]
          }

        "rejected" ->
          %{"raw" => "MISSING_NEEDED_FIELDS"}

        _ ->
          %{}
      end

    %OutboxEvent{
      organization_id: organization_id,
      event_id: Ecto.UUID.generate(),
      event_type: "receiving",
      participant_tier: "distributor",
      payload: %{"bizStep" => "receiving", "bizLocation" => %{"id" => site_urn(organization_id)}},
      occurred_at: DateTime.utc_now() |> DateTime.truncate(:second),
      status: status,
      blocked_reason: if(status == "blocked", do: "Missing partner GLN"),
      http_status: if(status in ~w(accepted warning rejected), do: 202),
      response: response,
      source_type: "goods_receipt",
      source_id: 1
    }
    |> ThamaniDawa.Repo.insert!()
  end
end
