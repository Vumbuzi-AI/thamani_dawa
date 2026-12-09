defmodule ThamaniDawaWeb.PageController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawaWeb.{Hosts, PageComponents}

  plug :put_layout, [html: {ThamaniDawaWeb.Layouts, :landing}] when action in [:home, :landing]
  plug :put_layout, [html: {ThamaniDawaWeb.Layouts, :contact}] when action in [:contact]

  # The app host's base URL goes straight to log in. The marketing landing lives
  # on its own site, so the signed-out visitor is sent to /login. The landing
  # page itself is kept in `landing/2`.
  def home(conn, _params) do
    case conn.assigns[:current_scope] do
      %{user: user} = scope when not is_nil(user) ->
        redirect(conn, to: PageComponents.dashboard_path(scope))

      _scope ->
        redirect(conn, to: ~p"/login")
    end
  end

  @doc "The marketing landing page. Not routed; kept for reuse."
  def landing(conn, _params) do
    render(conn, :home,
      page_title: "Medicine Traceability & Pharmacy Operations",
      meta_description:
        "Thamani Dawa connects pharmaceutical manufacturers, distributors, pharmacies and laboratories with GS1 medicine traceability, serialization, inventory and dispensing workflows.",
      canonical_url: public_url("/"),
      meta_robots: "index, follow",
      # Social card from /workspace/og-inspo/final/HANDOFF.md (frame zujpGYJuTL).
      social_image_url: Hosts.url(:app, "/images/og/og-landing.png"),
      social_image_png?: true,
      social_image_alt:
        "GS1 traceability for Kenyan medicine supply. Scan unit serials, pack shippers and pallets, and receive by SSCC.",
      og_title: "GS1 traceability for Kenyan medicine supply",
      og_description: "Scan unit serials, pack shippers and pallets, and receive by SSCC."
    )
  end

  def privacy(conn, _params) do
    render(conn, :privacy,
      page_title: "Privacy Policy",
      meta_description:
        "Learn how Thamani Dawa protects information processed through its healthcare and medicine traceability platform.",
      canonical_url: public_url("/privacy"),
      meta_robots: "index, follow"
    )
  end

  def terms(conn, _params) do
    render(conn, :terms,
      page_title: "Terms of Service",
      meta_description:
        "Read the terms governing use of the Thamani Dawa pharmacy, laboratory and medicine traceability platform.",
      canonical_url: public_url("/terms"),
      meta_robots: "index, follow"
    )
  end

  def contact(conn, _params) do
    render(conn, :contact,
      page_title: "Contact",
      meta_description:
        "Contact Thamani Dawa to discuss connected pharmacy operations, GS1 medicine traceability, serialization and pharmaceutical supply-chain workflows.",
      canonical_url: public_url("/contact"),
      meta_robots: "index, follow",
      form: Phoenix.Component.to_form(%{})
    )
  end

  def partner_api_docs(conn, _params) do
    if Hosts.redirect_developers?() and docs_surface(conn) != :docs do
      redirect_to_docs(conn, "/")
    else
      render(conn, :partner_api_docs,
        page_title: "Partner API Documentation",
        meta_description:
          "Public API documentation for connecting ERP, WMS and logistics systems to Thamani Dawa.",
        canonical_url: docs_url(conn, "/", "/developers"),
        meta_robots: "index, follow",
        base_url: api_base_url(conn),
        openapi_path: docs_path(conn, "/openapi.yaml", "/developers/openapi.yaml"),
        sections: ThamaniDawaWeb.PartnerApiDocs.sections([:distributor, :manufacturer]),
        use_cases: ThamaniDawaWeb.PartnerApiDocs.use_cases()
      )
    end
  end

  def partner_api_openapi(conn, _params) do
    if Hosts.redirect_developers?() and docs_surface(conn) != :docs do
      redirect_to_docs(conn, "/openapi.yaml")
    else
      conn
      |> put_resp_content_type("application/yaml")
      |> put_resp_header(
        "content-disposition",
        ~s(inline; filename="thamani-dawa-partner-api.yaml")
      )
      |> send_resp(200, ThamaniDawaWeb.PartnerApiDocs.openapi_yaml(api_base_url(conn)))
    end
  end

  # On the docs host the pages describe the API host; on the app host they keep
  # describing the app host's own /partner/v1, exactly as before.
  defp docs_surface(conn), do: conn.private[:td_surface]

  defp api_base_url(conn) do
    base_path = ThamaniDawaWeb.PartnerApiDocs.base_path()

    if docs_surface(conn) == :docs,
      do: Hosts.url(:api, base_path),
      else: public_url(base_path)
  end

  defp docs_path(conn, docs_host_path, app_host_path),
    do: if(docs_surface(conn) == :docs, do: docs_host_path, else: app_host_path)

  defp docs_url(conn, docs_host_path, app_host_path) do
    if docs_surface(conn) == :docs,
      do: Hosts.url(:docs, docs_host_path),
      else: public_url(app_host_path)
  end

  defp redirect_to_docs(conn, path) do
    conn
    |> put_status(:moved_permanently)
    |> redirect(external: Hosts.url(:docs, path))
  end

  defp public_url(path), do: ThamaniDawaWeb.Endpoint.url() <> path
end
