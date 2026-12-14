defmodule ThamaniDawaWeb.PageController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawaWeb.PageComponents

  plug :put_layout, [html: {ThamaniDawaWeb.Layouts, :landing}] when action in [:home]
  plug :put_layout, [html: {ThamaniDawaWeb.Layouts, :contact}] when action in [:contact]

  def home(conn, _params) do
    case conn.assigns[:current_scope] do
      %{user: user} = scope when not is_nil(user) ->
        redirect(conn, to: PageComponents.dashboard_path(scope))

      _scope ->
        render(conn, :home,
          page_title: "Medicine Traceability & Pharmacy Operations",
          meta_description:
            "Thamani Dawa connects pharmaceutical manufacturers, distributors, pharmacies and laboratories with GS1 medicine traceability, serialization, inventory and dispensing workflows.",
          canonical_url: public_url("/"),
          meta_robots: "index, follow",
          social_image_url: public_url("/images/hero-pharmacy-scan.webp")
        )
    end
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

  def pricing(conn, _params) do
    render(conn, :pricing,
      page_title: "Pricing",
      meta_description:
        "Simple prepaid pricing for serialisation and Track & Trace on Thamani Dawa.",
      canonical_url: public_url("/pricing"),
      meta_robots: "noindex, nofollow"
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
    render(conn, :partner_api_docs,
      page_title: "Partner API Documentation",
      meta_description:
        "Public API documentation for connecting ERP, WMS and logistics systems to Thamani Dawa.",
      canonical_url: "https://thamanidawa.com/developers",
      meta_robots: "index, follow",
      base_url: ThamaniDawaWeb.PartnerApiDocs.base_url(),
      sections: ThamaniDawaWeb.PartnerApiDocs.sections([:distributor, :manufacturer]),
      use_cases: ThamaniDawaWeb.PartnerApiDocs.use_cases()
    )
  end

  def partner_api_openapi(conn, _params) do
    conn
    |> put_resp_content_type("application/yaml")
    |> put_resp_header(
      "content-disposition",
      ~s(inline; filename="thamani-dawa-partner-api.yaml")
    )
    |> send_resp(
      200,
      ThamaniDawaWeb.PartnerApiDocs.openapi_yaml(ThamaniDawaWeb.PartnerApiDocs.base_url())
    )
  end

  defp public_url(path), do: ThamaniDawaWeb.Endpoint.url() <> path
end
