defmodule ThamaniDawaWeb.DistributorUploadSsccLive.Pallet do
  @moduledoc "A pallet SSCC for GS1 data upload, with the shipper SSCCs on it."

  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.DistributorUploadSsccLive.Components

  alias ThamaniDawa.Distributor.UploadContainers

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    pallet = UploadContainers.get_pallet!(socket.assigns.current_scope.organization_id, id)

    {:ok,
     assign(socket, page_title: "Pallet #{pallet.sscc}", pallet: pallet, confirm_delete: false)}
  end

  @impl true
  def handle_event("delete-pallet", _params, %{assigns: %{confirm_delete: false}} = socket),
    do: {:noreply, assign(socket, confirm_delete: true)}

  def handle_event("delete-pallet", _params, socket) do
    case UploadContainers.delete_pallet(socket.assigns.pallet) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Pallet SSCC removed.")
         |> push_navigate(to: ~p"/distributor/data-upload")}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/data-upload"
      crumb={"Pallet #{@pallet.sscc}"}
    >
      <main id="distributor-upload-pallet" class="td-recipe td-list-page">
        <.td_page_header
          title={"Pallet SSCC: #{@pallet.sscc}"}
          subtitle="Its shipper SSCCs share where it ships from and to."
          back={~p"/distributor/data-upload"}
        >
          <:actions>
            <.td_button
              :if={Enum.all?(@pallet.shippers, &is_nil(&1.uploaded_at))}
              id="delete-upload-pallet"
              label={if(@confirm_delete, do: "Confirm remove", else: "Remove pallet")}
              variant={if(@confirm_delete, do: "danger-confirm", else: "danger")}
              phx-click="delete-pallet"
            />
            <.td_button
              id="add-pallet-shipper"
              variant="primary"
              glyph="plus"
              label="Add shipper SSCC"
              navigate={~p"/distributor/data-upload/pallets/#{@pallet.id}/shippers/new"}
            />
          </:actions>
        </.td_page_header>

        <div class="space-y-6 p-4 sm:p-6 lg:p-8">
          <section class="rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm">
            <.parties record={@pallet} />
          </section>

          <section class="overflow-hidden rounded-2xl border border-td-hairline bg-td-surface shadow-sm">
            <div class="border-b border-td-hairline px-6 py-4">
              <h2 class="font-bold text-td-ink">
                {number(length(@pallet.shippers))} shipper SSCC{if length(@pallet.shippers) != 1,
                  do: "s"}
              </h2>
              <p class="text-sm text-td-ink-2">
                GS1 records the pallet when its first shipper is uploaded.
              </p>
            </div>
            <div id="pallet-shippers" class="divide-y divide-td-hairline">
              <.shipper_row :for={shipper <- @pallet.shippers} shipper={shipper} />
              <p :if={@pallet.shippers == []} class="px-6 py-10 text-center text-sm text-td-ink-2">
                No shipper SSCCs on this pallet yet.
              </p>
            </div>
          </section>
        </div>
      </main>
    </Layouts.distributor_shell>
    """
  end
end
