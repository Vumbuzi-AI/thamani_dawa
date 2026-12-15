defmodule ThamaniDawaWeb.CrmLive.Helpers do
  @moduledoc "Labels, badge tones and picker options shared by the CRM pages."

  alias ThamaniDawa.Crm.{Activity, Contact}

  # East Africa Time, which the team types meeting times in.
  @eat_offset_seconds 3 * 3600

  def stage_label(:meeting_held), do: "Meeting held"
  def stage_label(stage), do: Phoenix.Naming.humanize(stage)

  def stage_tone(:customer), do: "success"
  def stage_tone(:onboarding), do: "info"
  def stage_tone(:meeting_held), do: "info"
  def stage_tone(:lost), do: "danger"
  def stage_tone(_stage), do: "neutral"

  def payment_label(:not_started), do: "Not started"
  def payment_label(status), do: Phoenix.Naming.humanize(status)

  def payment_tone(:paid), do: "success"
  def payment_tone(:partially_paid), do: "warning"
  def payment_tone(:invoiced), do: "info"
  def payment_tone(_status), do: "neutral"

  def kind_label(:whatsapp), do: "WhatsApp"
  def kind_label(kind), do: Phoenix.Naming.humanize(kind)

  def type_label(nil), do: "—"
  def type_label(kind), do: Phoenix.Naming.humanize(kind)

  def type_options, do: Enum.map(Contact.kinds(), &{type_label(&1), &1})

  def stage_options, do: Enum.map(Contact.stages(), &{stage_label(&1), &1})
  def payment_options, do: Enum.map(Contact.payment_statuses(), &{payment_label(&1), &1})
  def kind_options, do: Enum.map(Activity.kinds(), &{kind_label(&1), &1})

  def member_options(members), do: Enum.map(members, &{person(&1), &1.id})

  def filter_options(values, label_fun),
    do: [{"", "Any"} | Enum.map(values, &{to_string(&1), label_fun.(&1)})]

  def person(nil), do: "Unassigned"
  def person(user), do: user.name || user.email

  @doc "Whether an open task is past its due date."
  def overdue?(%{status: :open, due_on: %Date{} = due}),
    do: Date.compare(due, Date.utc_today()) == :lt

  def overdue?(_task), do: false

  @doc "Turns a `datetime-local` value typed in EAT into a UTC ISO string."
  def eat_to_utc(params, key) do
    with value when is_binary(value) and value != "" <- params[key],
         {:ok, naive} <- NaiveDateTime.from_iso8601(pad_seconds(value)) do
      utc =
        naive
        |> DateTime.from_naive!("Etc/UTC")
        |> DateTime.add(-@eat_offset_seconds, :second)

      Map.put(params, key, DateTime.to_iso8601(utc))
    else
      _ -> params
    end
  end

  @doc "A UTC datetime as a `datetime-local` value in EAT."
  def utc_to_eat_input(nil), do: nil

  def utc_to_eat_input(%DateTime{} = at) do
    at
    |> DateTime.add(@eat_offset_seconds, :second)
    |> DateTime.to_naive()
    |> NaiveDateTime.truncate(:second)
    |> NaiveDateTime.to_iso8601()
    |> String.slice(0, 16)
  end

  def utc_to_eat_input(other), do: other

  defp pad_seconds(value) when byte_size(value) == 16, do: value <> ":00"
  defp pad_seconds(value), do: value
end
