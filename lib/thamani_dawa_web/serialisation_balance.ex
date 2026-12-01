defmodule ThamaniDawaWeb.SerialisationBalance do
  @moduledoc """
  Display helpers for the GS1 Kenya serialisation balance. `nil` is a balance
  still loading; otherwise the result of `Organizations.serialisation_balance/2`.
  """

  import Phoenix.LiveView, only: [start_async: 3]

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Organizations

  @manage_url "https://gs1kenya.org/healthcare"

  @doc "Whether to link to the balance page: it is for organization admins."
  def link?(%Scope{} = scope), do: Scope.admin?(scope)

  @doc "Where members change plan or buy serials."
  def manage_url, do: @manage_url

  @doc "Starts loading the balance as the `:serialisation_balance` async, once connected."
  def load_async(socket) do
    if Phoenix.LiveView.connected?(socket) do
      organization_id = socket.assigns.current_scope.organization_id

      start_async(socket, :serialisation_balance, fn ->
        Organizations.serialisation_balance(organization_id,
          receive_timeout: 10_000,
          retry: false
        )
      end)
    else
      socket
    end
  end

  @doc "Assigns the outcome of the `:serialisation_balance` async."
  def assign_result(socket, {:ok, result}),
    do: Phoenix.Component.assign(socket, :balance, result)

  def assign_result(socket, {:exit, _reason}),
    do: Phoenix.Component.assign(socket, :balance, {:error, :unavailable})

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
