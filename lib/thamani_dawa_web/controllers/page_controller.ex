defmodule ThamaniDawaWeb.PageController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.AppStores
  alias ThamaniDawaWeb.{Hosts, PageComponents}

  alias ThamaniDawa.ContactNotifier

  @external_resource Path.expand("../../../priv/static/landing/home.html", __DIR__)
  @landing_html File.read!(@external_resource)

  def home(conn, _params) do
    case conn.assigns[:current_scope] do
      %{user: user} = scope when not is_nil(user) ->
        redirect(conn, to: PageComponents.dashboard_path(scope))

      _scope ->
        conn
        |> put_resp_content_type("text/html")
        |> send_resp(200, landing_html())
    end
  end

  defp landing_html do
    html = String.replace(@landing_html, "__LANDING_ORIGIN__", public_url(""))

    Enum.reduce(
      ~w(favicon.ico favicon-32x32.png favicon.svg apple-touch-icon.png site.webmanifest),
      html,
      fn filename, html ->
        path = "/landing/canonical/" <> filename

        String.replace(
          html,
          ~s(href="#{path}"),
          ~s(href="#{ThamaniDawaWeb.Endpoint.static_path(path)}")
        )
      end
    )
  end

  plug :put_layout, [html: {ThamaniDawaWeb.Layouts, :landing}] when action in [:download_app]

  def download_app(conn, _params) do
    case AppStores.destination(user_agent(conn)) do
      {:redirect, url} ->
        redirect(conn, external: url)

      :page ->
        render(conn, :download_app,
          page_title: "Get the app",
          meta_description: "Download the Thamani Dawa app from the App Store or Google Play.",
          canonical_url: public_url("/download-app"),
          meta_robots: "index, follow",
          app_store_url: AppStores.app_store_url(),
          play_store_url: AppStores.play_badge_url()
        )
    end
  end

  def download_app_redirect(conn, _params) do
    redirect(conn, to: ~p"/download-app")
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
      current_nav: "contact",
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
    redirect(conn, to: ~p"/docs")
  end

  def partner_api_openapi(conn, _params) do
    conn
    |> put_resp_content_type("application/yaml")
    |> put_resp_header(
      "content-disposition",
      ~s(inline; filename="thamani-dawa-partner-api.yaml")
    )
    |> send_resp(200, ThamaniDawaWeb.PartnerApiDocs.openapi_yaml(api_base_url(conn)))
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

  defp public_url(path), do: ThamaniDawaWeb.Endpoint.url() <> path

  defp user_agent(conn) do
    conn
    |> get_req_header("user-agent")
    |> List.first("")
  end
end
