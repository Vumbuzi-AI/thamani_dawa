defmodule ThamaniDawaWeb.StockTakeLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Sites
  alias ThamaniDawa.StockTakes
  alias ThamaniDawa.StockTakes.StockTake
  alias ThamaniDawaWeb.CarePortal
  alias ThamaniDawaWeb.SiteScoping

  defp inventory_type(socket), do: CarePortal.inventory_type(socket.assigns.portal)

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    sites =
      scope
      |> Accounts.list_sites_for_user()
      |> Enum.filter(&CarePortal.site?(socket.assigns.portal, &1))

    {:ok,
     socket
     |> assign(:search, "")
     |> assign(:sites, sites)
     |> assign(:sites_by_id, scope.organization_id |> Sites.list_sites() |> Map.new(&{&1.id, &1}))
     |> reload_stock_takes()}
  end

  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, _params) do
    scope = socket.assigns.current_scope
    sites = socket.assigns.sites

    default_site_id =
      case sites do
        [single_site] -> single_site.id
        _ -> SiteScoping.default_site_id(scope)
      end

    assign(socket,
      form:
        to_form(
          StockTakes.change_stock_take(%StockTake{}, %{
            requested_by_id: scope.user.id,
            inventory_type: inventory_type(socket),
            site_id: default_site_id
          }),
          as: :stock_take
        )
    )
  end

  defp apply_action(socket, :index, _params) do
    assign(socket, form: nil)
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, socket |> assign(:search, search) |> reload_stock_takes()}
  end

  def handle_event("validate", %{"stock_take" => attrs}, socket) do
    changeset =
      %StockTake{}
      |> StockTakes.change_stock_take(attrs)
      |> validate_site_access(socket.assigns.sites)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, form: to_form(changeset, as: :stock_take))}
  end

  def handle_event("save", %{"stock_take" => attrs}, socket) do
    scope = socket.assigns.current_scope
    org_id = scope.organization_id

    attrs =
      attrs
      |> Map.put_new("requested_by_id", to_string(scope.user.id))
      |> Map.put("inventory_type", to_string(inventory_type(socket)))

    changeset =
      %StockTake{}
      |> StockTakes.change_stock_take(attrs)
      |> validate_site_access(socket.assigns.sites)

    if changeset.valid? do
      case StockTakes.create_stock_take(org_id, attrs) do
        {:ok, stock_take} ->
          {:noreply,
           socket
           |> put_flash(:info, "Stock take started.")
           |> push_navigate(to: CarePortal.stock_take(socket.assigns.portal, stock_take.id))}

        {:error, changeset} ->
          {:noreply, assign(socket, form: to_form(changeset, as: :stock_take))}
      end
    else
      {:noreply,
       assign(socket, form: to_form(Map.put(changeset, :action, :validate), as: :stock_take))}
    end
  end

  defp validate_site_access(changeset, allowed_sites) do
    allowed_ids = Enum.map(allowed_sites, & &1.id)

    case Ecto.Changeset.get_field(changeset, :site_id) do
      nil ->
        changeset

      site_id ->
        if site_id in allowed_ids do
          changeset
        else
          Ecto.Changeset.add_error(changeset, :site_id, "is not a site you can act on")
        end
    end
  end

  defp reload_stock_takes(socket) do
    scope = socket.assigns.current_scope
    org_id = scope.organization_id

    stock_takes =
      case SiteScoping.default_site_id(scope) do
        nil ->
          org_id
          |> StockTakes.list_stock_takes()
          |> Enum.filter(&(&1.inventory_type == inventory_type(socket)))

        site_id ->
          StockTakes.list_stock_takes_for_site(org_id, site_id, inventory_type(socket))
      end

    query = socket.assigns.search |> String.trim() |> String.downcase()

    stock_takes =
      Enum.filter(stock_takes, fn take ->
        query == "" or
          Enum.any?(
            [take.id, take.notes, site_name(socket.assigns.sites_by_id, take.site_id)],
            fn value ->
              value |> to_string() |> String.downcase() |> String.contains?(query)
            end
          )
      end)

    stream(socket, :stock_takes, stock_takes, reset: true)
  end

  defp site_name(sites_by_id, site_id) do
    case sites_by_id[site_id] do
      nil -> "—"
      site -> site.name
    end
  end

  defp continue_label(:draft), do: "Continue counting"
  defp continue_label(:pending), do: "View"
  defp continue_label(_status), do: "View"

  def render(assigns) do
    ~H"""
    <Layouts.care_shell
      table_search
      portal={@portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={CarePortal.stock_takes(@portal)}
    >
      <.td_list_page
        title="Stock takes"
        subtitle="Count physical inventory and reconcile it with recorded stock."
      >
        <:actions>
          <.td_button
            variant="primary"
            label="New stock take"
            glyph="plus"
            patch={CarePortal.stock_takes_new(@portal)}
          />
        </:actions>

        <.modal
          :if={@live_action == :new}
          id="stock-take-modal"
          show
          on_cancel={JS.patch(CarePortal.stock_takes(@portal))}
        >
          <h2 class="text-2xl font-medium tracking-tight text-thamani-forest mb-4">
            Start a new stock take
          </h2>
          <.form for={@form} id="stock-take-form" phx-submit="save" phx-change="validate">
            <input type="hidden" name="stock_take[requested_by_id]" value={@current_scope.user.id} />
            <%= if length(@sites) == 1 do %>
              <% site = hd(@sites) %>
              <.input field={@form[:site_id]} type="hidden" value={site.id} />
              <div class="mb-3">
                <span class="thamani-label">Site</span>
                <p class="text-sm font-medium text-td-ink">{site.name}</p>
              </div>
            <% else %>
              <.input
                field={@form[:site_id]}
                type="select"
                label="Site"
                options={Enum.map(@sites, &{&1.name, &1.id})}
                prompt="Choose a site"
                required
              />
            <% end %>
            <.input field={@form[:notes]} type="textarea" label="Notes" rows="3" />
            <div class="mt-4">
              <.button variant="primary" class="w-full">Start counting</.button>
            </div>
          </.form>
        </.modal>

        <div class="td-toolbar">
          <.td_table_search
            id="stock-take-search"
            value={@search}
            placeholder="Search by stock take, site, or notes"
          />
        </div>

        <.table id="stock-takes" rows={@streams.stock_takes}>
          <:col :let={{_id, take}} label="Site">{site_name(@sites_by_id, take.site_id)}</:col>
          <:col :let={{_id, take}} label="Status">
            <.status_badge status={take.status} />
          </:col>
          <:col :let={{_id, take}} label="Notes">{take.notes || "—"}</:col>
          <:col :let={{_id, take}} label="Started">
            {ThamaniDawaWeb.TimeFormat.date(take.inserted_at)}
          </:col>
          <:action :let={{_id, take}}>
            <.button variant="ghost" navigate={CarePortal.stock_take(@portal, take.id)} class="gap-2">
              <.icon
                name={if take.status == :draft, do: "hero-pencil-square", else: "hero-eye"}
                class="size-4"
              />
              {continue_label(take.status)}
            </.button>
          </:action>
          <:empty_state>
            <.blank_state icon="hero-clipboard-document-list" title="No stock takes yet">
              Start a stock take to count and reconcile your physical inventory.
            </.blank_state>
          </:empty_state>
        </.table>
      </.td_list_page>
    </Layouts.care_shell>
    """
  end
end
