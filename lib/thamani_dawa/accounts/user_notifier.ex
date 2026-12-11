defmodule ThamaniDawa.Accounts.UserNotifier do
  @moduledoc "Delivers account-related emails (invites, password resets) via Swoosh."

  import Swoosh.Email

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Accounts.UserToken
  alias ThamaniDawa.AppStores
  alias ThamaniDawa.Emails.Template
  alias ThamaniDawa.Mailer

  defp deliver(recipient, subject, assigns) do
    config = Application.get_env(:thamani_dawa, __MODULE__)

    email =
      new()
      |> to(recipient)
      |> from({config[:sender_name], config[:sender_email]})
      |> subject(subject)
      |> html_body(Template.render(assigns))
      |> text_body(Template.render_text(assigns))

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  @doc "Delivers an invite email carrying the one-time invite link."
  def deliver_invite(%User{} = user, organization_name, invited_by_name, url) do
    organization_name = sanitize_header_value(organization_name)
    invited_by_name = sanitize_header_value(invited_by_name)
    role = User.humanize_roles(user)

    deliver(user.email, "You've been invited to #{organization_name} on Thamani Dawa", %{
      title: "You're invited to #{organization_name}",
      intro: Template.rich(["Hi ", {:bold, user.name}, ","]),
      body: [
        Template.rich([
          invited_by_name,
          " has invited you to join ",
          {:bold, organization_name},
          " on Thamani Dawa as a ",
          {:bold, role},
          "."
        ]),
        "This link expires in #{UserToken.invite_validity_in_days()} days. If you didn't expect this invite, you can safely ignore this email."
      ],
      cta: %{label: "Set your password", url: url}
    })
  end

  @doc "Delivers a one-time email-confirmation link."
  def deliver_confirmation_instructions(%User{} = user, url) do
    deliver(user.email, "Confirm your Thamani Dawa account", %{
      title: "Confirm your email",
      intro: Template.rich(["Hi ", {:bold, user.name}, ","]),
      body: [
        "Confirm your email address to finish setting up your account.",
        "This link expires in #{UserToken.confirm_validity_in_days()} days. If you didn't create this account, you can safely ignore this email."
      ],
      cta: %{label: "Confirm email", url: url}
    })
  end

  @doc "Delivers a one-time password-reset link."
  def deliver_password_reset(%User{} = user, url) do
    deliver(user.email, "Reset your Thamani Dawa password", %{
      title: "Reset your password",
      intro: Template.rich(["Hi ", {:bold, user.name}, ","]),
      body: [
        "Use the link below to choose a new password. If you did not request this, you can safely ignore this email.",
        "This link expires in one day."
      ],
      cta: %{label: "Reset password", url: url}
    })
  end

  @doc """
  Emails a distributor mobile app user their sign-in PIN. The PIN is never
  shown in the portal and only its hash is stored, so this email is the only
  place it ever appears.
  """
  def deliver_mobile_pin(mobile_user, organization_name, pin) do
    organization_name = sanitize_header_value(organization_name)

    deliver(mobile_user.email, "Your Thamani Dawa mobile app PIN", %{
      title: "Your mobile app sign-in details",
      intro: Template.rich(["Hi ", {:bold, mobile_user.name}, ","]),
      body: [
        Template.rich([
          {:bold, organization_name},
          " has set you up on the Thamani Dawa mobile app for packing and scanning shipments."
        ]),
        Template.rich(["Username: ", {:bold, mobile_user.username}]),
        Template.rich(["PIN: ", {:bold, pin}]),
        "Keep this PIN private. Any earlier PIN for this account no longer works."
      ],
      footer_cta: %{
        note: "If you don't have the app, download it.",
        label: "Download the app",
        url: AppStores.download_url()
      },
      footer_note: "If you weren't expecting this, contact your organization administrator."
    })
  end

  @doc """
  Emails an org admin that a batch their organization holds has been
  recalled network-wide, naming the GTIN/batch and the incident reference.
  """
  def deliver_recall_notice(%User{} = admin, gtin, batch_no, reference) do
    deliver(admin.email, "Recall notice: batch #{batch_no}", %{
      title: "Batch recalled",
      intro: Template.rich(["Hi ", {:bold, admin.name}, ","]),
      body: [
        Template.rich([
          "Batch ",
          {:bold, batch_no},
          " (GTIN ",
          {:bold, gtin},
          ") held by your organization has been recalled."
        ]),
        Template.rich(["Incident reference: ", {:bold, reference}]),
        "Quarantine any remaining stock from this batch immediately and do not dispense or ship it onward."
      ]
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
