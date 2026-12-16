defmodule ThamaniDawaWeb.PageController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawaWeb.PageComponents

  alias ThamaniDawa.ContactNotifier

  def home(conn, _params) do
    case conn.assigns[:current_scope] do
      %{user: user} = scope when not is_nil(user) ->
        redirect(conn, to: PageComponents.dashboard_path(scope))

      _scope ->
        # The landing page is a standalone document (Tailwind CDN + its own <head>),
        # so it renders without the app's root and inner layouts.
        conn
        |> landing_layout()
        |> render(:home,
          page_title: "GS1 traceability for Kenyan medicine supply",
          meta_description: "GS1-based traceability for the medicine supply chain.",
          canonical_url: public_url("/"),
          meta_robots: "index, follow",
          social_image_url: public_url("/images/hero-pharmacy-scan.webp")
        )
    end
  end

  def privacy(conn, _params) do
    conn
    |> landing_layout()
    |> render(:privacy,
      page_title: "Privacy Policy",
      meta_description:
        "Learn how Thamani Dawa protects information processed through its healthcare and medicine traceability platform.",
      canonical_url: public_url("/privacy"),
      meta_robots: "index, follow",
      social_image_url: public_url("/images/hero-pharmacy-scan.webp")
    )
  end

  def terms(conn, _params) do
    conn
    |> landing_layout()
    |> render(:terms,
      page_title: "Terms of Service",
      meta_description:
        "Read the terms governing use of the Thamani Dawa pharmacy, laboratory and medicine traceability platform.",
      canonical_url: public_url("/terms"),
      meta_robots: "index, follow",
      social_image_url: public_url("/images/hero-pharmacy-scan.webp")
    )
  end

  def contact(conn, _params) do
    render_contact(conn, ContactNotifier.change_enquiry(), false)
  end

  def send_contact(conn, %{"contact" => params}) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    cond do
      # Honeypot: real visitors never see or fill this field.
      (params["website"] || "") != "" ->
        render_contact(conn, ContactNotifier.change_enquiry(), true)

      ThamaniDawa.LoginRateLimiter.allow?([{:contact, ip}]) != :ok ->
        conn
        |> put_status(:too_many_requests)
        |> put_flash(:error, "Too many messages. Please try again in a few minutes.")
        |> render_contact(ContactNotifier.change_enquiry(params), false)

      true ->
        case ContactNotifier.submit(params) do
          {:ok, _enquiry} ->
            render_contact(conn, ContactNotifier.change_enquiry(), true)

          {:error, %Ecto.Changeset{} = changeset} ->
            conn
            |> put_status(:unprocessable_entity)
            |> render_contact(changeset, false)

          {:error, _reason} ->
            conn
            |> put_status(:bad_gateway)
            |> put_flash(:error, "We couldn't send your message. Please try again shortly.")
            |> render_contact(ContactNotifier.change_enquiry(params), false)
        end
    end
  end

  def send_contact(conn, _params), do: send_contact(conn, %{"contact" => %{}})

  defp render_contact(conn, changeset, sent?) do
    conn
    |> landing_layout()
    |> render(:contact,
      page_title: "Contact",
      meta_description:
        "Talk to Thamani Dawa about GS1 serialisation, aggregation and traceability for Kenyan medicine manufacturers and distributors.",
      canonical_url: public_url("/contact"),
      meta_robots: "index, follow",
      social_image_url: public_url("/images/hero-pharmacy-scan.webp"),
      form: Phoenix.Component.to_form(changeset, as: :contact),
      sent?: sent?
    )
  end

  # Home, contact and the legal pages are standalone documents (Tailwind CDN + their own <head>).
  defp landing_layout(conn) do
    conn
    |> put_root_layout(html: {ThamaniDawaWeb.Layouts, :site})
    |> put_layout(false)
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
