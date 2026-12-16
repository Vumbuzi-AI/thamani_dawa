defmodule ThamaniDawa.Emails.ConfigurationTest do
  use ExUnit.Case, async: false

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Accounts.UserNotifier
  alias ThamaniDawa.Accounts.UserToken
  alias ThamaniDawa.Emails.Template

  test "mobile emails honor the configured asset host and Google Play destination" do
    previous_asset = Application.get_env(:thamani_dawa, :email_asset_base_url)
    previous_play = Application.get_env(:thamani_dawa, :play_store_url)

    on_exit(fn ->
      restore(:email_asset_base_url, previous_asset)
      restore(:play_store_url, previous_play)
    end)

    Application.put_env(:thamani_dawa, :email_asset_base_url, "https://assets.example.com/")

    Application.put_env(
      :thamani_dawa,
      :play_store_url,
      "https://play.google.com/store/apps/details?id=updated"
    )

    assigns = %{
      recipient_name: "Jane",
      organization_name: "Acme",
      username: "jane",
      pin: "SAMPLE",
      download_url: "https://thamanidawa.com/download-app"
    }

    html = Template.render(:mobile_pin, assigns)
    text = Template.render_text(:mobile_pin, assigns)

    assert html =~ "https://assets.example.com/images/app-promo/app-store.png"
    assert html =~ "https://assets.example.com/images/logo.png"
    assert html =~ "details?id=updated"
    assert text =~ "details?id=updated"
    refute text =~ "id=com.gs1kenya.thamanimanufacturer"
  end

  test "password-reset copy follows the same expiry policy as token validation" do
    previous = Application.fetch_env!(:thamani_dawa, UserToken)
    on_exit(fn -> Application.put_env(:thamani_dawa, UserToken, previous) end)

    user = %User{name: "Jane", email: "jane@example.com"}

    for {days, copy} <- [{1, "one day"}, {2, "2 days"}] do
      config = Keyword.put(previous, :reset_password_validity_in_days, days)
      Application.put_env(:thamani_dawa, UserToken, config)

      assert {:ok, email} =
               UserNotifier.deliver_password_reset(user, "https://thamanidawa.com/reset/x")

      assert email.text_body =~ "This link expires in #{copy}."
      assert email.html_body =~ "This link expires in #{copy}."
    end
  end

  defp restore(key, nil), do: Application.delete_env(:thamani_dawa, key)
  defp restore(key, value), do: Application.put_env(:thamani_dawa, key, value)
end
