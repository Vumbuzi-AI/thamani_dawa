defmodule ThamaniDawaWeb.CustomerLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Customers.Customer
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.SiteScoping

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    site_id = SiteScoping.default_site_id(scope)

    {:ok,
     socket
     |> assign(:site_id, site_id)
     |> assign(:sites, if(site_id, do: [], else: active_sites(scope.organization_id)))
     |> assign(:query, "")
     |> assign(:selected_party, nil)
     |> assign(:customer, nil)
     |> assign(:form, nil)
     |> assign(:gln_error, nil)
     |> load_customers()}
  end

  def handle_params(params, _uri, socket) do
    customer = customer_for_action(socket, params)

    {:noreply,
     socket
     |> assign(:customer, customer)
     |> assign(:selected_party, selected_party(customer))
     |> assign(:form, form_for(customer))
     |> assign(:gln_error, nil)
     |> load_customers()}
  end

  def handle_event("search", %{"query" => query}, socket),
    do: {:noreply, assign(socket, :query, String.trim(query))}

  def handle_event("validate", %{"customer" => params}, socket) do
    changeset =
      (socket.assigns.customer || %Customer{})
      |> Customers.change_customer(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset, as: :customer))}
  end

  def handle_event("save", %{"customer" => params}, socket) do
    scope = socket.assigns.current_scope
    customer = socket.assigns.customer
    party = socket.assigns.selected_party
    site_id = chosen_site_id(socket, params)

    result =
      cond do
        is_nil(party) ->
          {:error, :unverified}

        is_nil(socket.assigns.site_id) and is_nil(site_id) ->
          {:error, site_required(customer || %Customer{}, params)}

        is_nil(customer) ->
          Customers.create_verified_customer(
            scope.organization_id,
            scope.user.id,
            params,
            party,
            site_id
          )

        true ->
          Customers.update_verified_customer(customer, scope.user.id, params, party, site_id)
      end

    case result do
      {:ok, _customer} ->
        {:noreply,
         socket
         |> put_flash(:info, "Customer saved and GLN verified.")
         |> push_patch(to: index_path(socket))}

      {:error, :unverified} ->
        {:noreply,
         assign(socket, :gln_error, "Search for the GLN and select a verified GS1 result.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         assign(socket,
           form: to_form(changeset, as: :customer),
           gln_error: gln_error(changeset)
         )}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    customer = customer_for_action(socket, %{"id" => id})
    {:ok, _customer} = Customers.delete_customer(customer)
    {:noreply, load_customers(socket)}
  end

  def handle_info({:gln_selected, "customer-gln", party}, socket) do
    form =
      if party do
        params =
          Map.merge(socket.assigns.form.params || %{}, %{
            "gln" => party.gln,
            "address" => party.address
          })

        params =
          if params["name"] in [nil, ""], do: Map.put(params, "name", party.company), else: params

        to_form(Customers.change_customer(socket.assigns.customer || %Customer{}, params),
          as: :customer
        )
      else
        socket.assigns.form
      end

    {:noreply, assign(socket, selected_party: party, form: form, gln_error: nil)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp load_customers(socket) do
    customers =
      Customers.list_customers(
        socket.assigns.current_scope.organization_id,
        socket.assigns.site_id
      )

    assign(socket, :customers, customers)
  end

  defp active_sites(organization_id),
    do: organization_id |> Sites.list_sites() |> Enum.filter(& &1.is_active)

  # At a site, new customers are that site's and edits never move one. The
  # org-wide view picks the site in the form.
  defp chosen_site_id(%{assigns: %{site_id: nil, sites: sites}}, params),
    do: Enum.find_value(sites, &(to_string(&1.id) == params["site_id"] && &1.id))

  defp chosen_site_id(%{assigns: %{customer: nil, site_id: site_id}}, _params), do: site_id
  defp chosen_site_id(%{assigns: %{customer: customer}}, _params), do: customer.site_id

  defp site_required(customer, params) do
    customer
    |> Customers.change_customer(params)
    |> Ecto.Changeset.add_error(:site_id, "Choose a site")
    |> Map.put(:action, :validate)
  end

  defp customer_for_action(socket, %{"id" => id}),
    do:
      Customers.get_customer!(
        socket.assigns.current_scope.organization_id,
        id,
        socket.assigns.site_id
      )

  defp customer_for_action(_socket, _params), do: nil

  defp form_for(nil),
    do: to_form(Customers.change_customer(%Customer{}, %{customer_type: :other}), as: :customer)

  defp form_for(customer), do: to_form(Customers.change_customer(customer), as: :customer)

  # The unique index on organization and GLN reports its error on
  # :organization_id, which has no field in the form.
  defp gln_error(changeset) do
    cond do
      changeset.errors[:organization_id] -> "This site already has a customer with this GLN."
      error = changeset.errors[:gln] -> translate_error(error)
      true -> nil
    end
  end

  defp selected_party(nil), do: nil
  defp selected_party(%Customer{gln: nil}), do: nil

  defp selected_party(customer),
    do: %{gln: customer.gln, company: customer.name, address: customer.address}

  defp portal_kind(assigns),
    do:
      if(assigns.live_action in [:distributor, :distributor_new, :distributor_edit],
        do: :distributor,
        else: :manufacturer
      )

  defp index_path(socket),
    do:
      if(portal_kind(socket.assigns) == :distributor,
        do: ~p"/distributor/customers",
        else: ~p"/manufacturer/customers"
      )

  defp index_path_for(assigns),
    do:
      if(portal_kind(assigns) == :distributor,
        do: ~p"/distributor/customers",
        else: ~p"/manufacturer/customers"
      )

  defp new_path(assigns),
    do:
      if(portal_kind(assigns) == :distributor,
        do: ~p"/distributor/customers/new",
        else: ~p"/manufacturer/customers/new"
      )

  defp edit_path(assigns, id),
    do:
      if(portal_kind(assigns) == :distributor,
        do: ~p"/distributor/customers/#{id}/edit",
        else: ~p"/manufacturer/customers/#{id}/edit"
      )

  defp form_open?(assigns),
    do:
      assigns.live_action in [
        :distributor_new,
        :distributor_edit,
        :manufacturer_new,
        :manufacturer_edit
      ]

  defp filtered_customers(assigns) do
    term = String.downcase(assigns.query)

    Enum.filter(assigns.customers, fn customer ->
      term == "" or
        Enum.any?(
          [customer.name, customer.gln, customer.address],
          &(is_binary(&1) and String.contains?(String.downcase(&1), term))
        )
    end)
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        portal: portal_kind(assigns),
        rows: filtered_customers(assigns),
        form_open?: form_open?(assigns)
      )

    ~H"""
    <Layouts.portal_shell
      portal={@portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={index_path_for(assigns)}
      crumb="Customers"
    >
      <div id="customers-page" class="mx-auto w-full max-w-[1500px] space-y-4 sm:space-y-5">
        <header class="flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div>
            <p class="text-xs font-semibold uppercase tracking-[0.18em] text-thamani-forest">
              Sales address book
            </p><h1 class="mt-1 text-3xl font-semibold tracking-tight text-thamani-ink">Customers</h1><p class="mt-2 text-sm text-thamani-pewter">
              Save the names you use for customers and verify their destination GLNs with GS1.
            </p>
          </div>
          <.link
            patch={new_path(assigns)}
            id="new-customer"
            class="inline-flex items-center justify-center gap-2 rounded-xl bg-thamani-forest px-4 py-2.5 text-sm font-semibold text-white shadow-sm transition hover:-translate-y-0.5 hover:shadow-md"
          ><.icon name="hero-plus" class="size-4" /> Add customer</.link>
        </header>

        <section class="overflow-hidden rounded-2xl border border-thamani-stone bg-td-surface shadow-sm">
          <div class="border-b border-thamani-stone p-4">
            <.input
              name="query"
              value={@query}
              type="search"
              label="Search customers"
              placeholder="Name, GLN, or address"
              phx-keyup="search"
              phx-debounce="250"
            />
          </div>
          <div id="customers" class="divide-y divide-thamani-stone">
            <div
              :if={@rows == []}
              id="customers-empty"
              class="p-10 text-center text-sm text-thamani-pewter"
            >
              No customers found. Add one to make outbound shipments faster.
            </div>
            <article
              :for={customer <- @rows}
              id={"customer-#{customer.id}"}
              class="flex flex-col gap-4 p-4 transition hover:bg-td-hover sm:flex-row sm:items-center"
            >
              <div class="grid size-11 shrink-0 place-items-center rounded-xl bg-td-accent-tint text-thamani-forest">
                <.icon name="hero-building-storefront" class="size-5" />
              </div>
              <div class="min-w-0 flex-1">
                <h2 class="font-semibold text-thamani-ink">{customer.name}</h2><p class="mt-0.5 truncate text-sm text-thamani-pewter">
                  {customer.address || "No address"}
                </p>
                <p
                  :if={is_nil(@site_id) or is_nil(customer.site_id)}
                  id={"customer-site-#{customer.id}"}
                  class="mt-0.5 text-xs text-thamani-pewter"
                >
                  {if customer.site, do: customer.site.name, else: "All sites"}
                </p>
              </div>
              <div class="sm:text-right">
                <p class="font-mono text-sm font-semibold text-thamani-ink">
                  {customer.gln || "No GLN"}
                </p><span
                  :if={customer.verification_status == :verified}
                  class="mt-1 inline-flex items-center gap-1 text-xs font-semibold text-thamani-forest"
                ><.icon name="hero-check-badge" class="size-4" /> GS1 verified</span>
              </div>
              <div class="flex gap-1">
                <.link
                  patch={edit_path(assigns, customer.id)}
                  id={"edit-customer-#{customer.id}"}
                  class="grid size-9 place-items-center rounded-lg text-thamani-pewter transition hover:bg-td-accent-tint hover:text-thamani-forest"
                  aria-label="Edit customer"
                ><.icon name="hero-pencil-square" class="size-4" /></.link><button
                  id={"delete-customer-#{customer.id}"}
                  phx-click="delete"
                  phx-value-id={customer.id}
                  data-confirm="Delete this customer?"
                  class="grid size-9 place-items-center rounded-lg text-thamani-pewter transition hover:bg-red-50 hover:text-red-700"
                  aria-label="Delete customer"
                ><.icon name="hero-trash" class="size-4" /></button>
              </div>
            </article>
          </div>
        </section>
      </div>

      <.td_modal
        :if={@form_open?}
        id="customer-form-modal"
        show
        title={if @customer, do: "Edit customer", else: "Add customer"}
        subtitle="Find the customer's GLN in GS1, then save the name your team uses."
        on_cancel={JS.patch(index_path_for(assigns))}
      >
        <:body>
          <.form
            for={@form}
            id="customer-form"
            phx-change="validate"
            phx-submit="save"
            class="td-modal-form is-spacious"
          >
            <.td_select
              :if={is_nil(@site_id)}
              field={@form[:site_id]}
              label="Site"
              prompt="Choose a site"
              options={Enum.map(@sites, &{&1.name, &1.id})}
              required
            />
            <.td_input
              field={@form[:name]}
              label="Customer name"
              placeholder="e.g. Westlands Pharmacy"
              required
            />
            <div>
              <.live_component
                module={GlnField}
                id="customer-gln"
                name="customer[gln]"
                label="Destination GLN"
                hint="Search the GS1 directory and pick the customer's location."
                scope={:gs1}
                organization_id={@current_scope.organization_id}
                api_token={ThamaniDawa.Organizations.gs1_api_key(@current_scope.organization_id)}
                selected={@selected_party}
                readonly_selected
              />
              <p :if={@gln_error} id="customer-gln-error" class="td-field-error mt-2" role="alert">
                {@gln_error}
              </p>
            </div>
            <.td_input
              field={@form[:address]}
              label="Address"
              placeholder="Filled from GS1"
              optional
            />
            <.td_select
              field={@form[:customer_type]}
              label="Customer type"
              options={[
                {"Pharmacy", :pharmacy},
                {"Wholesaler", :wholesaler},
                {"Hospital", :hospital},
                {"Other", :other}
              ]}
              required
            />
            <div class="td-fgrid is-2">
              <.td_input field={@form[:contact_name]} label="Contact name" optional />
              <.td_input field={@form[:contact_phone]} type="tel" label="Contact phone" optional />
            </div>
            <.td_input field={@form[:contact_email]} type="email" label="Contact email" optional />
          </.form>
        </:body>
        <:footer>
          <.td_button
            id="cancel-customer"
            type="button"
            variant="secondary"
            label="Cancel"
            phx-click={JS.patch(index_path_for(assigns))}
          />
          <.td_button
            id="save-customer"
            type="submit"
            variant="primary"
            label="Save customer"
            form="customer-form"
          />
        </:footer>
      </.td_modal>
    </Layouts.portal_shell>
    """
  end
end
