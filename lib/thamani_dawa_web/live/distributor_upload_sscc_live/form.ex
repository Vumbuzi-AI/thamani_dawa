defmodule ThamaniDawaWeb.DistributorUploadSsccLive.Form do
  @moduledoc """
  Adds a pallet or loose shipper SSCC (with its from/to parties), or a
  shipper SSCC on an existing pallet, for GS1 data upload.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.UploadContainers

  @impl true
  def mount(params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    pallet =
      if params["pallet_id"],
        do: UploadContainers.get_pallet!(organization_id, params["pallet_id"])

    kind = if pallet, do: "shipper", else: "pallet"

    {:ok,
     socket
     |> assign(page_title: "Add an SSCC", pallet: pallet, kind: kind)
     |> assign_form(%{})}
  end

  @impl true
  def handle_event("set-kind", %{"kind" => kind}, %{assigns: %{pallet: nil}} = socket)
      when kind in ~w(pallet shipper) do
    {:noreply, socket |> assign(kind: kind) |> assign_form(%{})}
  end

  def handle_event("validate", %{"sscc" => params}, socket) do
    {:noreply, assign_form(socket, params, :validate)}
  end

  def handle_event("save", %{"sscc" => params}, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    result =
      case socket.assigns do
        %{kind: "pallet"} -> UploadContainers.create_pallet(organization_id, params)
        %{pallet: pallet} -> UploadContainers.create_shipper(organization_id, pallet, params)
      end

    case result do
      {:ok, %ThamaniDawa.Distributor.UploadPallet{} = pallet} ->
        {:noreply,
         socket
         |> put_flash(:info, "Pallet SSCC added. Add the shipper SSCCs on it next.")
         |> push_navigate(to: ~p"/distributor/data-upload/pallets/#{pallet.id}")}

      {:ok, shipper} ->
        {:noreply,
         socket
         |> put_flash(:info, "Shipper SSCC added. Add the GTINs and batches packed in it next.")
         |> push_navigate(to: ~p"/distributor/data-upload/shippers/#{shipper.id}")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset, as: :sscc))}
    end
  end

  defp assign_form(socket, params, action \\ nil) do
    changeset =
      case socket.assigns do
        %{kind: "pallet"} -> UploadContainers.change_pallet(params)
        %{pallet: pallet} -> UploadContainers.change_shipper(params, not is_nil(pallet))
      end

    assign(socket, form: to_form(Map.put(changeset, :action, action), as: :sscc))
  end

  defp back_path(nil), do: ~p"/distributor/data-upload"
  defp back_path(pallet), do: ~p"/distributor/data-upload/pallets/#{pallet.id}"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/data-upload"
      crumb="Add an SSCC"
    >
      <main id="distributor-upload-sscc-form" class="td-recipe td-list-page">
        <.td_page_header
          title={if(@pallet, do: "Add a shipper SSCC", else: "Add an SSCC")}
          subtitle={
            if(@pallet,
              do: "A shipper on pallet #{@pallet.sscc}. It ships from and to the pallet's parties.",
              else: "A pallet or a shipper SSCC, and where it ships from and to."
            )
          }
          back={back_path(@pallet)}
        />

        <div class="p-4 sm:p-6 lg:p-8">
          <.form
            for={@form}
            id="upload-sscc-form"
            phx-change="validate"
            phx-submit="save"
            class="space-y-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm lg:p-8"
          >
            <fieldset :if={is_nil(@pallet)}>
              <legend class="mb-3 text-sm font-bold text-slate-900">
                Is this a pallet or a shipper SSCC?
              </legend>
              <div class="grid gap-4 md:grid-cols-2">
                <.kind_option
                  kind="pallet"
                  current={@kind}
                  icon="hero-archive-box"
                  title="Pallet SSCC"
                  text="A whole pallet. Its shipper SSCCs are added on it next, and share where it ships from and to."
                />
                <.kind_option
                  kind="shipper"
                  current={@kind}
                  icon="hero-cube"
                  title="Shipper SSCC"
                  text="A single case (shipper). Its GTINs, batches and serials are added on it next."
                />
              </div>
            </fieldset>

            <div class="max-w-md">
              <.input
                field={@form[:sscc]}
                label={if(@kind == "pallet", do: "Pallet SSCC", else: "Shipper SSCC")}
                inputmode="numeric"
                maxlength="18"
                placeholder="18 digits"
                autocomplete="off"
              />
            </div>

            <div :if={is_nil(@pallet)} class="grid gap-6 lg:grid-cols-2">
              <.party_fields form={@form} side="from" title="From" />
              <.party_fields form={@form} side="to" title="To" />
            </div>

            <div class="flex justify-end gap-3">
              <.td_button id="cancel-upload-sscc" label="Cancel" navigate={back_path(@pallet)} />
              <.td_button
                id="save-upload-sscc"
                type="submit"
                variant="primary"
                glyph="check"
                label={if(@kind == "pallet", do: "Save pallet SSCC", else: "Save shipper SSCC")}
                phx-disable-with="Saving…"
              />
            </div>
          </.form>
        </div>
      </main>
    </Layouts.distributor_shell>
    """
  end

  attr :kind, :string, required: true
  attr :current, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :text, :string, required: true

  defp kind_option(assigns) do
    ~H"""
    <button
      type="button"
      id={"upload-kind-#{@kind}"}
      phx-click="set-kind"
      phx-value-kind={@kind}
      aria-pressed={to_string(@kind == @current)}
      class={[
        "flex items-start gap-3 rounded-2xl border p-5 text-left transition",
        if(@kind == @current,
          do: "border-emerald-700 bg-emerald-50/60 ring-1 ring-emerald-700",
          else: "border-slate-200 hover:border-slate-300 hover:bg-slate-50"
        )
      ]}
    >
      <span class={[
        "mt-0.5 grid size-5 shrink-0 place-items-center rounded-full border-2",
        if(@kind == @current, do: "border-emerald-700", else: "border-slate-300")
      ]}>
        <span :if={@kind == @current} class="size-2.5 rounded-full bg-emerald-700"></span>
      </span>
      <span>
        <span class="flex items-center gap-2 font-bold text-slate-950">
          <.icon name={@icon} class="size-5 text-slate-600" /> {@title}
        </span>
        <span class="mt-1 block text-sm text-slate-600">{@text}</span>
      </span>
    </button>
    """
  end

  attr :form, :any, required: true
  attr :side, :string, required: true
  attr :title, :string, required: true

  defp party_fields(assigns) do
    ~H"""
    <fieldset id={"upload-party-#{@side}"} class="space-y-4 rounded-2xl border border-slate-200 p-5">
      <legend class="px-1 text-sm font-bold text-slate-900">{@title}</legend>
      <.input field={@form[:"#{@side}_gln"]} label="GLN" inputmode="numeric" maxlength="13" />
      <.input field={@form[:"#{@side}_company_name"]} label="Company name" />
      <.input field={@form[:"#{@side}_address"]} type="textarea" label="Address" rows="3" />
      <.input field={@form[:"#{@side}_po_box"]} label="P.O. Box (optional)" />
    </fieldset>
    """
  end
end
