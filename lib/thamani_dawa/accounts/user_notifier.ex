defmodule ThamaniDawa.Accounts.UserNotifier do
  @moduledoc "Delivers branded account and operational emails through the configured Swoosh adapter."

  import Swoosh.Email

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Accounts.UserToken
  alias ThamaniDawa.AppStores
  alias ThamaniDawa.Emails.Template
  alias ThamaniDawa.Mailer

  defp deliver(recipient, subject, template, assigns) do
    config = Application.get_env(:thamani_dawa, __MODULE__)

    email =
      new()
      |> to(recipient)
      |> from({config[:sender_name], config[:sender_email]})
      |> subject(sanitize_header_value(subject))
      |> html_body(Template.render(template, assigns))
      |> text_body(Template.render_text(template, assigns))

    with {:ok, _metadata} <- Mailer.deliver(email), do: {:ok, email}
  end

  @doc "Delivers an invite email carrying the one-time invite link."
  def deliver_invite(%User{} = user, organization_name, invited_by_name, url) do
    organization_name = sanitize_header_value(organization_name)

    deliver(
      user.email,
      "You've been invited to #{organization_name} on Thamani Dawa",
      :web_user_invite,
      %{
        recipient_name: user.name || "",
        organization_name: organization_name,
        inviter_name: sanitize_header_value(invited_by_name),
        role_label: User.humanize_roles(user),
        invite_validity_days: UserToken.invite_validity_in_days(),
        action_url: url
      }
    )
  end

  @doc "Delivers a one-time email-confirmation link."
  def deliver_confirmation_instructions(%User{} = user, url) do
    deliver(user.email, "Confirm your Thamani Dawa account", :confirm_email, %{
      recipient_name: user.name || "",
      confirm_validity_days: UserToken.confirm_validity_in_days(),
      action_url: url
    })
  end

  @doc "Delivers a one-time password-reset link."
  def deliver_password_reset(%User{} = user, url) do
    deliver(user.email, "Reset your Thamani Dawa password", :reset_password, %{
      recipient_name: user.name || "",
      reset_validity_days: UserToken.reset_password_validity_in_days(),
      action_url: url
    })
  end

  @doc "Emails an issued mobile PIN and official app-store download links."
  def deliver_mobile_pin(mobile_user, organization_name, pin) do
    deliver(mobile_user.email, "Your Thamani Dawa mobile app PIN", :mobile_pin, %{
      recipient_name: mobile_user.name || "",
      organization_name: sanitize_header_value(organization_name),
      username: mobile_user.username,
      pin: pin,
      download_url: AppStores.download_url()
    })
  end

  @doc "Notifies an organization admin of a recalled batch and its incident reference."
  def deliver_recall_notice(%User{} = admin, gtin, batch_no, reference) do
    deliver(admin.email, "Recall notice: batch #{batch_no}", :recall_notice, %{
      recipient_name: admin.name || "",
      gtin: gtin,
      batch_number: batch_no,
      incident_reference: reference
    })
  end

  defp sanitize_header_value(nil), do: ""

  defp sanitize_header_value(value) do
    value
    |> to_string()
    |> String.replace(~r/[\x00-\x1F\x7F]+/u, " ")
    |> String.trim()
  end
end
