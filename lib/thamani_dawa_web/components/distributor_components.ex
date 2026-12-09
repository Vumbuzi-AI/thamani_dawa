defmodule ThamaniDawaWeb.DistributorComponents do
  @moduledoc """
  Shared UI for the distributor shipment workflow and serialisation billing:
  status badges for string-typed statuses, and money/date formatters.
  """

  use Phoenix.Component

  import ThamaniDawaWeb.CoreComponents, only: [status_badge: 1]

  @shipment_statuses %{
    "draft" => :draft,
    "submitted" => :submitted,
    "approved" => :approved,
    "rejected" => :rejected
  }

  @validation_statuses %{
    "ok" => :ok,
    "unknown_serial" => :unknown_serial,
    "data_mismatch" => :data_mismatch
  }

  @payment_statuses %{"pending" => :pending, "paid" => :paid, "failed" => :failed}

  @doc "Badge for a shipment status (`draft`, `submitted`, `approved`, `rejected`)."
  attr :status, :string, required: true
  attr :class, :any, default: nil

  def shipment_status_badge(assigns) do
    assigns = assign(assigns, :atom, Map.get(@shipment_statuses, assigns.status, :unknown))

    ~H"""
    <.status_badge status={@atom} class={@class} />
    """
  end

  @doc "Badge for an aggregation status (`draft`, `submitted`, `approved`, `rejected`)."
  attr :status, :string, required: true
  attr :class, :any, default: nil

  def aggregation_status_badge(assigns) do
    assigns = assign(assigns, :atom, Map.get(@shipment_statuses, assigns.status, :unknown))

    ~H"""
    <.status_badge status={@atom} class={@class} />
    """
  end

  @doc "Badge for a scanned aggregation item; `ok` is green, anything else is a warning."
  attr :status, :string, required: true
  attr :class, :any, default: nil

  def aggregation_validation_badge(assigns) do
    assigns =
      assigns
      |> assign(:atom, if(assigns.status == "ok", do: :ok, else: :unknown_serial))
      |> assign(:label, Phoenix.Naming.humanize(assigns.status))

    ~H"""
    <.status_badge status={@atom} label={@label} class={@class} />
    """
  end

  @doc """
  Badge for a scanned unit's validation status. Renders nothing for `"ok"`
  — the expected case for every normal scan — and only calls out units
  that need attention.
  """
  attr :status, :string, required: true
  attr :class, :any, default: nil

  def validation_badge(%{status: "ok"} = assigns) do
    ~H""
  end

  def validation_badge(assigns) do
    assigns = assign(assigns, :atom, Map.get(@validation_statuses, assigns.status, :unknown))

    ~H"""
    <.status_badge status={@atom} class={@class} />
    """
  end

  @doc "Badge for a serialisation payment status."
  attr :status, :string, required: true
  attr :class, :any, default: nil

  def payment_status_badge(assigns) do
    assigns = assign(assigns, :atom, Map.get(@payment_statuses, assigns.status, :unknown))

    ~H"""
    <.status_badge status={@atom} class={@class} />
    """
  end

  @doc "Formats a KES amount with thousands separators and two decimals."
  def kes(nil), do: "KES 0.00"

  def kes(%Decimal{} = amount) do
    [whole, fraction] =
      amount
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)
      |> String.split(".")
      |> case do
        [whole] -> [whole, "00"]
        parts -> parts
      end

    "KES " <> delimit(whole) <> "." <> String.pad_trailing(fraction, 2, "0")
  end

  def kes(amount) when is_integer(amount), do: kes(Decimal.new(amount))

  @doc "Formats an integer with thousands separators."
  def number(nil), do: "0"
  def number(value) when is_integer(value), do: value |> Integer.to_string() |> delimit()

  defp delimit("-" <> digits), do: "-" <> delimit(digits)

  defp delimit(digits) do
    digits
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  @doc "Formats a date as `04 Nov 2026`, or an em dash."
  def short_date(nil), do: "—"
  def short_date(%Date{} = date), do: ThamaniDawaWeb.TimeFormat.date(date)
  def short_date(%DateTime{} = datetime), do: ThamaniDawaWeb.TimeFormat.date(datetime)

  @doc "Formats a timestamp as `4 Nov 2026, 14:05` in EAT, or an em dash."
  def date_time(nil), do: "—"
  def date_time(datetime), do: ThamaniDawaWeb.TimeFormat.datetime(datetime)

  @doc """
  Pick list progress: each line's packed count against its quantity, plus
  packed units no line asked for. Takes `Distributor.pick_list_check/1`'s
  result; renders nothing when the shipment has no pick list.
  """
  attr :id, :string, required: true
  attr :check, :map, required: true

  def pick_list_progress(assigns) do
    ~H"""
    <section
      :if={@check.has_pick_list}
      id={@id}
      class="overflow-hidden rounded-2xl border border-thamani-stone bg-td-surface"
    >
      <header class="flex flex-wrap items-center justify-between gap-2 border-b border-thamani-stone px-4 py-3 sm:px-5">
        <div>
          <h2 class="text-sm font-semibold text-thamani-ink">Pick list</h2>
          <p class="text-xs text-thamani-pewter">What should be packed into this shipment.</p>
        </div>
        <span
          id={"#{@id}-status"}
          class={[
            "rounded-full px-2.5 py-1 text-xs font-semibold",
            if(@check.complete,
              do: "bg-emerald-50 text-emerald-700",
              else: "bg-amber-50 text-amber-700"
            )
          ]}
        >
          {if @check.complete, do: "Matches", else: "Not matching yet"}
        </span>
      </header>
      <ul class="divide-y divide-thamani-stone">
        <li
          :for={{line, index} <- Enum.with_index(@check.lines)}
          id={"#{@id}-line-#{index}"}
          class="flex items-center gap-3 px-4 py-3 sm:px-5"
        >
          <div class="min-w-0 flex-1">
            <p class="truncate text-sm font-medium text-thamani-ink">
              {line.product_name || "GTIN #{line.gtin}"}
            </p>
            <p class="font-mono text-xs text-thamani-pewter">
              {[
                line.gtin,
                if(line.batch, do: "Batch #{line.batch}", else: "Any batch"),
                if(line.shipper_number, do: "Shipper #{line.shipper_number}", else: "Any shipper")
              ]
              |> Enum.join(" · ")}
            </p>
            <div class="mt-2 h-1.5 overflow-hidden rounded-full bg-thamani-canvas">
              <div
                class={[
                  "h-full rounded-full transition-all duration-500",
                  pick_bar_class(line.status)
                ]}
                style={"width: #{min(100, round(line.packed * 100 / max(line.quantity, 1)))}%"}
              >
              </div>
            </div>
          </div>
          <span class={["shrink-0 text-sm font-semibold tabular-nums", pick_text_class(line.status)]}>
            {line.packed} / {line.quantity}
          </span>
        </li>
        <li
          :for={{extra, index} <- Enum.with_index(@check.unexpected)}
          id={"#{@id}-extra-#{index}"}
          class="flex items-center gap-3 bg-red-50/50 px-4 py-3 sm:px-5"
        >
          <div class="min-w-0 flex-1">
            <p class="truncate text-sm font-medium text-red-700">
              {extra.product_name || "GTIN #{extra.gtin}"} · not on pick list
            </p>
            <p class="font-mono text-xs text-thamani-pewter">
              {extra.gtin}{if extra.batch, do: " · Batch #{extra.batch}"}
            </p>
          </div>
          <span class="shrink-0 text-sm font-semibold tabular-nums text-red-700">
            +{extra.count}
          </span>
        </li>
      </ul>
    </section>
    """
  end

  defp pick_bar_class("complete"), do: "bg-emerald-500"
  defp pick_bar_class("over"), do: "bg-red-500"
  defp pick_bar_class(_short), do: "bg-amber-400"

  defp pick_text_class("complete"), do: "text-emerald-700"
  defp pick_text_class("over"), do: "text-red-700"
  defp pick_text_class(_short), do: "text-thamani-ink"
end
