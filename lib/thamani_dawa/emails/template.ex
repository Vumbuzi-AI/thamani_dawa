defmodule ThamaniDawa.Emails.Template do
  @moduledoc """
  Canonical transactional email designs from the approved Doop brand library.

  `render/2` and `render_text/2` accept a template atom and plain values.
  Compiled HEEx escapes HTML automatically. Missing fields and unsafe links fail
  before delivery. Templates ship with the release without a dependency on Doop.

  All outgoing mail uses these templates through `Accounts.UserNotifier`,
  independent of the configured Swoosh adapter. `:proposed_password_changed` is
  available for preview but has no delivery event wired to it.
  """

  use Phoenix.Component
  require EEx

  alias ThamaniDawa.AppStores

  embed_templates "templates/*.html", suffix: "_html"

  @templates ~w(web_user_invite confirm_email reset_password mobile_pin
                mobile_pin_manufacturer mobile_pin_distributor recall_notice
                notification proposed_password_changed)a

  for template <- @templates do
    text_path = Path.join(__DIR__, "templates/#{template}.text.eex")
    @external_resource text_path

    required =
      ~r/@(\w+)/
      |> Regex.scan(File.read!(text_path), capture: :all_but_first)
      |> List.flatten()
      |> Enum.uniq()
      |> Enum.map(&String.to_atom/1)

    html_function = :"#{template}_html"
    text_function = :"#{template}_text"

    EEx.function_from_file(:defp, text_function, text_path, [:assigns])

    def render(unquote(template), assigns) do
      assigns
      |> prepare(unquote(required))
      |> unquote(html_function)()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
    end

    def render_text(unquote(template), assigns) do
      assigns
      |> prepare(unquote(required))
      |> unquote(text_function)()
      |> String.replace("\r\n", "\n")
    end
  end

  defp prepare(assigns, required) do
    asset_base =
      Application.get_env(:thamani_dawa, :email_asset_base_url) || "https://thamanidawa.com"

    asset_base = String.trim_trailing(asset_base, "/")

    assigns =
      Map.merge(assigns, %{
        logo_url: asset_base <> "/images/logo.png",
        app_store_badge_url: asset_base <> "/images/app-promo/app-store.png",
        play_store_badge_url: asset_base <> "/images/app-promo/google-play.png",
        app_store_url: AppStores.app_store_url(),
        play_store_url: AppStores.play_store_url()
      })

    Enum.each(required, fn key ->
      if is_nil(Map.fetch!(assigns, key)), do: raise(ArgumentError, "Missing email field: #{key}")
    end)

    for key <- [
          :action_url,
          :download_url,
          :logo_url,
          :app_store_badge_url,
          :play_store_badge_url,
          :app_store_url,
          :play_store_url
        ],
        Map.has_key?(assigns, key) do
      unless safe_url?(Map.fetch!(assigns, key)) do
        raise ArgumentError, "Invalid email URL for #{key}"
      end
    end

    assigns
  end

  # The token marker is retained for local account test helpers.
  defp safe_url?("[TOKEN]" <> token), do: String.ends_with?(token, "[TOKEN]")

  defp safe_url?(url) when is_binary(url) do
    uri = URI.parse(url)

    String.trim(url) == url and not String.match?(url, ~r/[\x00-\x20\x7F\\]/) and
      ((uri.scheme in ["https", "http"] and is_binary(uri.host) and uri.host != "" and
          is_nil(uri.userinfo)) or
         (String.starts_with?(url, "/") and not String.starts_with?(url, "//")))
  end

  defp safe_url?(_), do: false
end
