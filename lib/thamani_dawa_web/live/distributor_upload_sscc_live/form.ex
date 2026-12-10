defmodule ThamaniDawaWeb.DistributorUploadSsccLive.Form do
  @moduledoc """
  Adds a pallet or loose shipper SSCC (with its from/to parties), or a
  shipper SSCC on an existing pallet, for GS1 data upload.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.{GlnLookup, UploadContainers}

  @impl true
  def mount(params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    pallet =
      if params["pallet_id"],
        do: UploadContainers.get_pallet!(organization_id, params["pallet_id"])

    kind = if pallet, do: "shipper", else: "pallet"

    {:ok,
     socket
     |> assign(
       page_title: "Add an SSCC",
       pallet: pallet,
       kind: kind,
       gln_status: %{"from" => nil, "to" => nil},
       autofilled: MapSet.new(["to"]),
       default_params: default_receiver_params(organization_id)
     )
     |> assign_form(nil)}
  end

  @impl true
  def handle_event("set-kind", %{"kind" => kind}, %{assigns: %{pallet: nil}} = socket)
      when kind in ~w(pallet shipper) do
    {:noreply, socket |> assign(kind: kind) |> assign_form(nil)}
  end

  def handle_event("validate", %{"sscc" => params}, socket) do
    previous = socket.assigns.params

    socket =
      Enum.reduce(~w(from to), assign_form(socket, params, :validate), fn side, acc ->
        gln = String.trim(params["#{side}_gln"] || "")

        cond do
          gln == String.trim(previous["#{side}_gln"] || "") ->
            acc

          Regex.match?(~r/\A\d{13}\z/, gln) ->
            acc |> clear_autofill(side) |> lookup_gln(side, gln)

          true ->
            acc |> clear_autofill(side) |> put_gln_status(side, nil)
        end
      end)

    {:noreply, socket}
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
        {:noreply,
         socket
         |> assign(params: params, form_action: :validate, form: to_form(changeset, as: :sscc))
         |> push_event("scroll-into-view", %{id: first_error_id(changeset)})}
    end
  end

  @impl true
  def handle_async({:gln, side}, {:ok, {gln, result}}, socket) do
    if String.trim(socket.assigns.params["#{side}_gln"] || "") == gln do
      case result do
        {:ok, party} ->
          params =
            socket.assigns.params
            |> Map.put("#{side}_company_name", party.company || "")
            |> Map.put("#{side}_address", party.address || "")
            |> Map.put("#{side}_po_box", party.po_box || "")

          {:noreply,
           socket
           |> assign_form(params, socket.assigns.form_action)
           |> assign(autofilled: MapSet.put(socket.assigns.autofilled, side))
           |> put_gln_status(side, :found)}

        {:error, _reason} ->
          {:noreply, put_gln_status(socket, side, :not_found)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_async({:gln, side}, _exit, socket),
    do: {:noreply, put_gln_status(socket, side, :not_found)}

  defp lookup_gln(socket, side, gln) do
    socket
    |> put_gln_status(side, :looking)
    |> start_async({:gln, side}, fn -> {gln, GlnLookup.resolve_party(gln)} end)
  end

  defp clear_autofill(socket, side) do
    if MapSet.member?(socket.assigns.autofilled, side) do
      params =
        Map.merge(socket.assigns.params, %{
          "#{side}_company_name" => "",
          "#{side}_address" => "",
          "#{side}_po_box" => ""
        })

      socket
      |> assign_form(params, socket.assigns.form_action)
      |> assign(autofilled: MapSet.delete(socket.assigns.autofilled, side))
    else
      socket
    end
  end

  defp put_gln_status(socket, side, status),
    do: assign(socket, gln_status: Map.put(socket.assigns.gln_status, side, status))

  defp assign_form(socket, params, action \\ nil)

  defp assign_form(socket, nil, action) do
    params = if socket.assigns.pallet, do: %{}, else: socket.assigns.default_params
    assign_form(socket, params, action)
  end

  defp assign_form(socket, params, action) do
    changeset =
      case socket.assigns do
        %{kind: "pallet"} -> UploadContainers.change_pallet(params)
        %{pallet: pallet} -> UploadContainers.change_shipper(params, not is_nil(pallet))
      end

    assign(socket,
      params: params,
      form_action: action,
      form: to_form(Map.put(changeset, :action, action), as: :sscc)
    )
  end

  @field_order ~w(sscc from_gln from_company_name from_address from_po_box
                  to_gln to_company_name to_address to_po_box)a

  defp first_error_id(changeset) do
    keys = Keyword.keys(changeset.errors)
    field = Enum.find(@field_order, &(&1 in keys)) || List.first(keys) || :sscc
    "sscc_#{field}"
  end

  defp default_receiver_params(organization_id) do
    case GlnLookup.search_origin(organization_id, "", 1) do
      [site | _] ->
        %{
          "to_gln" => site.gln,
          "to_company_name" => site.name,
          "to_address" => site.address || ""
        }

      [] ->
        %{}
    end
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
            class="space-y-8 rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm lg:p-8"
          >
            <fieldset :if={is_nil(@pallet)}>
              <legend class="mb-3 text-sm font-bold text-td-ink">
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
              <.party_fields
                form={@form}
                side="from"
                title="From"
                hint="The supplier or manufacturer that sent this stock. Enter their GLN to fill in their details."
                status={@gln_status["from"]}
              />
              <.party_fields
                form={@form}
                side="to"
                title="To"
                hint="Your site that received it."
                status={@gln_status["to"]}
              />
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
          do: "border-td-accent bg-td-accent-tint ring-1 ring-td-accent",
          else: "border-td-hairline hover:border-td-field-edge-hover hover:bg-td-hover"
        )
      ]}
    >
      <span class={[
        "mt-0.5 grid size-5 shrink-0 place-items-center rounded-full border-2",
        if(@kind == @current, do: "border-td-accent", else: "border-td-field-edge")
      ]}>
        <span :if={@kind == @current} class="size-2.5 rounded-full bg-td-accent"></span>
      </span>
      <span>
        <span class="flex items-center gap-2 font-bold text-td-ink">
          <.icon name={@icon} class="size-5 text-td-ink-2" /> {@title}
        </span>
        <span class="mt-1 block text-sm text-td-ink-2">{@text}</span>
      </span>
    </button>
    """
  end

  attr :form, :any, required: true
  attr :side, :string, required: true
  attr :title, :string, required: true
  attr :hint, :string, required: true
  attr :status, :atom, default: nil

  defp party_fields(assigns) do
    ~H"""
    <fieldset id={"upload-party-#{@side}"} class="space-y-4 rounded-2xl border border-td-hairline p-5">
      <legend class="px-1 text-sm font-bold text-td-ink">{@title}</legend>
      <p class="-mt-2 text-sm text-td-ink-2">{@hint}</p>
      <div>
        <.input
          field={@form[:"#{@side}_gln"]}
          label="GLN"
          inputmode="numeric"
          maxlength="13"
          placeholder="13 digits"
          autocomplete="off"
          phx-debounce="300"
        />
        <p
          :if={@status}
          id={"upload-party-#{@side}-gln-status"}
          class={[
            "-mt-1 flex items-center gap-1.5 text-sm",
            @status == :found && "text-td-success",
            @status == :not_found && "text-td-warning",
            @status == :looking && "text-td-ink-2"
          ]}
        >
          <.icon
            name={
              case @status do
                :found -> "hero-check-circle-mini"
                :not_found -> "hero-exclamation-triangle-mini"
                :looking -> "hero-arrow-path-mini"
              end
            }
            class={["size-4", @status == :looking && "animate-spin"]}
          />
          {case @status do
            :found -> "Details filled in from the GS1 registry. Check them before saving."
            :not_found -> "This GLN wasn't found in the GS1 registry. Enter the details yourself."
            :looking -> "Looking up this GLN…"
          end}
        </p>
      </div>
      <.input field={@form[:"#{@side}_company_name"]} label="Company name" />
      <.input field={@form[:"#{@side}_address"]} type="textarea" label="Address" rows="3" />
      <.input field={@form[:"#{@side}_po_box"]} label="P.O. Box" />
    </fieldset>
    """
  end
end
