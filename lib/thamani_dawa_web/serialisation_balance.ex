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
            Organizations.serialisation_balance(organization_id,
              receive_timeout: 10_000,
              retry: false
            )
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

  @doc "One-line balance, e.g. for a dashboard cell."
  def summary(nil), do: "Loading balance…"
  def summary({:error, _reason}), do: "Balance unavailable"
  def summary({:ok, %{status: "no_active_plan"}}), do: "No active plan"
  def summary({:ok, %{plan: "prepay"} = balance}), do: "#{format(balance.remaining)} serials left"
  def summary({:ok, balance}), do: "#{format(balance.generated)} generated this cycle"

  def caption({:error, reason}), do: error_message(reason)

  def caption({:ok, %{plan: plan, status: status}}),
    do: "Organization balance · #{plan_label(plan)} · #{status_label(status)}"

  def caption(nil), do: "Organization balance"

  def plan_label("prepay"), do: "Prepay"
  def plan_label("flex"), do: "Flex pay-as-you-go"
  def plan_label(_plan), do: "No plan"

  def status_label("active"), do: "Active"
  def status_label("overdue"), do: "Payment overdue"
  def status_label("exhausted"), do: "Exhausted"
  def status_label(_status), do: "No active plan"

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
