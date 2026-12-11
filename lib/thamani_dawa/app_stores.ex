defmodule ThamaniDawa.AppStores do
  @moduledoc """
  Store listings behind the public `/get` URL.

  A QR code and the PIN email only store that URL. `GET /get` reads the
  browser User-Agent and sends iPhones to the App Store. Android phones go
  to Google Play once `:play_store_url` is set. Everyone else sees a page
  with both store badges.
  """

  @app_store_url "https://apps.apple.com/us/app/thamani-dawa/id6839343279"

  @doc "Apple App Store listing for the Thamani Dawa mobile app."
  def app_store_url, do: @app_store_url

  @doc """
  Google Play listing. `nil` until the listing is published.

  Set `:play_store_url` in config to a `https://play.google.com/...` URL.
  Until then the Play badge and Android scans use the download page, and
  the badge still opens the App Store so printed QR codes do not change.
  """
  def play_store_url, do: Application.get_env(:thamani_dawa, :play_store_url)

  @doc "Href for the Play badge. Falls back to the App Store while Play is unpublished."
  def play_badge_url, do: play_store_url() || @app_store_url

  @doc "Absolute URL encoded in QR codes and the PIN email. It does not change when store links do."
  def download_url do
    base =
      Application.get_env(:thamani_dawa, :email_asset_base_url) || "https://thamanidawa.com"

    String.trim_trailing(base, "/") <> "/get"
  end

  @doc """
  Where a request with this User-Agent should go.

  Returns `{:redirect, url}` or `:page`.
  """
  def destination(user_agent) when is_binary(user_agent) do
    cond do
      ios?(user_agent) -> {:redirect, @app_store_url}
      android?(user_agent) && is_binary(play_store_url()) -> {:redirect, play_store_url()}
      true -> :page
    end
  end

  def destination(_user_agent), do: :page

  defp ios?(user_agent), do: Regex.match?(~r/iPad|iPhone|iPod/i, user_agent)

  defp android?(user_agent), do: Regex.match?(~r/android/i, user_agent)
end
