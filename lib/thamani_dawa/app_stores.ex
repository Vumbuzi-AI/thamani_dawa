defmodule ThamaniDawa.AppStores do
  @moduledoc """
  Store listings behind the public `/download-app` URL.

  A QR code and the PIN email only store that URL. `GET /download-app` reads the
  browser User-Agent and sends iPhones to the App Store and Android phones
  to Google Play. Everyone else sees a page with both store badges.
  """

  @app_store_url "https://apps.apple.com/us/app/thamani-dawa/id6839343279"
  @play_store_url "https://play.google.com/store/apps/details?id=com.gs1kenya.thamanimanufacturer"

  @doc "Apple App Store listing for the Thamani Dawa mobile app."
  def app_store_url, do: @app_store_url

  @doc """
  Google Play listing.

  `PLAY_STORE_URL` overrides this when the listing moves.
  """
  def play_store_url do
    case Application.get_env(:thamani_dawa, :play_store_url) do
      url when is_binary(url) and url != "" -> url
      _ -> @play_store_url
    end
  end

  @doc "Href for the Play badge on the download page."
  def play_badge_url, do: play_store_url()

  @doc "SVG of the download URL, for the shell modal. The XML declaration is omitted so it can sit in HTML."
  def qr_svg do
    svg =
      download_url()
      |> EQRCode.encode()
      |> EQRCode.svg(color: "#102f27", background_color: "#fffefa", viewbox: true)

    svg
    |> String.replace(~r/<\?xml[^>]*\?>\s*/, "")
    |> Phoenix.HTML.raw()
  end

  @doc "Absolute URL encoded in QR codes and the PIN email. It does not change when store links do."
  def download_url do
    base =
      Application.get_env(:thamani_dawa, :email_asset_base_url) || "https://thamanidawa.com"

    String.trim_trailing(base, "/") <> "/download-app"
  end

  @doc """
  Where a request with this User-Agent should go.

  Returns `{:redirect, url}` or `:page`.
  """
  def destination(user_agent) when is_binary(user_agent) do
    cond do
      ios?(user_agent) -> {:redirect, @app_store_url}
      android?(user_agent) -> {:redirect, play_store_url()}
      true -> :page
    end
  end

  def destination(_user_agent), do: :page

  defp ios?(user_agent), do: Regex.match?(~r/iPad|iPhone|iPod/i, user_agent)

  defp android?(user_agent), do: Regex.match?(~r/android/i, user_agent)
end
