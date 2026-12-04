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

  defp public_url(path), do: ThamaniDawaWeb.Endpoint.url() <> path
end
