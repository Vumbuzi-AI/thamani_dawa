defmodule ThamaniDawaWeb.SerialisationBalanceLive do
  @moduledoc """
  View-only serialisation balance for manufacturer and distributor admins,
  read live from GS1 Kenya with the organization's saved member API key.
  Plans, purchases and invoices are on the GS1 Kenya portal, never here.
  Distributors see the same balance under Org settings → Billing.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawaWeb.SerialisationBalance

  def mount(_params, _session, socket) do
    portal = socket.assigns.live_action

    {:ok,
     socket
     |> assign(:page_title, "Serial balance")
     |> assign(:portal, portal)
     |> assign(
       :keys_path,
       case portal do
         :manufacturer -> ~p"/manufacturer/api-keys"
         :organization -> ~p"/org/api-keys"
       end
     )
     |> assign(:balance, nil)
     |> SerialisationBalance.load_async()}
  end

  def handle_event("refresh", _params, socket),
    do: {:noreply, socket |> assign(:balance, nil) |> SerialisationBalance.load_async()}

  def handle_async(:serialisation_balance, result, socket),
    do: {:noreply, SerialisationBalance.assign_result(socket, result)}

  defp shell(%{portal: :organization} = assigns) do
    ~H"""
    <Layouts.org_shell flash={@flash} current_scope={@current_scope} current_path={~p"/org/billing"}>
      {render_slot(@inner_block)}
    </Layouts.org_shell>
    """
  end

  defp shell(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/billing"}
    >
      {render_slot(@inner_block)}
    </Layouts.manufacturer_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <.shell portal={@portal} flash={@flash} current_scope={@current_scope}>
      <.td_list_page
        title="Serial balance"
        subtitle="Your organization's balance at GS1 Kenya, shared by all sites. To change plan or buy serials, use the GS1 Kenya portal."
      >
        <:actions>
          <.td_button
            id="refresh-balance"
            label="Refresh"
            phx-click="refresh"
            disabled={is_nil(@balance)}
          />
          <.td_button
            id="manage-serialisation"
            variant="primary"
            label="Manage on GS1 Kenya"
            glyph="arrow-up-right"
            href={SerialisationBalance.manage_url()}
            target="_blank"
            rel="noopener noreferrer"
          />
        </:actions>

        <%= case @balance do %>
          <% nil -> %>
            <div id="balance-loading" class="td-notice" role="status">
              <p class="td-note">Loading your balance from GS1 Kenya…</p>
            </div>
          <% {:error, reason} -> %>
            <div id="balance-error" class="td-notice" role="alert">
              <div>
                <p class="td-notice-title">Balance not available</p>
                <p class="td-note">{SerialisationBalance.error_message(reason)}</p>
              </div>
              <.td_button
                :if={reason in [:unconfigured, :unauthorized]}
                id="balance-api-keys"
                label="API keys"
                navigate={@keys_path}
              />
            </div>
          <% {:ok, balance} -> %>
            <div class="dashboard-stat-grid" id="serialisation-balance">
              <.stat_tile
                id="balance-plan"
                icon="hero-credit-card"
                label="Plan"
                value={SerialisationBalance.plan_label(balance.plan)}
                sublabel={SerialisationBalance.status_label(balance.status)}
              />
              <.stat_tile
                :if={balance.plan == "prepay"}
                id="balance-remaining"
                icon="hero-cube"
                label="Serials left"
                value={SerialisationBalance.format(balance.remaining)}
                sublabel={
                  balance.quantity_limit &&
                    "of #{SerialisationBalance.format(balance.quantity_limit)} purchased"
                }
              />
              <.stat_tile
                id="balance-generated"
                icon="hero-qr-code"
                label="Generated"
                value={SerialisationBalance.format(balance.generated)}
                sublabel={
                  if balance.plan == "flex", do: "This billing cycle", else: "From this purchase"
                }
              />
              <.stat_tile
                id="balance-buffer"
                icon="hero-arrow-trending-up"
                label="Buffer used"
                value={SerialisationBalance.format(balance.buffer_used)}
                sublabel={"of #{SerialisationBalance.format(balance.buffer_limit)}"}
              />
              <.stat_tile
                :if={balance.plan == "flex"}
                id="balance-next-billing"
                icon="hero-clock"
                label="Next billing date"
                value={
                  if balance.next_billing_date, do: to_string(balance.next_billing_date), else: "—"
                }
              />
            </div>
        <% end %>
      </.td_list_page>
    </.shell>
    """
  end
end
