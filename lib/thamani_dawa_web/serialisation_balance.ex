defmodule ThamaniDawaWeb.SerialisationBalance do
  @moduledoc """
  Display helpers for the GS1 Kenya serialisation balance. `nil` is a balance
  still loading; otherwise the result of `Organizations.serialisation_balance/2`.
  """

  import Phoenix.LiveView, only: [start_async: 3]

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.RegistryCache

  @manage_url "https://gs1kenya.org/healthcare"
  @cache_ttl_ms :timer.seconds(30)
  @stale_if_error_ms :timer.minutes(10)
  @low_share_percent 20

  @doc "Whether to link to the balance page: it is for organization admins."
  def link?(%Scope{} = scope), do: Scope.admin?(scope)

  @doc "Where members change plan or buy serials."
  def manage_url, do: @manage_url

  @doc "Assigns an unloaded balance. Call on mount, before `load_async/1`."
  def assign_defaults(socket) do
    Phoenix.Component.assign(socket,
      balance: nil,
      balance_refreshing?: false,
      balance_refresh_error: nil
    )
  end

  @doc "Starts loading the balance as the `:serialisation_balance` async, once connected."
  def load_async(socket) do
    if Phoenix.LiveView.connected?(socket) do
      organization_id = socket.assigns.current_scope.organization_id

      socket
      |> Phoenix.Component.assign(balance_refreshing?: true, balance_refresh_error: nil)
      |> start_async(:serialisation_balance, fn ->
        RegistryCache.fetch(
          {:gs1_serialisation_balance, organization_id},
          fn ->
            organization_id
            |> Organizations.serialisation_balance(receive_timeout: 10_000, retry: false)
            |> stamp_fetched_at()
          end,
          &RegistryCache.default_cacheable?/1,
          ttl_ms: @cache_ttl_ms,
          stale_if_error_ms: @stale_if_error_ms
        )
      end)
    else
      socket
    end
  end

  @doc """
  Drops the cached balance and starts a fresh GS1 read. A balance already on
  screen stays until the read returns.
  """
  def refresh_async(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    Organizations.invalidate_serialisation_balance(organization_id)
    load_async(socket)
  end

  defp stamp_fetched_at({:ok, balance}) when is_map(balance),
    do: {:ok, Map.put(balance, :fetched_at, DateTime.utc_now())}

  defp stamp_fetched_at(result), do: result

  @doc """
  Assigns the outcome of the `:serialisation_balance` async.

  A later failure keeps a balance this page already showed and records
  `:balance_refresh_error`. `nil` stays reserved for a first load still in flight.
  """
  def assign_result(socket, {:ok, {:ok, _} = result}) do
    Phoenix.Component.assign(socket,
      balance: result,
      balance_refreshing?: false,
      balance_refresh_error: nil
    )
  end

  def assign_result(socket, {:ok, {:error, reason}}), do: keep_or_fail(socket, reason)
  def assign_result(socket, {:exit, _reason}), do: keep_or_fail(socket, :unavailable)

  def assign_result(socket, {:ok, result}) do
    Phoenix.Component.assign(socket,
      balance: result,
      balance_refreshing?: false,
      balance_refresh_error: nil
    )
  end

  @doc "Shown beside a balance that stayed on screen after a failed refresh."
  def refresh_failure_note(reason) do
    error_message(reason) <> " Showing the last balance."
  end

  defp keep_or_fail(%{assigns: %{balance: {:ok, _}}} = socket, reason) do
    Phoenix.Component.assign(socket, balance_refreshing?: false, balance_refresh_error: reason)
  end

  defp keep_or_fail(socket, reason) do
    Phoenix.Component.assign(socket,
      balance: {:error, reason},
      balance_refreshing?: false,
      balance_refresh_error: nil
    )
  end

  @doc """
  The current billing cycle as `{first_day, last_day}`, derived from GS1's next
  billing date. `nil` when the date is missing or already past.
  """
  def cycle({:ok, %{next_billing_date: %Date{} = next}}, %Date{} = today) do
    if Date.compare(next, today) == :gt do
      {previous_month_same_day(next), Date.add(next, -1)}
    end
  end

  defp previous_month_same_day(%Date{} = date) do
    previous = date |> Date.beginning_of_month() |> Date.add(-1)
    Date.new!(previous.year, previous.month, min(date.day, Date.days_in_month(previous)))
  end

  def cycle(_balance, _today), do: nil

  @doc "Glance tone. Plan problems are only flagged on the Billing tab."
  def tone({:error, _reason}), do: "warning"
  def tone(_balance), do: "info"

  @doc """
  Headline for the manufacturer's balance cell. On Flex the figure is what
  GS1 Kenya bills, never what this app issued.
  """
  def billing_value(nil), do: "Loading balance…"
  def billing_value({:error, _reason}), do: "Balance unavailable"
  def billing_value({:ok, %{status: "no_active_plan"}}), do: "No active plan"

  def billing_value({:ok, %{plan: "prepay"} = balance}),
    do: "#{format(balance.remaining)} serials left"

  def billing_value({:ok, balance}), do: "#{format(balance.generated)} billed by GS1 Kenya"

  @doc """
  Caption for the manufacturer's balance cell. `issued` is what this app issued
  since the cycle began, or `nil` when the cycle is unknown.
  """
  def billing_caption({:ok, %{status: status}} = balance, cycle, issued)
      when status != "no_active_plan",
      do: active_caption(balance, cycle, issued)

  def billing_caption(balance, _cycle, _issued), do: caption(balance)

  @doc """
  Whether an active plan has at most #{@low_share_percent}% of its allowance left:
  the quantity limit on Prepay, the credit buffer on Flex.
  """
  def running_low?({:ok, %{status: "active"} = balance}) do
    case allowance(balance) do
      {left, limit} when is_integer(left) and is_integer(limit) and limit > 0 ->
        left * 100 <= limit * @low_share_percent

      _ ->
        false
    end
  end

  def running_low?(_balance), do: false

  defp allowance(%{plan: "prepay"} = balance), do: {balance.remaining, balance.quantity_limit}
  defp allowance(%{plan: "flex"} = balance), do: {balance.available, balance.buffer_limit}
  defp allowance(_balance), do: nil

  defp active_caption({:ok, %{plan: "prepay"}} = balance, _cycle, _issued), do: caption(balance)

  defp active_caption({:ok, %{plan: plan} = balance}, {first, last}, issued)
       when is_integer(issued) do
    elsewhere = max(balance.generated - issued, 0)

    "#{plan_label(plan)} · cycle #{short_date(first)} – #{short_date(last)} · " <>
      "#{format(issued)} via Thamani Dawa, #{format(elsewhere)} elsewhere on this key"
  end

  defp active_caption({:ok, %{plan: plan}}, _cycle, _issued),
    do: "#{plan_label(plan)} · cycle dates unavailable from GS1 Kenya"

  defp short_date(date), do: Calendar.strftime(date, "%-d %b")

  @doc """
  Whether generating serials or SSCCs is at risk: `:blocked` when the plan is
  overdue or exhausted, `:low` when the allowance is nearly used, else `nil`.
  """
  def generation_risk({:ok, %{status: status}}) when status in ["overdue", "exhausted"],
    do: :blocked

  def generation_risk(balance), do: if(running_low?(balance), do: :low)

  @doc "How long ago the balance was read from GS1 Kenya."
  def updated_label({:ok, %{fetched_at: %DateTime{} = at}}, %DateTime{} = now) do
    seconds = max(DateTime.diff(now, at), 0)

    cond do
      seconds < 60 -> "Updated just now from GS1 Kenya"
      seconds < 3600 -> "Updated #{div(seconds, 60)} min ago from GS1 Kenya"
      true -> "Updated #{div(seconds, 3600)} h ago from GS1 Kenya"
    end
  end

  def updated_label(_balance, _now), do: nil

  @doc "One-line balance, e.g. for a dashboard cell."
  def summary(nil), do: "Loading balance…"
  def summary({:error, _reason}), do: "Balance unavailable"
  def summary({:ok, %{status: "no_active_plan"}}), do: "No active plan"
  def summary({:ok, %{plan: "prepay"} = balance}), do: "#{format(balance.remaining)} serials left"
  def summary({:ok, balance}), do: "#{format(balance.generated)} generated this cycle"

  def caption({:error, reason}), do: error_message(reason)

  def caption({:ok, %{status: "no_active_plan"}}), do: "Organization balance · No plan"
  def caption({:ok, %{plan: plan}}), do: "Organization balance · #{plan_label(plan)}"

  def caption(nil), do: "Organization balance"

  def plan_label("prepay"), do: "Prepay"
  def plan_label("flex"), do: "Flex pay-as-you-go"
  def plan_label(_plan), do: "No plan"

  def error_message(:unconfigured), do: "Add your GS1 member API key to see your balance."

  def error_message(:unauthorized),
    do: "GS1 Kenya rejected the saved API key. Replace it in API keys."

  def error_message(:forbidden),
    do: "GS1 Kenya has not approved this key to read the balance."

  def error_message(_reason), do: "GS1 Kenya could not be reached. Try again in a moment."

  @doc "Codes that can still be generated; nil when uncapped or unknown."
  def available({:ok, %{available: available}}), do: available
  def available(_balance), do: nil

  @doc "The available figure as text."
  def available_label(nil), do: "Loading…"
  def available_label({:error, _reason}), do: "Unavailable"
  def available_label({:ok, %{available: nil}}), do: "Not capped"
  def available_label({:ok, %{available: available}}), do: format(available)

  def format(nil), do: "0"
  def format(value), do: ThamaniDawaWeb.DistributorComponents.number(value)
end
