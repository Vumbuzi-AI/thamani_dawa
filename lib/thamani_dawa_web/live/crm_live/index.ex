defmodule ThamaniDawaWeb.CrmLive.Index do
  @moduledoc "CRM contacts: who the GS1 team talks to, their stage and payment."
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.CrmLive.Helpers

  alias ThamaniDawa.Crm
  alias ThamaniDawa.Crm.Contact
  alias ThamaniDawa.PlatformUsers
  alias ThamaniDawaWeb.TimeFormat

  @filter_keys ~w(search kind stage payment_status owner_id)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "CRM")
     |> assign(:members, Crm.list_team_members())
     |> assign(:organizations, PlatformUsers.list_organizations())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = Map.new(@filter_keys, &{&1, params[&1] || ""})

    socket =
      socket
      |> assign(:filters, filters)
      |> assign(:overview, Crm.overview())
      |> assign(
        :rows,
        Crm.list_contacts(
          search: filters["search"],
          kind: filters["kind"],
          stage: filters["stage"],
          payment_status: filters["payment_status"],
          owner_id: filters["owner_id"]
        )
      )

    socket =
      if socket.assigns.live_action == :new do
        changeset =
          Crm.change_contact(%Contact{owner_id: socket.assigns.current_scope.user.id})

        assign(socket, :form, to_form(changeset))
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, push_patch(socket, to: path(Map.put(socket.assigns.filters, "search", search)))}
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in @filter_keys do
    {:noreply, push_patch(socket, to: path(Map.put(socket.assigns.filters, field, value)))}
  end

  def handle_event("validate", %{"contact" => params}, socket) do
    changeset = %Contact{} |> Crm.change_contact(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("save", %{"contact" => params}, socket) do
    case Crm.create_contact(params, socket.assigns.current_scope.user) do
      {:ok, contact} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{contact.name} added to the CRM.")
         |> push_navigate(to: ~p"/admin/crm/#{contact.id}")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp path(filters) do
    query = filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()
    ~p"/admin/crm?#{query}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.operator_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path="/admin/crm"
      crumb="CRM"
    >
      <.td_list_page
        title="CRM"
        subtitle="People we talk to about Thamani Dawa, where each one stands, and what we owe them next."
      >
        <:actions>
          <.td_button
            variant="secondary"
            label="Tasks"
            glyph="check-square"
            navigate={~p"/admin/crm/tasks"}
          />
          <.td_button
            id="new-crm-contact"
            variant="primary"
            label="Add contact"
            glyph="plus"
            patch={~p"/admin/crm/new"}
          />
        </:actions>

        <dl id="crm-overview" class="td-kv-grid is-pad is-3 td-card">
          <div class="td-kv">
            <dt class="td-kv-label">Contacts</dt>
            <dd class="td-kv-value">{number(@overview.contacts)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Customers</dt>
            <dd class="td-kv-value">{number(@overview.customers)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Started paying</dt>
            <dd class="td-kv-value">{number(@overview.paying)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Open tasks</dt>
            <dd class="td-kv-value">{number(@overview.open_tasks)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Overdue tasks</dt>
            <dd class="td-kv-value">{number(@overview.overdue_tasks)}</dd>
          </div>
        </dl>

        <:filters>
          <.td_table_search
            id="crm-search"
            class="is-full"
            value={@filters["search"]}
            placeholder="Search name, company, email or phone"
          />
          <div class="td-filter-row">
            <.td_filter_menu
              id="crm"
              field="kind"
              label="Type"
              value={@filters["kind"]}
              options={filter_options(Contact.kinds(), &type_label/1)}
            />
            <.td_filter_menu
              id="crm"
              field="stage"
              label="Stage"
              value={@filters["stage"]}
              options={filter_options(Contact.stages(), &stage_label/1)}
            />
            <.td_filter_menu
              id="crm"
              field="payment_status"
              label="Payment"
              value={@filters["payment_status"]}
              options={filter_options(Contact.payment_statuses(), &payment_label/1)}
            />
            <.td_filter_menu
              id="crm"
              field="owner_id"
              label="Owner"
              value={@filters["owner_id"]}
              options={[{"", "Any"} | Enum.map(@members, &{to_string(&1.id), person(&1)})]}
            />
            <span class="td-sub">{number(length(@rows))} contacts</span>
          </div>
        </:filters>

        <div class="td-list-table">
          <table id="crm-contacts" class="td-rows">
            <thead>
              <tr>
                <th>Contact</th>
                <th>Company</th>
                <th>Type</th>
                <th>Stage</th>
                <th>Payment</th>
                <th>Owner</th>
                <th>Open tasks</th>
                <th>Next due</th>
                <th>Last contact</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={row <- @rows}
                id={"crm-contact-#{row.contact.id}"}
                class="is-link"
                phx-click={JS.navigate(~p"/admin/crm/#{row.contact.id}")}
              >
                <td>
                  <.link class="td-link" navigate={~p"/admin/crm/#{row.contact.id}"}>
                    {row.contact.name}
                  </.link>
                  <span class="td-sub">{row.contact.email || row.contact.phone}</span>
                </td>
                <td>
                  {row.contact.company ||
                    (row.contact.organization && row.contact.organization.name) || "—"}
                </td>
                <td>{type_label(row.contact.kind)}</td>
                <td>
                  <.td_badge
                    tone={stage_tone(row.contact.stage)}
                    label={stage_label(row.contact.stage)}
                  />
                </td>
                <td>
                  <.td_badge
                    tone={payment_tone(row.contact.payment_status)}
                    label={payment_label(row.contact.payment_status)}
                  />
                </td>
                <td>{person(row.contact.owner)}</td>
                <td class="is-num">{number(row.open_tasks)}</td>
                <td class="td-sub">{TimeFormat.date(row.next_due)}</td>
                <td class="td-sub">{TimeFormat.date(row.last_activity_at)}</td>
              </tr>
              <tr :if={@rows == []}>
                <td colspan="9" class="td-sub">
                  No contacts yet. Add the first person you're talking to.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.td_list_page>

      <.td_overlay_form
        :if={@live_action == :new}
        id="crm-contact"
        title="Add contact"
        submit="Add contact"
        on_cancel={JS.patch(path(@filters))}
      >
        <.contact_form form={@form} members={@members} organizations={@organizations} />
      </.td_overlay_form>
    </Layouts.operator_shell>
    """
  end

  attr :form, :any, required: true
  attr :members, :list, required: true
  attr :organizations, :list, required: true

  def contact_form(assigns) do
    ~H"""
    <.form for={@form} id="crm-contact-form" phx-change="validate" phx-submit="save">
      <.input field={@form[:name]} label="Name" required />
      <.input field={@form[:company]} label="Company" />
      <.input field={@form[:job_title]} label="Job title" />
      <.input
        field={@form[:kind]}
        type="select"
        label="Type"
        prompt="Choose a type"
        options={type_options()}
      />
      <.input field={@form[:email]} type="email" label="Email" />
      <.input field={@form[:phone]} label="Phone" />
      <.input
        field={@form[:organization_id]}
        type="select"
        label="Registered organization on Thamani Dawa"
        prompt="Not registered yet"
        options={Enum.map(@organizations, fn {id, name} -> {name, id} end)}
      />
      <.input field={@form[:stage]} type="select" label="Stage" options={stage_options()} />
      <.input
        field={@form[:payment_status]}
        type="select"
        label="Payment"
        options={payment_options()}
      />
      <.input
        field={@form[:owner_id]}
        type="select"
        label="Owner"
        prompt="Nobody yet"
        options={member_options(@members)}
      />
      <.input field={@form[:notes]} type="textarea" label="Notes" />
    </.form>
    """
  end
end
