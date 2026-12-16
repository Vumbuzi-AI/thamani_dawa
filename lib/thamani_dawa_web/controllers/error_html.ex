defmodule ThamaniDawaWeb.ErrorHTML do
  @moduledoc """
  HTML pages for requests the router cannot finish.

  All HTTP errors use a branded page with safe, actionable copy.
  Exception details and stack traces are never included in the response.
  """
  use ThamaniDawaWeb, :html

  embed_templates "error_html/*"

  @error_copy %{
    "401" => {"Please sign in", "Sign in to your account, then try opening this page again."},
    "402" =>
      {"Payment is required",
       "Check your account billing or contact your administrator to continue."},
    "405" =>
      {"This action is not available",
       "Return to the page and use the available controls to continue."},
    "406" => {"This format is not available", "Try opening this page normally in your browser."},
    "407" =>
      {"Your network needs authentication",
       "Sign in to your network or contact your network administrator."},
    "408" => {"The request took too long", "Check your connection and try again."},
    "409" =>
      {"Something has changed",
       "Refresh the page to see the latest information before trying again."},
    "410" =>
      {"This page is no longer available", "The page has been removed. Return home to continue."},
    "411" =>
      {"The request is incomplete", "Return to the form and submit your information again."},
    "412" =>
      {"The information has changed", "Refresh the page before submitting your changes again."},
    "413" => {"This upload is too large", "Choose a smaller file and try again."},
    "414" => {"This address is too long", "Return home and use the navigation to find the page."},
    "415" => {"This file format is not supported", "Choose a supported file type and try again."},
    "416" => {"This content cannot be loaded", "Refresh the page or download the file again."},
    "417" => {"We could not accept this request", "Return to the page and try again."},
    "418" => {"We could not complete this request", "Return home to continue."},
    "421" => {"The request reached the wrong place", "Check the website address and try again."},
    "422" =>
      {"Please check your information", "Review the information you submitted and try again."},
    "423" =>
      {"This item is temporarily locked",
       "Another action may be in progress. Try again in a moment."},
    "424" =>
      {"A required step could not be completed", "Refresh the page and try again in a moment."},
    "425" =>
      {"Please try again in a moment", "The request arrived before it could be safely processed."},
    "426" =>
      {"Your connection needs an update",
       "Use an up-to-date browser and open this website over HTTPS."},
    "428" =>
      {"Please refresh before continuing",
       "Load the latest information before submitting your changes."},
    "429" =>
      {"Please slow down", "Too many requests were received. Wait a moment before trying again."},
    "431" =>
      {"The request contains too much information",
       "Try again in a new browser session. If it continues, clear this website’s cookies."},
    "451" =>
      {"This content is unavailable", "Access to this content is restricted for legal reasons."},
    "501" =>
      {"This feature is not available", "Return home and use the available features to continue."},
    "502" =>
      {"We could not reach a service",
       "A service we depend on is having trouble. Try again in a moment."},
    "503" =>
      {"We are temporarily unavailable",
       "The service is busy or undergoing maintenance. Please try again shortly."},
    "504" =>
      {"A service took too long to respond",
       "Please try again shortly. Check the latest status before repeating a submitted action."},
    "505" =>
      {"This connection is not supported", "Try opening this page in an up-to-date browser."},
    "506" =>
      {"We could not load this page", "There is a problem on our side. Please try again later."},
    "507" =>
      {"We cannot save this right now",
       "There is a capacity problem on our side. Please try again later."},
    "508" =>
      {"We could not finish loading", "There is a problem on our side. Please try again later."},
    "510" =>
      {"This request needs additional support", "Contact your administrator if this continues."},
    "511" => {"Please connect to your network", "Complete your network sign-in, then try again."}
  }

  def render(template, assigns) do
    code = template |> String.split(".") |> List.first()

    {title, detail} =
      Map.get(@error_copy, code, {
        "We could not complete this request",
        "Please return home and try again. If the problem continues, contact your administrator."
      })

    assigns =
      Map.merge(assigns, %{
        code: code,
        title: title,
        detail: detail
      })

    ~H"""
    <.error_page code={@code} title={@title} detail={@detail} />
    """
  end

  attr :code, :string, required: true
  attr :title, :string, required: true
  attr :detail, :string, required: true

  defp error_page(assigns) do
    ~H"""
    <main id="error-page" class="flex min-h-screen flex-col bg-td-surface text-td-ink">
      <header class="px-6 py-5 sm:px-8">
        <a href={~p"/"} class="inline-flex items-center gap-2" aria-label="Thamani Dawa home">
          <img src={~p"/images/logo-transparent.png"} alt="" width="36" height="36" class="size-9" />
          <span class="text-sm font-medium tracking-tight">Thamani Dawa</span>
        </a>
      </header>
      <div class="flex flex-1 flex-col items-center justify-center px-6 pb-24 text-center">
        <p class="text-sm font-medium tracking-tight text-td-ink-2 tabular-nums">{@code}</p>
        <h1 id="error-title" class="mt-3 max-w-md text-3xl font-medium tracking-tight sm:text-4xl">
          {@title}
        </h1>
        <p id="error-detail" class="mt-3 max-w-md text-sm leading-6 text-td-ink-2">{@detail}</p>
        <div class="mt-8">
          <.td_button id="error-home" variant="primary" href={~p"/"}>Back to home</.td_button>
        </div>
      </div>
    </main>
    """
  end
end
