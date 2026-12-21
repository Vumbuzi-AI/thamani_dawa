defmodule ThamaniDawaWeb.Docs.Nav do
  @moduledoc """
  The structure of the public docs site: its pages, the sidebar sections, the
  top bar and the footer.

  Paths are relative to the docs host. Links to the portal and marketing site
  are absolute URLs on the app host, built with `ThamaniDawaWeb.Hosts`, so no
  host name is written in the docs.

  `built?: false` pages are designed and listed (the sidebar and search show
  them) but their LiveView lands in a later phase.
  """

  alias ThamaniDawa.PartnerDocs.Groups
  alias ThamaniDawaWeb.Docs.Strings
  alias ThamaniDawaWeb.Hosts

  @type page :: %{
          id: atom(),
          section: atom(),
          title: String.t(),
          path: String.t(),
          built?: boolean(),
          keywords: String.t()
        }

  # Sidebar order. Titles are the deck's "Sidebar pages" (Docs UI strings review).
  @pages [
    {:overview, :get_started, "Overview", "/overview", "guide overview roles"},
    {:manufacturer_quickstart, :get_started, "Manufacturer quickstart",
     "/quickstart/manufacturer", "manufacturer serial batch pack pallet shipment dispatch"},
    {:distributor_quickstart, :get_started, "Distributor quickstart", "/quickstart/distributor",
     "distributor receive receipts stock order shipment dispatch import"},
    {:sandbox, :get_started, "Test and live keys", "/sandbox",
     "sandbox test live mode keys credential revoke"},
    {:authentication, :concepts, "Authentication", "/authentication",
     "bearer tdp credential grants"},
    {:idempotency, :concepts, "Idempotency", "/idempotency", "idempotency key retry"},
    {:jobs, :concepts, "Jobs", "/jobs", "async jobs 202 poll results"},
    {:status_fields, :concepts, "Status fields", "/status-fields",
     "allocation_state physical_state epcis_state awaiting_dispatch dispatched cancelled"},
    {:errors, :concepts, "Errors", "/errors", "errors codes 400 401 403 404 409 422 429"},
    {:rate_limits, :concepts, "Rate limits", "/rate-limits", "rate limit 429 retry-after"},
    {:versioning, :concepts, "Versioning", "/versioning", "versioning v1 deprecation"},
    {:orders_and_shipments, :guides, "Orders and shipments", "/guides/orders-and-shipments",
     "orders shipments manifest dispatch"},
    {:manufacturer_workflow, :guides, "Manufacturer workflow", "/guides/manufacturer-workflow",
     "manufacturer serials logistic units pallet"},
    {:bulk_import, :guides, "Bulk import", "/guides/bulk-import", "csv json import manifest"},
    {:mcp_server, :ai_mcp, "MCP server", "/mcp-server",
     "mcp agent oauth claude chatgpt codex cursor gemini grok"},
    {:llms_txt, :ai_mcp, "llms.txt", "/llms.txt", "llms markdown"},
    {:webhooks, :tools, "Webhooks", "/webhooks", "webhooks signature retries delivery"},
    {:openapi, :tools, "OpenAPI file", "/openapi.yaml", "openapi yaml spec"},
    {:changelog, :tools, "Changelog", "/changelog", "changelog rss"}
  ]

  # Pages whose LiveView or route exists today.
  @built ~w(openapi overview manufacturer_quickstart distributor_quickstart authentication
            idempotency jobs status_fields errors rate_limits versioning orders_and_shipments
            manufacturer_workflow bulk_import webhooks mcp_server sandbox changelog llms_txt)a

  @sections [
    get_started: "nav_get_started",
    concepts: "nav_concepts",
    guides: "nav_guides",
    api_reference: "nav_api_reference",
    ai_mcp: "nav_ai_mcp",
    tools: "nav_tools"
  ]

  @doc false
  def on_mount(:default, _params, session, socket) do
    socket =
      socket
      |> Phoenix.Component.assign(:docs_prefix, session["docs_prefix"] || "")
      |> Phoenix.LiveView.attach_hook(:docs_canonical_url, :handle_params, fn _params,
                                                                              uri,
                                                                              socket ->
        socket =
          if socket.assigns.docs_prefix == "" do
            socket
          else
            Phoenix.Component.assign(socket, :canonical_url, Hosts.url(:app, URI.parse(uri).path))
          end

        {:cont, socket}
      end)

    {:cont, socket}
  end

  @doc "Resolves a docs link under its current mount point."
  def path("/" <> _ = path, prefix) when prefix != "" do
    if String.starts_with?(path, "//"), do: path, else: prefix <> path
  end

  def path(path, _prefix), do: path

  @doc "Every docs page in sidebar order."
  @spec pages() :: [page()]
  def pages do
    for {id, section, title, path, keywords} <- @pages do
      %{
        id: id,
        section: section,
        title: title,
        path: path,
        built?: id in @built,
        keywords: keywords
      }
    end
  end

  @doc "A page by id."
  def page!(id), do: Enum.find(pages(), &(&1.id == id)) || raise(ArgumentError, "no page #{id}")

  @doc "Sidebar sections in order: `{id, label}`."
  def sections, do: Enum.map(@sections, fn {id, key} -> {id, Strings.t(key)} end)

  @doc "The label of a section."
  def section_label(id), do: @sections |> Keyword.fetch!(id) |> Strings.t()

  @doc "The reference page path for an operation."
  def operation_path(operation_id), do: "/reference/" <> operation_id

  @doc "The path of a resource group's first page in the reference."
  def group_path(%{id: id}), do: "/reference#" <> id

  @doc "The resource groups, for the sidebar and the home page."
  def groups, do: Groups.all()

  @doc """
  The top bar's site links. Manufacturers and Distributors open the docs
  quickstarts: the app has no marketing page for either. There is no Compliance
  link, in either theme or in the mobile menu (Doop frames, 9 December 2026).
  """
  def top_links do
    [
      %{label: Strings.t("top_manufacturers"), href: page!(:manufacturer_quickstart).path},
      %{label: Strings.t("top_distributors"), href: page!(:distributor_quickstart).path},
      %{label: Strings.t("top_developers"), href: "/", current?: true}
    ]
  end

  @doc "Absolute URL of a path on the app host (portal and marketing site)."
  def app_url(path), do: Hosts.url(:app, path)

  @doc "Footer columns: `{heading, [%{label:, href:}]}`."
  def footer_columns do
    [
      {Strings.t("footer_platform"),
       [
         %{label: Strings.t("top_manufacturers"), href: page!(:manufacturer_quickstart).path},
         %{label: Strings.t("top_distributors"), href: page!(:distributor_quickstart).path},
         %{label: Strings.t("top_log_in"), href: app_url("/login")},
         %{label: Strings.t("footer_create_account"), href: app_url("/signup")}
       ]},
      {Strings.t("footer_developers"),
       [
         %{label: Strings.t("nav_get_started"), href: page!(:manufacturer_quickstart).path},
         %{label: Strings.t("nav_concepts"), href: page!(:authentication).path},
         %{label: Strings.t("nav_guides"), href: page!(:orders_and_shipments).path},
         %{label: Strings.t("nav_api_reference"), href: "/reference"},
         %{label: Strings.t("nav_ai_mcp"), href: page!(:mcp_server).path}
       ]},
      {Strings.t("footer_company"),
       [%{label: Strings.t("footer_contact"), href: app_url("/contact")}]},
      {Strings.t("footer_legal"),
       [
         %{label: Strings.t("footer_privacy"), href: app_url("/privacy")},
         %{label: Strings.t("footer_terms"), href: app_url("/terms")}
       ]}
    ]
  end
end
