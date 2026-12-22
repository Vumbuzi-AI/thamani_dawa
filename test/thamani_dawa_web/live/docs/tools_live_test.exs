defmodule ThamaniDawaWeb.Docs.ToolsLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ThamaniDawa.PartnerDocs.Changelog
  alias ThamaniDawaWeb.Docs.{Strings, ToolsLive}
  alias ThamaniDawaWeb.Hosts

  setup do
    original = Application.fetch_env!(:thamani_dawa, Hosts)

    Application.put_env(:thamani_dawa, Hosts,
      app: "localhost",
      docs: "docs.localhost",
      api: "api.localhost",
      sandbox_api: "sandbox-api.localhost",
      redirect_developers: false
    )

    on_exit(fn -> Application.put_env(:thamani_dawa, Hosts, original) end)
    {:ok, conn: Map.put(build_conn(), :host, "docs.localhost")}
  end

  describe "webhooks" do
    test "the retry table comes from the worker: 13 attempts over about 16 hours" do
      assert ToolsLive.max_attempts() == 13
      {rows, total} = ToolsLive.retry_schedule()
      assert Enum.map(rows, &elem(&1, 0)) == Enum.to_list(2..13)
      assert hd(rows) == {2, 30}
      assert List.last(rows) == {13, 14_400}
      assert_in_delta total / 3600, 16.26, 0.01
    end

    test "the page shows live events, the retry total and an empty delivery log", %{conn: conn} do
      {:ok, view, html} = live(conn, "/webhooks")

      for type <- ThamaniDawa.Partners.Webhooks.event_types(), do: assert(html =~ type)
      refute html =~ "serial_batch.issued"
      assert has_element?(view, "#retry-total", "16 h")
      assert has_element?(view, "#retries", "#13")
      refute has_element?(view, "#retries", "#14")
      assert has_element?(view, "#delivery-log-empty")
      assert has_element?(view, "#delivery-log", "/webhook-deliveries/{id}/redeliver")
      assert has_element?(view, "#verify-signature-tab-python")
    end
  end

  describe "sandbox" do
    test "one base URL for test and live keys; the keys table is sample data", %{conn: conn} do
      {:ok, view, html} = live(conn, "/sandbox")

      assert has_element?(view, "#api-base", Hosts.url(:app, "/partner/v1"))
      assert has_element?(view, "#test-mode-row")
      assert has_element?(view, "#live-mode-row")
      refute html =~ Hosts.host(:sandbox_api)
      assert has_element?(view, "#keys th", "Credential")
      refute has_element?(view, "#keys th", "Prefix")
      assert has_element?(view, "#keys", "stored as a SHA-256 hash")
      assert html =~ Strings.t("sandbox_mode_caption")
      assert has_element?(view, "#sample-data-chip")
      assert has_element?(view, "#sample-data-caption")

      keys_url = Hosts.url(:app, "/onboarding/api-keys")
      assert has_element?(view, ~s(a#new-key[href="#{keys_url}"]))
      assert has_element?(view, ~s(a.tl-revoke[href="#{keys_url}"]))
      assert has_element?(view, "#sandbox-me-curl", Hosts.url(:app, "/partner/v1/me"))

      # The sample is meant for a test key, so its response says test mode.
      assert has_element?(view, "#sandbox-me-response", ~s("mode": "test"))

      # Long names and grants stay on one line; the full text is in the title.
      assert has_element?(view, ~s(td.cut.tl-name[title]))
      assert has_element?(view, ~s(td.cut.tl-grants[title]))
    end
  end

  describe "changelog" do
    test "every route in changelog.exs is a spec operation" do
      assert Changelog.unknown_routes() == []
      assert [%{date: nil, version: "/partner/v1"} | released] = Changelog.entries()
      assert released == Changelog.released()
      assert Enum.all?(released, &match?(%Date{}, &1.date))
    end

    test "the page lists the planned entry under /partner/v1 and links the feed", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/changelog")

      assert has_element?(view, "#entry-0", Strings.t("changelog_planned"))
      assert has_element?(view, "#entry-0", "/partner/v1")
      assert has_element?(view, "#entry-0", "GET /trace/{identifier}")
      assert has_element?(view, "#entry-0", Strings.t("changelog_planned_summary"))

      # The Planned entry lists every planned operation in the spec.
      [planned | _] = Changelog.entries()
      planned_routes = planned.changes |> Enum.flat_map(&elem(&1, 1)) |> Enum.sort()

      spec_routes =
        for op <- ThamaniDawa.PartnerDocs.Spec.planned_operations(),
            do: String.upcase(Atom.to_string(op.method)) <> " " <> op.path

      assert planned_routes == Enum.sort(spec_routes)
      assert has_element?(view, "#rss-link[href='#{Hosts.url(:docs, "/changelog.rss")}']")
      assert has_element?(view, "#entry-1 a.chip-op", "GET /me")
    end
  end
end
