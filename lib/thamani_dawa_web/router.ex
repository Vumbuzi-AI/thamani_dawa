defmodule ThamaniDawaWeb.Router do
  use ThamaniDawaWeb, :router

  import ThamaniDawaWeb.UserAuth

  def on_mount({:require_admin_or_capability, capability}, _params, _session, socket) do
    scope = socket.assigns[:current_scope]

    if ThamaniDawa.Accounts.Scope.admin?(scope) or
         ThamaniDawa.Authorization.can?(scope, capability) do
      scope = %{scope | capabilities: MapSet.put(scope.capabilities, capability)}
      {:cont, Phoenix.Component.assign(socket, :current_scope, scope)}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:error, "You don't have permission for that action.")
       |> Phoenix.LiveView.redirect(to: "/")}
    end
  end

  # Keep one connection across operation pages, while retaining each route's
  # original authorization policy. Ambiguous view/action pairs stay isolated.
  def on_mount(:require_clinical_inventory, _params, _session, socket) do
    scope = socket.assigns.current_scope

    if ThamaniDawaWeb.Portals.clinical_inventory?(scope) do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ThamaniDawaWeb.Portals.default_path(scope))}
    end
  end

  # The setup wizard creates the shared catalog before entering a site's operations.
  def on_mount(
        :require_product_site,
        %{"return_to" => "onboarding"},
        _session,
        %{assigns: %{live_action: :new}} = socket
      ),
      do: {:cont, socket}

  def on_mount(:require_product_site, _params, _session, socket) do
    if socket.assigns.current_scope.current_site_id do
      {:cont, socket}
    else
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(:info, "Choose an individual site to view products.")
       |> Phoenix.LiveView.redirect(to: "/org/sites")}
    end
  end

  def on_mount(:operations_access, params, session, socket) do
    case run_operations_hooks(socket, params, session) do
      {:cont, allowed} ->
        {:cont,
         Phoenix.LiveView.attach_hook(allowed, :operations_access, :handle_params, fn params,
                                                                                      _uri,
                                                                                      current ->
           run_operations_hooks(current, params, session)
         end)}

      denied ->
        denied
    end
  end

  defp run_operations_hooks(socket, params, session) do
    Enum.reduce_while(
      operations_hooks(socket.view, socket.assigns.live_action),
      {:cont, socket},
      fn
        {module, policy}, {:cont, current} ->
          case module.on_mount(policy, params, session, current) do
            {:cont, next} -> {:cont, {:cont, next}}
            {:halt, next} -> {:halt, {:halt, next}}
          end
      end
    )
  end

  def operations_hooks(view, _action)
      when view in [
             ThamaniDawaWeb.ProductLive.Index,
             ThamaniDawaWeb.ProductLive.Show,
             ThamaniDawaWeb.ProductLive.Import
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_admin},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, :require_product_site}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.SupplierLive.Index, :index},
             {ThamaniDawaWeb.SupplierLive.Index, :new},
             {ThamaniDawaWeb.SupplierLive.Index, :edit},
             {ThamaniDawaWeb.RequisitionQueueLive.Index, :index},
             {ThamaniDawaWeb.RequisitionQueueLive.Index, :review},
             {ThamaniDawaWeb.RequisitionQueueLive.Index, :reject},
             {ThamaniDawaWeb.RequisitionQueueLive.Index, :fulfill},
             {ThamaniDawaWeb.RequisitionQueueLive.Show, :show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_admin},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, :require_clinical_inventory}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.OnboardingLive, :index},
             {ThamaniDawaWeb.OrgDashboardLive, :index},
             {ThamaniDawaWeb.EarningsLive, :index},
             {ThamaniDawaWeb.SiteLive.Index, :index},
             {ThamaniDawaWeb.SiteLive.Index, :new},
             {ThamaniDawaWeb.SiteLive.Show, :show},
             {ThamaniDawaWeb.SiteLive.Index, :edit},
             {ThamaniDawaWeb.BatchLive.Show, :show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_admin},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.DistributorReceivingLive, :org_index},
             {ThamaniDawaWeb.DistributorReceivingLive, :org_new},
             {ThamaniDawaWeb.DistributorGoodsReceiptLive, :org_show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, {:require_admin_or_capability, :dist_view}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.TeamLive.Index, :index}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, {:require_admin_or_capability, :org_team_view}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.TeamLive.Index, :new},
             {ThamaniDawaWeb.TeamLive.Index, :edit}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, {:require_admin_or_capability, :org_roles_manage}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.StockTakeQueueLive.Index, :index},
             {ThamaniDawaWeb.StockTakeQueueLive.Index, :approve},
             {ThamaniDawaWeb.StockTakeQueueLive.Index, :reject},
             {ThamaniDawaWeb.StockTakeQueueLive.Show, :show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.Router, {:require_admin_or_capability, :dist_stock_take}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.InventoryDisposalQueueLive.Index, :index},
             {ThamaniDawaWeb.InventoryDisposalQueueLive.Index, :approve},
             {ThamaniDawaWeb.InventoryDisposalQueueLive.Index, :reject},
             {ThamaniDawaWeb.InventoryDisposalQueueLive.Show, :show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :dist_view}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.OnboardingKeysLive, :index},
             {ThamaniDawaWeb.PartnerApiLive, :index},
             {ThamaniDawaWeb.PartnerApiLive, :new},
             {ThamaniDawaWeb.PartnerApiLive, :docs},
             {ThamaniDawaWeb.PartnerWebhooksLive, :endpoints},
             {ThamaniDawaWeb.PartnerWebhooksLive, :new},
             {ThamaniDawaWeb.PartnerWebhooksLive, :edit},
             {ThamaniDawaWeb.PartnerWebhooksLive, :deliveries},
             {ThamaniDawaWeb.PartnerWebhooksLive, :events}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :integrations_manage}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.RolesLive.Index, :index},
             {ThamaniDawaWeb.RolesLive.Index, :new},
             {ThamaniDawaWeb.RolesLive.Index, :edit}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_admin},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :org_roles_manage}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.DistributorDashboardLive, :index},
             {ThamaniDawaWeb.DistributorShipmentLive.Index, :index},
             {ThamaniDawaWeb.CustomerLive.Index, :distributor},
             {ThamaniDawaWeb.CustomerLive.Index, :distributor_new},
             {ThamaniDawaWeb.CustomerLive.Index, :distributor_edit},
             {ThamaniDawaWeb.DistributorShipmentLive.Form, :new},
             {ThamaniDawaWeb.DistributorShipmentLive.Import, :import},
             {ThamaniDawaWeb.DistributorShipmentLive.Form, :edit},
             {ThamaniDawaWeb.DistributorShipmentLive.Pack, :pack},
             {ThamaniDawaWeb.DistributorShipmentLive.BreakBulk, :break_bulk},
             {ThamaniDawaWeb.DistributorShipmentLive.Document, :delivery_note},
             {ThamaniDawaWeb.DistributorShipmentLive.Document, :packing_list},
             {ThamaniDawaWeb.DistributorShipmentLive.Show, :show},
             {ThamaniDawaWeb.DistributorProductLive.Index, :index},
             {ThamaniDawaWeb.DistributorProductLive.Index, :new},
             {ThamaniDawaWeb.DistributorProductLive.Show, :show},
             {ThamaniDawaWeb.DistributorProductLive.Show, :edit},
             {ThamaniDawaWeb.DistributorBatchLive, :show},
             {ThamaniDawaWeb.DistributorCaseLive, :show},
             {ThamaniDawaWeb.DistributorInventoryLive, :index},
             {ThamaniDawaWeb.DistributorReceiveLive.Index, :index},
             {ThamaniDawaWeb.SimulatorLive, :distributor},
             {ThamaniDawaWeb.DistributorReceiveLive.New, :new},
             {ThamaniDawaWeb.DistributorReceiveLive.Incoming, :show},
             {ThamaniDawaWeb.DistributorGoodsReceiptLive, :distributor_show},
             {ThamaniDawaWeb.DistributorReturnsLive.Index, :index},
             {ThamaniDawaWeb.DistributorReturnsLive.New, :new},
             {ThamaniDawaWeb.DistributorCustomerReturnLive.Index, :new},
             {ThamaniDawaWeb.DistributorCustomerReturnLive.Index, :show},
             {ThamaniDawaWeb.DistributorPartnerImportLive, :index},
             {ThamaniDawaWeb.DistributorMobileUserLive.Index, :index},
             {ThamaniDawaWeb.DistributorMobileUserLive.Index, :new},
             {ThamaniDawaWeb.DistributorMobileUserLive.Index, :edit},
             {ThamaniDawaWeb.DistributorDataUploadLive, :index},
             {ThamaniDawaWeb.DistributorUploadSsccLive.Form, :new},
             {ThamaniDawaWeb.DistributorUploadSsccLive.Pallet, :show},
             {ThamaniDawaWeb.DistributorUploadSsccLive.Form, :new_on_pallet},
             {ThamaniDawaWeb.DistributorUploadSsccLive.Shipper, :show}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_distributor_access},
        {ThamaniDawaWeb.UserAuth, {:require_portal_page, :distributor}}
      ]

  def operations_hooks(view, action)
      when {view, action} in [
             {ThamaniDawaWeb.ManufacturerDashboardLive, :index},
             {ThamaniDawaWeb.ManufacturerProductLive.Index, :index},
             {ThamaniDawaWeb.ManufacturerProductLive.Serials, :index},
             {ThamaniDawaWeb.ManufacturerProductLive.Index, :new_serial},
             {ThamaniDawaWeb.ManufacturerProductLive.Ssccs, :index},
             {ThamaniDawaWeb.ManufacturerProductLive.Show, :show},
             {ThamaniDawaWeb.ManufacturerInventoryLive, :index},
             {ThamaniDawaWeb.ManufacturerBatchLive.Index, :index},
             {ThamaniDawaWeb.ManufacturerBatchLive.Show, :show},
             {ThamaniDawaWeb.ManufacturerBatchLive.Pack, :show},
             {ThamaniDawaWeb.ManufacturerShipmentLive.List, :index},
             {ThamaniDawaWeb.CustomerLive.Index, :manufacturer},
             {ThamaniDawaWeb.CustomerLive.Index, :manufacturer_new},
             {ThamaniDawaWeb.CustomerLive.Index, :manufacturer_edit},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Form, :new},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Form, :create},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Show, :packed},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Review, :show},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Show, :packing_list},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Show, :delivery_note},
             {ThamaniDawaWeb.ManufacturerShipmentLive.Show, :show},
             {ThamaniDawaWeb.ManufacturerAggregationLive.Dashboard, :index},
             {ThamaniDawaWeb.ManufacturerAggregationLive.Prepare, :gs1},
             {ThamaniDawaWeb.ManufacturerAggregationLive.Prepare, :new},
             {ThamaniDawaWeb.ManufacturerAggregationLive.PalletNew, :new},
             {ThamaniDawaWeb.ManufacturerAggregationLive.PalletNew, :edit},
             {ThamaniDawaWeb.ManufacturerAggregationLive.PalletShow, :show},
             {ThamaniDawaWeb.ManufacturerAggregationLive.SsccShow, :show},
             {ThamaniDawaWeb.ManufacturerAggregationLive.Review, :show},
             {ThamaniDawaWeb.ManufacturerSsccLive.Serials, :show},
             {ThamaniDawaWeb.ManufacturerSsccLive.Serials, :label},
             {ThamaniDawaWeb.ManufacturerEpcisLive, :index},
             {ThamaniDawaWeb.SimulatorLive, :manufacturer},
             {ThamaniDawaWeb.ManufacturerMobileUserLive.Index, :index},
             {ThamaniDawaWeb.ManufacturerMobileUserLive.Index, :new},
             {ThamaniDawaWeb.ManufacturerMobileUserLive.Index, :edit}
           ],
      do: [
        {ThamaniDawaWeb.UserAuth, :require_manufacturer_access},
        {ThamaniDawaWeb.UserAuth, {:require_portal_page, :manufacturer}}
      ]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ThamaniDawaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :partner_api do
    plug ThamaniDawaWeb.Plugs.PartnerApiAuth
  end

  # The public docs host. No sign-in.
  # ThamaniDawaWeb.Plugs.HostGateway only lets docs-host requests reach routes
  # behind these three pipelines.
  pipeline :docs_html do
    plug :accepts, ["html"]
    # LiveView needs the session for its CSRF token. No sign-in: fetch_session
    # just reads or sets the host-only session cookie.
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ThamaniDawaWeb.Layouts, :docs_root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :docs_asset do
    plug :put_secure_browser_headers
  end

  # The docs MCP endpoint reads its own body and sets its own headers, so the
  # pipeline carries no plugs. It exists so the gateway can recognise the route.
  pipeline :docs_mcp do
  end

  # Docs host (`TD_DOCS_HOST`, which must start with "docs."). Declared before
  # the app routes so "/" resolves to the docs home on that host.
  scope "/", ThamaniDawaWeb.Docs, host: "docs." do
    pipe_through :docs_html

    live_session :docs, layout: false, on_mount: [ThamaniDawaWeb.Docs.Nav] do
      live "/", HomeLive, :index
      live "/quickstart/manufacturer", QuickstartLive, :manufacturer
      live "/quickstart/distributor", QuickstartLive, :distributor
      live "/overview", PageLive, :overview
      live "/authentication", PageLive, :authentication
      live "/idempotency", PageLive, :idempotency
      live "/jobs", PageLive, :jobs
      live "/status-fields", PageLive, :status_fields
      live "/errors", PageLive, :errors
      live "/rate-limits", PageLive, :rate_limits
      live "/versioning", PageLive, :versioning
      live "/guides/orders-and-shipments", PageLive, :orders_and_shipments
      live "/guides/manufacturer-workflow", PageLive, :manufacturer_workflow
      live "/guides/bulk-import", PageLive, :bulk_import
      live "/reference", ReferenceLive, :index
      live "/reference/:operation_id", ReferenceLive, :show
      live "/webhooks", ToolsLive, :webhooks
      live "/mcp-server", ToolsLive, :mcp
      live "/sandbox", ToolsLive, :sandbox
      live "/changelog", ToolsLive, :changelog
    end
  end

  scope "/", ThamaniDawaWeb, host: "docs." do
    pipe_through :docs_asset

    get "/openapi.yaml", PageController, :partner_api_openapi
    get "/llms.txt", DocsFilesController, :llms_txt
    get "/sitemap.xml", DocsFilesController, :sitemap
    get "/changelog.rss", DocsFilesController, :changelog_rss
  end

  # Stateless MCP over HTTP for the public docs. `forward` so that OPTIONS and the
  # 405 for other verbs are answered by the plug.
  scope "/", ThamaniDawaWeb, host: "docs." do
    pipe_through :docs_mcp

    forward "/mcp", MCP.Plug
  end

  # Anything else on the docs host is the docs 404 page. Last of the docs
  # scopes, and limited to the docs host, so no app route is shadowed.
  scope "/", ThamaniDawaWeb, host: "docs." do
    pipe_through :docs_html

    get "/*path", DocsFilesController, :not_found
  end

  scope "/docs", ThamaniDawaWeb.Docs do
    pipe_through :docs_html

    live_session :app_docs,
      layout: false,
      on_mount: [ThamaniDawaWeb.Docs.Nav],
      session: %{"docs_prefix" => "/docs"} do
      live "/", HomeLive, :index
      live "/quickstart/manufacturer", QuickstartLive, :manufacturer
      live "/quickstart/distributor", QuickstartLive, :distributor
      live "/overview", PageLive, :overview
      live "/authentication", PageLive, :authentication
      live "/idempotency", PageLive, :idempotency
      live "/jobs", PageLive, :jobs
      live "/status-fields", PageLive, :status_fields
      live "/errors", PageLive, :errors
      live "/rate-limits", PageLive, :rate_limits
      live "/versioning", PageLive, :versioning
      live "/guides/orders-and-shipments", PageLive, :orders_and_shipments
      live "/guides/manufacturer-workflow", PageLive, :manufacturer_workflow
      live "/guides/bulk-import", PageLive, :bulk_import
      live "/reference", ReferenceLive, :index
      live "/reference/:operation_id", ReferenceLive, :show
      live "/webhooks", ToolsLive, :webhooks
      live "/mcp-server", ToolsLive, :mcp
      live "/sandbox", ToolsLive, :sandbox
      live "/changelog", ToolsLive, :changelog
    end
  end

  scope "/docs", ThamaniDawaWeb do
    pipe_through :docs_asset

    get "/openapi.yaml", PageController, :partner_api_openapi
    get "/llms.txt", DocsFilesController, :llms_txt
    get "/sitemap.xml", DocsFilesController, :sitemap
    get "/changelog.rss", DocsFilesController, :changelog_rss
  end

  pipeline :api_mcp do
  end

  # OAuth endpoints called by MCP clients, not browsers: no session, no CSRF.
  pipeline :oauth do
  end

  # RFC 9728 protected-resource metadata, on the API hosts (gateway-checked).
  scope "/.well-known", ThamaniDawaWeb do
    pipe_through :api_mcp

    get "/oauth-protected-resource", OAuthMetadataController, :protected_resource
    get "/oauth-protected-resource/mcp", OAuthMetadataController, :protected_resource
  end

  # The authorization-server metadata (RFC 8414) is served on the app host.
  # Clients that skip the protected-resource metadata and probe the API host
  # itself for the authorization server are sent there with a 302.
  scope "/.well-known", ThamaniDawaWeb do
    pipe_through :api_mcp

    get "/oauth-authorization-server", OAuthMetadataController, :authorization_server
    get "/oauth-authorization-server/mcp", OAuthMetadataController, :authorization_server
    get "/openid-configuration", OAuthMetadataController, :authorization_server
  end

  # The authorization server lives on the app host, next to the login.
  scope "/", ThamaniDawaWeb do
    pipe_through :oauth

    post "/oauth/register", OAuthController, :register
    post "/oauth/token", OAuthController, :token
  end

  # Public docs MCP on the app host; authenticated API MCP on API/sandbox hosts.
  # Dispatch by the gateway's surface so configurable hostnames need no fixed scope.
  scope "/", ThamaniDawaWeb do
    pipe_through :api_mcp

    forward "/mcp", MCP.HostPlug
  end

  scope "/partner/v1", ThamaniDawaWeb.Partner.V1 do
    pipe_through :partner_api

    get "/orders", OrderController, :index
    post "/orders", OrderController, :create
    get "/orders/:id", OrderController, :show
    post "/orders/:order_id/shipments", ShipmentController, :create
    get "/shipments", ShipmentController, :index
    get "/shipments/:id", ShipmentController, :show
    post "/shipments/:id/dispatch", ShipmentController, :dispatch
    get "/outbound-shipments", OutboundShipmentController, :index
    get "/outbound-shipments/:id", OutboundShipmentController, :show
    get "/jobs/:id", JobController, :show
    get "/jobs/:id/results", JobController, :results
    post "/imports", ImportController, :create
    post "/serial-batches", SerialBatchController, :create
    get "/serial-batches/:id", SerialBatchController, :show
    get "/serial-batches/:id/serials", SerialBatchController, :serials
    post "/logistic-units", LogisticUnitController, :create
    get "/logistic-units/:id", LogisticUnitController, :show

    get "/me", DirectoryController, :me
    get "/locations", DirectoryController, :locations
    get "/products", DirectoryController, :products
    get "/products/:gtin", DirectoryController, :product
    get "/gs1/gtin/:gtin", DirectoryController, :gtin
    get "/gs1/gln/:gln", DirectoryController, :gln
    post "/gs1/parse", DirectoryController, :parse
    get "/events", EventController, :index
    get "/events/:id", EventController, :show
    get "/gs1/balance", DirectoryController, :balance
    get "/gs1/glns", Gs1Controller, :search_glns
    get "/gs1/member-glns", Gs1Controller, :member_glns
    get "/gs1/gcp/:gcp", Gs1Controller, :gcp
    get "/contract-manufacturers", Gs1Controller, :contract_manufacturers
    post "/contract-manufacturers", Gs1Controller, :create_contract_manufacturer
    get "/contract-manufacturers/:id", Gs1Controller, :contract_manufacturer
    post "/contract-manufacturers/:id/sites", Gs1Controller, :create_contract_site
    get "/ssccs/:sscc", DirectoryController, :sscc

    post "/shipments/:id/cancel", ShipmentController, :cancel
    get "/receipts/incoming", WarehouseController, :incoming
    post "/receipts", WarehouseController, :receive
    get "/receipts/:id", WarehouseController, :show_receipt
    get "/stock", WarehouseController, :stock
    post "/stock/resolve", WarehouseController, :resolve
    post "/disposals", WarehouseController, :create_disposal
    get "/disposals/:id", WarehouseController, :show_disposal

    get "/webhooks", WebhookController, :index
    post "/webhooks", WebhookController, :create
    get "/webhooks/:id", WebhookController, :show
    patch "/webhooks/:id", WebhookController, :update
    delete "/webhooks/:id", WebhookController, :delete
    post "/webhooks/:id/rotate-secret", WebhookController, :rotate_secret
    post "/webhooks/:id/test", WebhookController, :test
    get "/webhook-deliveries", WebhookController, :deliveries
    post "/webhook-deliveries/:id/redeliver", WebhookController, :redeliver
    match :*, "/*path", FallbackController, :unmatched
  end

  scope "/", ThamaniDawaWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/download-app", PageController, :download_app
    get "/get", PageController, :download_app_redirect

    get "/privacy", PageController, :privacy
    get "/terms", PageController, :terms
    get "/contact", PageController, :contact
    post "/contact", PageController, :send_contact
    get "/developers", PageController, :partner_api_docs
    get "/developers/openapi.yaml", PageController, :partner_api_openapi

    get "/oauth/authorize", OAuthController, :authorize
    post "/oauth/authorize", OAuthController, :decide

    get "/login", SessionController, :new
    post "/login", SessionController, :create
    get "/auth/gs1", Gs1SsoController, :new
    get "/auth/gs1/callback", Gs1SsoController, :callback
    post "/auth/gs1/complete", Gs1SsoController, :complete
    delete "/auth/gs1/pending", Gs1SsoController, :cancel
    delete "/logout", SessionController, :delete
    get "/reset-password", PasswordResetController, :new
    post "/reset-password", PasswordResetController, :create
    get "/reset-password/:token", PasswordResetController, :edit
    post "/reset-password/:token", PasswordResetController, :update

    get "/confirm/:token", ConfirmationController, :confirm
    get "/n/:token/:file_id", NotificationFileController, :show

    patch "/switch-site", SiteSwitchController, :update
  end

  scope "/api", ThamaniDawaWeb do
    pipe_through :api

    get "/gs1/track-and-trace-status", Gs1IntegrationController, :track_and_trace_status

    post "/mpesa/callback/:token", DarajaCallbackController, :create
  end

  scope "/api/v1", ThamaniDawaWeb.Api.V1, as: :api_v1 do
    pipe_through :api

    post "/login", SessionController, :login
    post "/token/refresh", SessionController, :refresh
    post "/signup", SessionController, :signup
    post "/invites/:token", SessionController, :accept_invite
  end

  scope "/api/v1", ThamaniDawaWeb.Api.V1, as: :api_v1 do
    pipe_through [:api, ThamaniDawaWeb.Plugs.ApiAuth]

    post "/logout", SessionController, :logout
    get "/me", SessionController, :me
    get "/session/sites", SessionController, :sites
    patch "/session/site", SessionController, :switch_site

    get "/manufacturer/aggregation/batches", ManufacturerAggregationController, :batches

    post "/manufacturer/aggregation/batches/:batch_id/prepare",
         ManufacturerAggregationController,
         :prepare_batch

    get "/manufacturer/aggregation/sessions/:id", ManufacturerAggregationController, :show_session

    post "/manufacturer/aggregation/shipper-sessions",
         ManufacturerAggregationController,
         :start_shipper

    post "/manufacturer/aggregation/shipper-sessions/:id/scans",
         ManufacturerAggregationController,
         :scan_product

    post "/manufacturer/aggregation/shipper-sessions/:id/assign-sscc",
         ManufacturerAggregationController,
         :assign_shipper_sscc

    post "/manufacturer/aggregation/shipper-sessions/:id/request-sscc",
         ManufacturerAggregationController,
         :request_shipper_sscc

    post "/manufacturer/aggregation/shipper-sessions/:id/verify-parent",
         ManufacturerAggregationController,
         :verify_shipper

    delete "/manufacturer/aggregation/shipper-sessions/:id/scans/:serial",
           ManufacturerAggregationController,
           :remove_product_scan

    post "/manufacturer/aggregation/shipper-sessions/:id/cancel",
         ManufacturerAggregationController,
         :cancel_shipper_session

    post "/manufacturer/aggregation/pallet-sessions",
         ManufacturerAggregationController,
         :start_pallet

    post "/manufacturer/aggregation/pallet-sessions/:id/scans",
         ManufacturerAggregationController,
         :scan_shipper

    post "/manufacturer/aggregation/pallet-sessions/:id/finish-loading",
         ManufacturerAggregationController,
         :finish_pallet

    post "/manufacturer/aggregation/pallet-sessions/:id/allocate-sscc",
         ManufacturerAggregationController,
         :allocate_pallet_sscc

    post "/manufacturer/aggregation/pallet-sessions/:id/verify-parent",
         ManufacturerAggregationController,
         :verify_pallet

    get "/pharmacy/dashboard", PharmacyController, :dashboard
    post "/pharmacy/scans", PharmacyController, :scan
    get "/pharmacy/stock", PharmacyController, :stock
    get "/pharmacy/stock/products/:id", PharmacyController, :stock_product
    get "/pharmacy/stock/batches/:id", PharmacyController, :stock_batch
    get "/pharmacy/catalog", PharmacyController, :catalog
    post "/pharmacy/sales", PharmacyController, :create_sale
    get "/pharmacy/receipts", PharmacyController, :receipts
    post "/pharmacy/receipts/:id/receive", PharmacyController, :confirm_receipt
    get "/pharmacy/transactions", PharmacyController, :transactions

    get "/pharmacy/prescriptions", PrescriptionController, :index
    post "/pharmacy/prescriptions", PrescriptionController, :create
    get "/pharmacy/prescriptions/:id", PrescriptionController, :show
    post "/pharmacy/prescriptions/:id/items/:item_id/dispense", PrescriptionController, :dispense
    post "/pharmacy/prescriptions/:id/items/:item_id/verify", PrescriptionController, :verify
    post "/pharmacy/prescriptions/:id/payments", PrescriptionController, :pay

    get "/pharmacy/patients", PatientController, :index
    post "/pharmacy/patients", PatientController, :create
    get "/pharmacy/patients/:id", PatientController, :show

    get "/pharmacy/requisitions", RequisitionController, :index
    post "/pharmacy/requisitions", RequisitionController, :create
    get "/pharmacy/requisitions/:id", RequisitionController, :show

    get "/lab/dashboard", LabController, :dashboard
    post "/lab/scans", LabController, :scan
    get "/lab/orders", LabController, :orders
    post "/lab/orders", LabController, :create_order
    get "/lab/orders/:id", LabController, :show_order
    post "/lab/orders/:id/specimens", LabController, :collect
    put "/lab/results/:id", LabController, :save_result
    post "/lab/orders/:id/consumables", LabController, :consume
    post "/lab/orders/:id/payments", LabController, :pay
    get "/lab/stock", LabController, :stock
    get "/lab/receipts", LabController, :receipts
    post "/lab/receipts", LabController, :create_receipt
    post "/lab/receipts/:id/receive", LabController, :receive_batch
    get "/lab/tests", LabController, :tests
    post "/lab/tests", LabController, :create_test
    patch "/lab/tests/:id", LabController, :update_test

    get "/org/dashboard", OrgController, :dashboard
    get "/org/earnings", OrgController, :earnings
    get "/org/team", TeamController, :index
    post "/org/team", TeamController, :create
    patch "/org/team/:id", TeamController, :update

    get "/org/requisitions", RequisitionController, :queue
    get "/org/requisitions/:id", RequisitionController, :queue_show
    post "/org/requisitions/:id/review", RequisitionController, :review
    post "/org/requisitions/:id/reject", RequisitionController, :reject
    post "/org/requisitions/:id/fulfill", RequisitionController, :fulfill

    get "/products", CatalogController, :products
    post "/products", CatalogController, :create_product
    get "/products/:id", CatalogController, :show_product
    patch "/products/:id", CatalogController, :update_product
    post "/products/:product_id/batches", CatalogController, :create_batch
    get "/batches/:id", CatalogController, :show_batch
    post "/batches/:id/dispatch", CatalogController, :dispatch

    get "/suppliers", CatalogController, :suppliers
    post "/suppliers", CatalogController, :create_supplier
    patch "/suppliers/:id", CatalogController, :update_supplier

    get "/sites", CatalogController, :sites
    post "/sites", CatalogController, :create_site
    get "/sites/:id", CatalogController, :show_site
    patch "/sites/:id", CatalogController, :update_site
  end

  scope "/api/v1/manufacturer", ThamaniDawaWeb.Api.V1, as: :api_v1_manufacturer do
    pipe_through :api

    post "/login", ManufacturerSessionController, :login
    post "/token/refresh", ManufacturerSessionController, :refresh
  end

  scope "/api/v1/distributor", ThamaniDawaWeb.Api.V1, as: :api_v1_distributor do
    pipe_through :api

    post "/login", DistributorSessionController, :login
    post "/token/refresh", DistributorSessionController, :refresh
  end

  scope "/api/v1/distributor", ThamaniDawaWeb.Api.V1, as: :api_v1_distributor do
    pipe_through [:api, ThamaniDawaWeb.Plugs.DistributorApiAuth]

    post "/logout", DistributorSessionController, :logout
    get "/me", DistributorSessionController, :me

    get "/returns", DistributorReturnController, :index
    post "/returns", DistributorReturnController, :create
    get "/returns/customer", DistributorReturnController, :customer_index
    post "/returns/customer", DistributorReturnController, :customer_create
    get "/returns/customer/:id", DistributorReturnController, :customer_show
    post "/returns/customer/:id/items", DistributorReturnController, :customer_add_item

    delete "/returns/customer/:id/items/:item_id",
           DistributorReturnController,
           :customer_remove_item

    post "/returns/customer/:id/receive", DistributorReturnController, :customer_receive

    put "/returns/customer/:id/items/:item_id/condition",
        DistributorReturnController,
        :customer_condition

    post "/returns/customer/:id/inspect", DistributorReturnController, :customer_inspect
    post "/returns/customer/:id/complete", DistributorReturnController, :customer_complete

    get "/glns", DistributorGlnController, :index
    get "/receiving/incoming", DistributorReceivingController, :incoming
    get "/receiving/receipts", DistributorReceivingController, :receipts
    get "/receiving/receipts/by-sscc", DistributorReceivingController, :receipt_by_sscc
    get "/receiving/receipts/:id", DistributorReceivingController, :receipt
    post "/receiving/units/resolve", DistributorReceivingController, :resolve_unit
    post "/receiving/units", DistributorReceivingController, :receive_units
    post "/receiving/sscc/resolve", DistributorReceivingController, :resolve_sscc

    post "/receiving/consignments/:id/receive",
         DistributorReceivingController,
         :receive_consignment

    post "/receiving/sealed", DistributorReceivingController, :receive_sealed

    get "/shipments", DistributorShipmentController, :index
    get "/shipments/search", DistributorShipmentController, :search
    get "/shipments/:id", DistributorShipmentController, :show
    get "/shipments/:id/labels", DistributorShipmentController, :labels
    get "/shipments/:id/pick_list", DistributorShipmentController, :pick_list
    post "/shipments/:id/packing/prepare", DistributorShipmentController, :prepare_packing
    post "/shipments/:id/select", DistributorShipmentController, :select
    post "/shipments/:id/release", DistributorShipmentController, :release
    post "/shipments/:id/submit", DistributorShipmentController, :submit
    post "/shipments/:id/reopen", DistributorShipmentController, :reopen
    post "/shipments/:id/shippers", DistributorShipmentController, :create_shipper
    get "/shipments/:id/stock/units", DistributorShipmentController, :received_units
    post "/shipments/:id/stock/import", DistributorShipmentController, :import_stock_sscc
    post "/stock/resolve", DistributorShipmentController, :resolve_stock
    patch "/shippers/:shipper_id", DistributorShipmentController, :update_shipper
    delete "/shippers/:shipper_id", DistributorShipmentController, :delete_shipper
    post "/shippers/:shipper_id/scans", DistributorShipmentController, :scan_item
    get "/shippers/:shipper_id/packing-slip", DistributorShipmentController, :packing_slip
    delete "/items/:item_id", DistributorShipmentController, :delete_item
    post "/items/:item_id/move", DistributorShipmentController, :move_item
    post "/shipments/:id/pallets", DistributorShipmentController, :create_pallet
    post "/shipments/:id/ palletise", DistributorShipmentController, :palletise
    post "/pallets/:pallet_id/shippers", DistributorShipmentController, :add_to_pallet
    delete "/pallets/:pallet_id", DistributorShipmentController, :unwrap_pallet
    delete "/shippers/:shipper_id/pallet", DistributorShipmentController, :remove_from_pallet
  end

  scope "/api/v1/manufacturer", ThamaniDawaWeb.Api.V1, as: :api_v1_manufacturer do
    pipe_through [:api, ThamaniDawaWeb.Plugs.ManufacturerApiAuth]

    post "/logout", ManufacturerSessionController, :logout
    get "/glns", ManufacturerGlnController, :index
    get "/batches", ManufacturerBatchController, :index
    post "/resolve", ManufacturerBatchController, :resolve
    get "/batches/:id", ManufacturerBatchController, :show
    put "/batches/:id/parties", ManufacturerBatchController, :parties
    post "/batches/:id/box", ManufacturerBatchController, :create_box
    get "/boxes/:id", ManufacturerBoxController, :show
    post "/boxes/:id/scans", ManufacturerBoxController, :scan
    delete "/boxes/:id/scans/:serial", ManufacturerBoxController, :delete_scan
    post "/boxes/:id/save", ManufacturerBoxController, :save

    post "/pallets", ManufacturerPalletController, :open
    get "/pallets/current", ManufacturerPalletController, :current
    get "/pallets/destinations", ManufacturerPalletController, :destinations
    get "/pallets/ready", ManufacturerPalletController, :ready
    get "/pallets/:id", ManufacturerPalletController, :show
    post "/pallets/:id/scans", ManufacturerPalletController, :scan
    post "/pallets/:id/mint", ManufacturerPalletController, :mint
    post "/pallets/:id/verify", ManufacturerPalletController, :verify
    post "/pallets/:id/ship", ManufacturerPalletController, :ship
    delete "/pallets/:id", ManufacturerPalletController, :release
  end

  scope "/", ThamaniDawaWeb do
    pipe_through :browser

    live_session :unauthenticated,
      on_mount: [{ThamaniDawaWeb.UserAuth, :redirect_if_authenticated}] do
      live "/signup", SignupLive, :new
    end

    # Not gated by :redirect_if_authenticated — accepting an invite must work
    # even when the browser already holds another user's session; the old
    # session is only ended once the invite is actually accepted (see
    # AcceptInviteLive's hard redirect to /login on save).
    live_session :accept_invite,
      on_mount: [{ThamaniDawaWeb.UserAuth, :mount_current_scope}] do
      live "/invites/:token", AcceptInviteLive, :edit
    end

    live_session :confirm_email, on_mount: [{ThamaniDawaWeb.UserAuth, :require_admin}] do
      live "/confirm-email", ConfirmEmailLive, :index
    end

    live_session :account_pricing,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email}
      ] do
      live "/account/pricing", PricingLive, :index
    end

    live_session :headquarters_manual,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email}
      ] do
      live "/org/manual", UserManualLive, :headquarters
    end

    live_session :organization_integrations,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :integrations_manage}}
      ] do
      live "/org/settings", OrganizationSettingsLive, :index
    end

    live_session :organization_epcis,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_authenticated},
        {ThamaniDawaWeb.UserAuth, :require_confirmed_email},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :integrations_view}}
      ] do
      live "/org/epcis", DistributorEpcisLive, :index
    end

    live_session :operations, on_mount: [{ThamaniDawaWeb.Router, :operations_access}] do
      live "/onboarding", OnboardingLive, :index

      live "/org/dashboard", OrgDashboardLive, :index

      live "/org/earnings", EarningsLive, :index

      live "/org/sites", SiteLive.Index, :index

      live "/org/sites/new", SiteLive.Index, :new

      live "/org/sites/:id", SiteLive.Show, :show

      live "/org/sites/:id/edit", SiteLive.Index, :edit

      live "/org/products", ProductLive.Index, :index

      live "/org/products/new", ProductLive.Index, :new

      live "/org/products/import", ProductLive.Import, :new

      live "/org/products/:id", ProductLive.Show, :show

      live "/org/products/:id/batches/new", ProductLive.Show, :new_batch

      live "/org/products/:id/batches/:batch_id/dispatch", ProductLive.Show, :dispatch_batch

      live "/org/products/:id/edit", ProductLive.Index, :edit

      live "/org/batches/:id", BatchLive.Show, :show

      live "/org/suppliers", SupplierLive.Index, :index

      live "/org/suppliers/new", SupplierLive.Index, :new

      live "/org/suppliers/:id/edit", SupplierLive.Index, :edit

      live "/org/requisitions", RequisitionQueueLive.Index, :index

      live "/org/requisitions/:id/review", RequisitionQueueLive.Index, :review

      live "/org/requisitions/:id/reject", RequisitionQueueLive.Index, :reject

      live "/org/requisitions/:id/fulfill", RequisitionQueueLive.Index, :fulfill

      live "/org/requisitions/:id", RequisitionQueueLive.Show, :show

      live "/org/receiving", DistributorReceivingLive, :org_index

      live "/org/receiving/new", DistributorReceivingLive, :org_new

      live "/org/receiving/:id", DistributorGoodsReceiptLive, :org_show

      live "/org/team", TeamLive.Index, :index

      live "/org/team/new", TeamLive.Index, :new

      live "/org/team/:id/edit", TeamLive.Index, :edit

      live "/org/stock-takes", StockTakeQueueLive.Index, :index

      live "/org/stock-takes/:id/approve", StockTakeQueueLive.Index, :approve

      live "/org/stock-takes/:id/reject", StockTakeQueueLive.Index, :reject

      live "/org/stock-takes/:id", StockTakeQueueLive.Show, :show

      live "/org/disposals", InventoryDisposalQueueLive.Index, :index

      live "/org/disposals/:id/approve", InventoryDisposalQueueLive.Index, :approve

      live "/org/disposals/:id/reject", InventoryDisposalQueueLive.Index, :reject

      live "/org/disposals/:id", InventoryDisposalQueueLive.Show, :show

      live "/onboarding/api-keys", OnboardingKeysLive, :index

      live "/org/partner-api", PartnerApiLive, :index

      live "/org/partner-api/new", PartnerApiLive, :new

      live "/org/partner-api/docs", PartnerApiLive, :docs

      live "/org/partner-api/:id/webhooks", PartnerWebhooksLive, :endpoints

      live "/org/partner-api/:id/webhooks/new", PartnerWebhooksLive, :new

      live "/org/partner-api/:id/webhooks/deliveries", PartnerWebhooksLive, :deliveries

      live "/org/partner-api/:id/webhooks/events", PartnerWebhooksLive, :events

      live "/org/partner-api/:id/webhooks/:endpoint_id/edit", PartnerWebhooksLive, :edit

      live "/org/roles", RolesLive.Index, :index

      live "/org/roles/new", RolesLive.Index, :new

      live "/org/roles/:id/edit", RolesLive.Index, :edit

      live "/distributor", DistributorDashboardLive, :index

      live "/distributor/shipments", DistributorShipmentLive.Index, :index

      live "/distributor/customers", CustomerLive.Index, :distributor

      live "/distributor/customers/new", CustomerLive.Index, :distributor_new

      live "/distributor/customers/:id/edit", CustomerLive.Index, :distributor_edit

      live "/distributor/shipments/new", DistributorShipmentLive.Form, :new

      live "/distributor/shipments/import", DistributorShipmentLive.Import, :import

      live "/distributor/shipments/:id/edit", DistributorShipmentLive.Form, :edit

      live "/distributor/shipments/:id/pack", DistributorShipmentLive.Pack, :pack

      live "/distributor/shipments/:id/break-bulk", DistributorShipmentLive.BreakBulk, :break_bulk

      live "/distributor/shipments/:id/delivery-note",
           DistributorShipmentLive.Document,
           :delivery_note

      live "/distributor/shipments/:id/packing-list",
           DistributorShipmentLive.Document,
           :packing_list

      live "/distributor/shipments/:id", DistributorShipmentLive.Show, :show

      live "/distributor/products", DistributorProductLive.Index, :index

      live "/distributor/products/new", DistributorProductLive.Index, :new

      live "/distributor/products/:id", DistributorProductLive.Show, :show

      live "/distributor/products/:id/edit", DistributorProductLive.Show, :edit

      live "/distributor/batches/:id", DistributorBatchLive, :show

      live "/distributor/cases/:id", DistributorCaseLive, :show

      live "/distributor/inventory", DistributorInventoryLive, :index

      live "/distributor/receiving", DistributorReceiveLive.Index, :index

      live "/distributor/simulator", SimulatorLive, :distributor

      live "/distributor/receiving/new", DistributorReceiveLive.New, :new

      live "/distributor/receiving/incoming/:id", DistributorReceiveLive.Incoming, :show

      live "/distributor/receiving/:id", DistributorGoodsReceiptLive, :distributor_show

      live "/distributor/returns", DistributorReturnsLive.Index, :index

      live "/distributor/returns/new", DistributorReturnsLive.New, :new

      live "/distributor/returns/customer/new", DistributorCustomerReturnLive.Index, :new

      live "/distributor/returns/customer/:id", DistributorCustomerReturnLive.Index, :show

      live "/distributor/orders/import", DistributorPartnerImportLive, :index

      live "/distributor/mobile-users", DistributorMobileUserLive.Index, :index

      live "/distributor/mobile-users/new", DistributorMobileUserLive.Index, :new

      live "/distributor/mobile-users/:id/edit", DistributorMobileUserLive.Index, :edit

      live "/distributor/data-upload", DistributorDataUploadLive, :index

      live "/distributor/data-upload/ssccs/new", DistributorUploadSsccLive.Form, :new

      live "/distributor/data-upload/pallets/:id", DistributorUploadSsccLive.Pallet, :show

      live "/distributor/data-upload/pallets/:pallet_id/shippers/new",
           DistributorUploadSsccLive.Form,
           :new_on_pallet

      live "/distributor/data-upload/shippers/:id", DistributorUploadSsccLive.Shipper, :show

      live "/manufacturer", ManufacturerDashboardLive, :index

      live "/manufacturer/products", ManufacturerProductLive.Index, :index

      live "/manufacturer/products/:gtin/serials", ManufacturerProductLive.Serials, :index

      live "/manufacturer/products/:gtin/serials/new",
           ManufacturerProductLive.Index,
           :new_serial

      live "/manufacturer/products/:gtin/ssccs", ManufacturerProductLive.Ssccs, :index

      live "/manufacturer/products/:id", ManufacturerProductLive.Show, :show

      live "/manufacturer/inventory", ManufacturerInventoryLive, :index

      live "/manufacturer/batches", ManufacturerBatchLive.Index, :index

      live "/manufacturer/batches/:id", ManufacturerBatchLive.Show, :show

      live "/manufacturer/batches/:id/pack", ManufacturerBatchLive.Pack, :show

      live "/manufacturer/shipments", ManufacturerShipmentLive.List, :index

      live "/manufacturer/customers", CustomerLive.Index, :manufacturer

      live "/manufacturer/customers/new", CustomerLive.Index, :manufacturer_new

      live "/manufacturer/customers/:id/edit", CustomerLive.Index, :manufacturer_edit

      live "/manufacturer/shipments/new", ManufacturerShipmentLive.Form, :new

      live "/manufacturer/shipments/create", ManufacturerShipmentLive.Form, :create

      live "/manufacturer/shipments/packed/:id", ManufacturerShipmentLive.Show, :packed

      live "/manufacturer/shipments/legacy/:id", ManufacturerShipmentLive.Review, :show

      live "/manufacturer/shipments/:id/packing-list",
           ManufacturerShipmentLive.Show,
           :packing_list

      live "/manufacturer/shipments/:id/delivery-note",
           ManufacturerShipmentLive.Show,
           :delivery_note

      live "/manufacturer/shipments/:id", ManufacturerShipmentLive.Show, :show

      live "/manufacturer/aggregations", ManufacturerAggregationLive.Dashboard, :index

      live "/manufacturer/aggregations/prepare", ManufacturerAggregationLive.Prepare, :gs1

      live "/manufacturer/aggregations/batches/:id/prepare",
           ManufacturerAggregationLive.Prepare,
           :new

      live "/manufacturer/aggregations/pallets/new",
           ManufacturerAggregationLive.PalletNew,
           :new

      live "/manufacturer/aggregations/pallets/drafts/:id",
           ManufacturerAggregationLive.PalletNew,
           :edit

      live "/manufacturer/aggregations/pallets/:id",
           ManufacturerAggregationLive.PalletShow,
           :show

      live "/manufacturer/aggregations/ssccs/:id",
           ManufacturerAggregationLive.SsccShow,
           :show

      live "/manufacturer/aggregations/:id", ManufacturerAggregationLive.Review, :show

      live "/manufacturer/sscc/:id/serials", ManufacturerSsccLive.Serials, :show

      live "/manufacturer/sscc/:id/label", ManufacturerSsccLive.Serials, :label

      live "/manufacturer/epcis", ManufacturerEpcisLive, :index

      live "/manufacturer/simulator", SimulatorLive, :manufacturer

      live "/manufacturer/mobile-users", ManufacturerMobileUserLive.Index, :index

      live "/manufacturer/mobile-users/new", ManufacturerMobileUserLive.Index, :new

      live "/manufacturer/mobile-users/:id/edit", ManufacturerMobileUserLive.Index, :edit
    end

    live_session :platform, on_mount: [{ThamaniDawaWeb.UserAuth, :require_superadmin}] do
      live "/platform", PlatformDashboardLive, :index
      live "/platform/organizations", PlatformOrganizationsLive, :index
      live "/platform/organizations/:id", PlatformOrganizationsLive, :show
      live "/platform/audit", PlatformAuditLive, :index
      live "/platform/recalls", PlatformRecallLive, :index
    end

    live_session :platform_operator,
      on_mount: [{ThamaniDawaWeb.UserAuth, :require_platform_operator}] do
      live "/admin/users", PlatformUsersLive, :index
    end

    live_session :crm, on_mount: [{ThamaniDawaWeb.UserAuth, :require_crm_access}] do
      live "/admin/crm", CrmLive.Index, :index
      live "/admin/crm/new", CrmLive.Index, :new
      live "/admin/crm/tasks", CrmLive.Tasks, :index
      live "/admin/crm/tasks/new", CrmLive.Tasks, :new
      live "/admin/crm/:id", CrmLive.Show, :show
      live "/admin/crm/:id/edit", CrmLive.Show, :edit
    end

    live_session :pharmacy,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_pharmacy_access},
        {ThamaniDawaWeb.CarePortal, :pharmacy}
      ] do
      live "/pharmacy", PharmacyDashboardLive, :index
      live "/pharmacy/transactions", EarningsLive, :pharmacy
      live "/pharmacy/scan", PharmacyScanLive, :index
      live "/pharmacy/stock", PharmacyStockLive, :index
      live "/pharmacy/stock/products/:id", PharmacyStockProductLive, :show
      live "/pharmacy/stock/batches/:id", PharmacyStockBatchLive, :show

      live "/pharmacy/receive-stock", ReceiveStockLive, :index
      live "/pharmacy/receive-stock/:id/receive", ReceiveStockLive, :receive

      live "/pharmacy/requisitions", RequisitionLive.Index, :index
      live "/pharmacy/requisitions/new", RequisitionLive.Index, :new
      live "/pharmacy/requisitions/:id", RequisitionLive.Show, :show

      live "/pharmacy/stock-takes", StockTakeLive.Index, :index
      live "/pharmacy/stock-takes/new", StockTakeLive.Index, :new
      live "/pharmacy/stock-takes/:id", StockTakeLive.Show, :show

      live "/pharmacy/disposals", DisposalLive.Index, :index
      live "/pharmacy/disposals/new", DisposalLive.Index, :new
      live "/pharmacy/disposals/:id", DisposalLive.Show, :show

      live "/pharmacy/quick-sale", QuickSaleLive, :new

      live "/pharmacy/prescriptions", PrescriptionLive.Index, :index
      live "/pharmacy/prescriptions/new", PrescriptionLive.Index, :new
      live "/pharmacy/prescriptions/:id", PrescriptionLive.Show, :show
      live "/pharmacy/prescriptions/:id/receipt", PrescriptionLive.Show, :receipt
      live "/pharmacy/prescriptions/:id/payments/new", PrescriptionLive.Show, :new_payment

      live "/pharmacy/patients", PatientLive.Index, :index
      live "/pharmacy/patients/:id", PatientLive.Show, :show
    end

    live_session :lab,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_lab_access},
        {ThamaniDawaWeb.CarePortal, :lab}
      ] do
      live "/lab", LabDashboardLive, :index
      live "/lab/transactions", EarningsLive, :lab
      live "/lab/transactions/:id", EarningsLive, :lab_show
      live "/lab/transactions/:id/receipt", EarningsLive, :lab_receipt
      live "/lab/scan", LabScanLive, :index

      live "/lab/patients", PatientLive.Index, :index
      live "/lab/patients/:id", PatientLive.Show, :show

      live "/lab/orders", LabOrderLive.Index, :index
      live "/lab/orders/new", LabOrderLive.Index, :new
      live "/lab/orders/:id", LabOrderLive.Show, :show
      live "/lab/orders/:id/tests/new", LabOrderLive.Show, :add_test
      live "/lab/orders/:id/collect", LabOrderLive.Show, :collect_specimen

      live "/lab/orders/:id/specimens/:specimen_id/label",
           LabOrderLive.Show,
           :print_specimen_label

      live "/lab/orders/:id/results/:result_id/edit", LabOrderLive.Show, :edit_result
      live "/lab/orders/:id/consumables/new", LabOrderLive.Show, :record_consumable
      live "/lab/orders/:id/report", LabOrderLive.Show, :print_report
      live "/lab/orders/:id/payments/new", LabOrderLive.Show, :new_payment

      live "/lab/receive-stock", LabReceiveStockLive, :index
      live "/lab/receive-stock/:id/receive", LabReceiveStockLive, :receive

      live "/lab/requisitions", RequisitionLive.Index, :index
      live "/lab/requisitions/new", RequisitionLive.Index, :new
      live "/lab/requisitions/:id", RequisitionLive.Show, :show

      live "/lab/stock", LabStockLive, :index
      live "/lab/stock/products/:id", LabStockProductLive, :show
      live "/lab/stock/batches/:id", LabStockBatchLive, :show

      live "/lab/stock-takes", StockTakeLive.Index, :index
      live "/lab/stock-takes/new", StockTakeLive.Index, :new
      live "/lab/stock-takes/:id", StockTakeLive.Show, :show

      live "/lab/disposals", DisposalLive.Index, :index
      live "/lab/disposals/new", DisposalLive.Index, :new
      live "/lab/disposals/:id", DisposalLive.Show, :show

      live "/lab/tests", LabTestLive.Index, :index
      live "/lab/tests/new", LabTestLive.Index, :new
      live "/lab/tests/:id/edit", LabTestLive.Index, :edit
    end

    live_session :distributor,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_distributor_access},
        {ThamaniDawaWeb.UserAuth, {:require_portal_page, :distributor}}
      ] do
      live "/distributor/settings", OrganizationSettingsLive, :index

      live "/distributor/epcis", DistributorEpcisLive, :index

      live "/distributor/manual", UserManualLive, :distributor
    end

    live_session :manufacturer,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_manufacturer_access},
        {ThamaniDawaWeb.UserAuth, {:require_portal_page, :manufacturer}}
      ] do
      live "/manufacturer/settings", OrganizationSettingsLive, :index

      live "/manufacturer/manual", UserManualLive, :manufacturer
    end

    live_session :distributor_notifications,
      session: %{"notification_portal" => "distributor"},
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_distributor_access},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :org_settings}}
      ] do
      live "/distributor/email-rules", ManufacturerNotificationLive.Index, :index
      live "/distributor/email-rules/sent", ManufacturerNotificationLive.Index, :sent
      live "/distributor/email-rules/new", ManufacturerNotificationLive.New, :new
      live "/distributor/email-rules/:id", ManufacturerNotificationLive.Setup, :edit
    end

    live_session :manufacturer_notifications,
      on_mount: [
        {ThamaniDawaWeb.UserAuth, :require_manufacturer_access},
        {ThamaniDawaWeb.UserAuth, {:require_cap, :org_settings}}
      ] do
      live "/manufacturer/email-rules", ManufacturerNotificationLive.Index, :index
      live "/manufacturer/email-rules/sent", ManufacturerNotificationLive.Index, :sent
      live "/manufacturer/email-rules/new", ManufacturerNotificationLive.New, :new
      live "/manufacturer/email-rules/:id", ManufacturerNotificationLive.Setup, :edit
    end
  end

  # "Log in as" for platform operators (see `PlatformUsersLive`).
  scope "/admin", ThamaniDawaWeb do
    pipe_through [:browser, :require_platform_operator]

    post "/users/:id/impersonate", ImpersonationController, :create
  end

  # Ends a "log in as" visit. Open to the impersonated session itself.
  scope "/admin", ThamaniDawaWeb do
    pipe_through [:browser, :require_signed_in_user]

    delete "/impersonation", ImpersonationController, :delete
  end

  scope "/", ThamaniDawaWeb do
    pipe_through [:browser, :require_signed_in_user]

    get "/org/manual/pdf", UserManualPdfController, :headquarters
  end

  scope "/", ThamaniDawaWeb do
    pipe_through [:browser, :require_distributor_user]

    get "/distributor/manual/pdf", UserManualPdfController, :distributor

    get "/distributor/shipments/import/template",
        DistributorShipmentImportTemplateController,
        :show

    get "/distributor/shipments/:id/export", DistributorShipmentExportController, :show
  end

  scope "/", ThamaniDawaWeb do
    pipe_through [:browser, :require_manufacturer_user]

    get "/manufacturer/manual/pdf", UserManualPdfController, :manufacturer

    get "/manufacturer/sscc/:id/export", ManufacturerSsccExportController, :show

    get "/manufacturer/products/:gtin/batches/:batch_id/serials/export",
        ManufacturerSerialExportController,
        :show

    get "/manufacturer/products/:gtin/batches/:batch_id/serials/labels",
        ManufacturerSerialExportController,
        :labels

    get "/manufacturer/products/:gtin/batches/:batch_id/shippers/export",
        ManufacturerSerialExportController,
        :shippers
  end

  scope "/", ThamaniDawaWeb do
    pipe_through :browser

    get "/org/products/import/template", ProductImportTemplateController, :show
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:thamani_dawa, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/", ThamaniDawaWeb do
      pipe_through :browser

      live "/scan-test", ScanTestLive, :index
    end

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ThamaniDawaWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
