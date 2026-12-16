defmodule ThamaniDawa.ContactNotifier do
  @moduledoc "Validates contact-page enquiries and emails them to the Thamani Dawa and GS1 Kenya team."

  import Ecto.Changeset
  import Swoosh.Email

  alias ThamaniDawa.Emails.ContactTemplate, as: Template
  alias ThamaniDawa.Mailer

  @to "munavu@vumbuzi-ai.com"
  @cc [
    "lucy@vumbuzi-ai.com",
    "sean@vumbuzi-ai.com",
    "jackline.wavinya@gs1kenya.org",
    "joss@gs1kenya.org",
    "nelson@gs1kenya.org"
  ]

  @types %{name: :string, email: :string, organization: :string, message: :string}

  def recipients, do: %{to: @to, cc: @cc}

  @doc "Changeset for a contact enquiry (schemaless)."
  def change_enquiry(params \\ %{}) do
    {%{}, @types}
    |> cast(params, Map.keys(@types))
    |> update_change(:name, &String.trim/1)
    |> update_change(:email, &String.trim/1)
    |> validate_required([:name, :email, :message])
    |> validate_length(:name, max: 160)
    |> validate_length(:organization, max: 160)
    |> validate_length(:message, min: 5, max: 5000)
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/, message: "must be a valid email")
  end

  @doc "Validates the params and delivers the enquiry email."
  def submit(params) do
    with {:ok, enquiry} <- apply_action(change_enquiry(params), :insert),
         {:ok, _} <- deliver(enquiry) do
      {:ok, enquiry}
    end
  end

  defp deliver(enquiry) do
    config = Application.get_env(:thamani_dawa, ThamaniDawa.Accounts.UserNotifier)
    name = header_safe(enquiry.name)
    org = header_safe(Map.get(enquiry, :organization) || "")
    from_line = if org == "", do: name, else: "#{name} (#{org})"

    assigns = %{
      title: "New enquiry from the website",
      intro: Template.rich(["From ", {:bold, from_line}, " · ", enquiry.email]),
      body: String.split(enquiry.message, ~r/\R{2,}/, trim: true)
    }

    new()
    |> to(@to)
    |> cc(@cc)
    |> from({config[:sender_name], config[:sender_email]})
    |> reply_to({name, header_safe(enquiry.email)})
    |> subject("Website enquiry: #{from_line}")
    |> html_body(Template.render(assigns))
    |> text_body(Template.render_text(assigns))
    |> Mailer.deliver()
  end

  defp header_safe(value), do: value |> String.replace(~r/[\r\n]+/, " ") |> String.trim()
end
