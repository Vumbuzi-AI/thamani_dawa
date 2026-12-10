defmodule ThamaniDawaWeb.DistributorReturnsLive.New do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.LiveAuthorization

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    warehouses =
      scope.organization_id
      |> Sites.list_sites()
      |> Enum.filter(&(Site.distribution?(&1) and &1.is_active))

    receipts =
      scope.organization_id
      |> GoodsReceipts.paginate_distributor_receipts(:all, 1)
      |> Map.fetch!(:entries)

    {:ok,
     socket
     |> assign(:page_title, "New return")
     |> assign(:direction, nil)
     |> assign(:warehouses, warehouses)
     |> assign(:receipts, receipts)
     |> assign(:error, nil)
     |> assign(:form, to_form(default_params(scope, warehouses), as: :return))}
  end

  defp default_params(scope, warehouses) do
    site_id =
      if Enum.any?(warehouses, &(&1.id == scope.current_site_id)),
        do: scope.current_site_id,
        else: warehouses |> List.first() |> then(&(&1 && &1.id))

    %{
      "site_id" => site_id,
      "goods_receipt_id" => "",
      "destination_gln" => "",
      "reason" => "damaged",
      "order_number" => ""
    }
  end

  def handle_event("choose", %{"mode" => "customer"}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/distributor/returns/customer/new")}

  def handle_event("choose", %{"mode" => "supplier"}, socket),
    do: {:noreply, assign(socket, :direction, "supplier")}

  def handle_event("validate", %{"return" => params}, socket),
    do: {:noreply, assign(socket, :form, to_form(params, as: :return))}

  def handle_event("save", %{"return" => params}, socket) do
    %{current_scope: scope} = socket.assigns

    case Distributor.create_supplier_return(scope, scope.organization_id, scope.user, params) do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "Return #{shipment.order_number || shipment.reference} created. A mobile user at the warehouse can pack it now."
         )
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:form, to_form(params, as: :return))
         |> assign(:error, error_message(reason))}
    end
  end

  defp error_message(:site_not_found), do: "Choose the warehouse the stock leaves from."
  defp error_message(:receipt_not_found), do: "That receipt couldn't be found."
  defp error_message(:invalid_reason), do: "Choose a reason."

  defp error_message(%Ecto.Changeset{} = changeset) do
    changeset.errors
    |> Enum.map_join(" ", fn {field, {message, _}} -> "#{field_label(field)} #{message}." end)
  end

  defp error_message(_reason), do: "The return couldn't be created."

  defp field_label(:order_number), do: "Return authorisation:"
  defp field_label(:destination_gln), do: "Supplier GLN:"
  defp field_label(field), do: "#{field}:"

  defp reason_options do
    Enum.map(Shipment.return_reasons(), fn reason ->
      {reason |> String.replace("_", " ") |> String.capitalize(), reason}
    end)
  end

  defp receipt_options(receipts) do
    Enum.map(receipts, fn receipt ->
      {"#{receipt.number} · #{receipt.origin_company || receipt.origin_gln || "Unknown sender"}",
       receipt.id}
    end)
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/returns"}
      back={~p"/distributor/returns"}
      back_label="Returns"
      crumb="New return"
      crumb_parent="Returns"
    >
      <section class="td-recipe" id="distributor-return-new">
        <.td_page_header title="New return" subtitle="Which way is the stock going?" />

        <div class="td-pad">
          <div class="td-g2" id="return-direction">
            <.td_option_card
              id="return-from-customer"
              title="From a customer"
              body="Stock you shipped is coming back. Start from the original shipment."
              phx-click="choose"
              phx-value-mode="customer"
            />
            <.td_option_card
              id="return-to-supplier"
              title="To a supplier"
              body="Stock goes back to whoever sent it, packed and shipped like any shipment."
              selected={@direction == "supplier"}
              phx-click="choose"
              phx-value-mode="supplier"
            />
          </div>

          <section :if={@direction == "supplier"} class="td-card is-form" id="supplier-return-card">
            <.td_card_header
              title="Return to supplier"
              subtitle="Creates a draft return. A mobile user at the warehouse packs it; you approve it like a shipment."
            />
            <.form
              for={@form}
              id="supplier-return-form"
              phx-change="validate"
              phx-submit="save"
              class="td-pad"
            >
              <div class="td-form-grid">
                <.td_select
                  field={@form[:site_id]}
                  label="From warehouse"
                  options={Enum.map(@warehouses, &{&1.name, &1.id})}
                />
                <.td_select
                  field={@form[:goods_receipt_id]}
                  label="Returning against receipt (optional)"
                  prompt="No receipt: enter the supplier's GLN"
                  options={receipt_options(@receipts)}
                />
                <.td_input
                  :if={@form[:goods_receipt_id].value in [nil, ""]}
                  field={@form[:destination_gln]}
                  label="Supplier GLN"
                  inputmode="numeric"
                />
                <.td_select field={@form[:reason]} label="Reason" options={reason_options()} />
                <.td_input
                  field={@form[:order_number]}
                  label="Return authorisation number"
                  hint="The supplier's RMA or credit note reference."
                />
              </div>
              <p :if={@error} class="td-field-error" id="supplier-return-error">{@error}</p>
              <div class="td-actions">
                <.td_button id="cancel-return" label="Cancel" navigate={~p"/distributor/returns"} />
                <.td_button
                  id="create-supplier-return"
                  type="submit"
                  variant="primary"
                  label="Create return"
                  phx-disable-with="Creating…"
                />
              </div>
            </.form>
          </section>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
