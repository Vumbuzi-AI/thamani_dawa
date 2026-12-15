defmodule ThamaniDawaWeb.CrmLive.Show do
  @moduledoc "One CRM contact: details, meetings and calls, and follow-up tasks."
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.CrmLive.Helpers

  alias ThamaniDawa.Crm
  alias ThamaniDawa.Crm.Task
  alias ThamaniDawa.PlatformUsers
  alias ThamaniDawaWeb.CrmLive.Index
  alias ThamaniDawaWeb.TimeFormat

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(:members, Crm.list_team_members())
     |> assign(:organizations, PlatformUsers.list_organizations())
     |> load_contact(id)
     |> reset_activity_form()
     |> reset_task_form()}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    socket =
      if socket.assigns.live_action == :edit do
        assign(socket, :form, to_form(Crm.change_contact(socket.assigns.contact)))
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"contact" => params}, socket) do
    changeset =
      socket.assigns.contact |> Crm.change_contact(params) |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("save", %{"contact" => params}, socket) do
    case Crm.update_contact(socket.assigns.contact, params) do
      {:ok, contact} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved.")
         |> load_contact(contact.id)
         |> push_patch(to: ~p"/admin/crm/#{contact.id}")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  def handle_event("log_activity", %{"activity" => params}, socket) do
    params = eat_to_utc(params, "occurred_at")
    %{contact: contact, current_scope: scope} = socket.assigns

    case Crm.log_activity(contact, params, scope.user) do
      {:ok, _activity} ->
        {:noreply,
         socket
         |> put_flash(:info, "Logged.")
         |> load_contact(contact.id)
         |> reset_activity_form()}

      {:error, changeset} ->
        {:noreply, assign(socket, :activity_form, to_form(changeset))}
    end
  end

  def handle_event("delete_activity", %{"id" => id}, socket) do
    Crm.delete_activity(socket.assigns.contact, id)
    {:noreply, load_contact(socket, socket.assigns.contact.id)}
  end

  def handle_event("add_task", %{"task" => params}, socket) do
    %{contact: contact, current_scope: scope} = socket.assigns
    params = Map.put(params, "contact_id", contact.id)

    case Crm.create_task(params, scope.user) do
      {:ok, _task} ->
        {:noreply,
         socket
         |> put_flash(:info, "Task added.")
         |> load_contact(contact.id)
         |> reset_task_form()}

      {:error, changeset} ->
        {:noreply, assign(socket, :task_form, to_form(changeset))}
    end
  end

  def handle_event("toggle_task", %{"id" => id}, socket) do
    task = Enum.find(socket.assigns.contact.tasks, &(to_string(&1.id) == id))

    if task do
      if task.status == :open, do: Crm.complete_task(task), else: Crm.reopen_task(task)
    end

    {:noreply, load_contact(socket, socket.assigns.contact.id)}
  end

  def handle_event("delete_task", %{"id" => id}, socket) do
    task = Enum.find(socket.assigns.contact.tasks, &(to_string(&1.id) == id))
    if task, do: Crm.delete_task(task)
    {:noreply, load_contact(socket, socket.assigns.contact.id)}
  end

  def handle_event("delete_contact", _params, socket) do
    {:ok, contact} = Crm.delete_contact(socket.assigns.contact)

    {:noreply,
     socket
     |> put_flash(:info, "#{contact.name} removed from the CRM.")
     |> push_navigate(to: ~p"/admin/crm")}
  end

  defp load_contact(socket, id) do
    contact = Crm.get_contact!(id)

    socket
    |> assign(:contact, contact)
    |> assign(:page_title, contact.name)
  end

  defp reset_activity_form(socket) do
    changeset = Crm.change_activity()
    at = Ecto.Changeset.get_field(changeset, :occurred_at)

    form =
      to_form(%{"kind" => "meeting", "occurred_at" => utc_to_eat_input(at), "summary" => ""},
        as: :activity
      )

    assign(socket, :activity_form, form)
  end

  defp reset_task_form(socket) do
    task = %Task{assignee_id: socket.assigns.current_scope.user.id}
    assign(socket, :task_form, to_form(Crm.change_task(task)))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.operator_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/admin/crm"
      crumb={@contact.name}
    >
      <section class="td-recipe" id="crm-contact-page">
        <.td_page_header
          title={@contact.name}
          subtitle={
            [@contact.job_title, @contact.company] |> Enum.reject(&is_nil/1) |> Enum.join(" · ")
          }
          back={~p"/admin/crm"}
        >
          <:status>
            <.td_badge :if={@contact.kind} tone="neutral" label={type_label(@contact.kind)} />
            <.td_badge tone={stage_tone(@contact.stage)} label={stage_label(@contact.stage)} />
            <.td_badge
              tone={payment_tone(@contact.payment_status)}
              label={"Payment: " <> payment_label(@contact.payment_status)}
            />
          </:status>
          <:actions>
            <.td_button
              id="delete-crm-contact"
              variant="secondary"
              label="Delete"
              phx-click="delete_contact"
              data-confirm="Delete this contact, its activity log and its tasks?"
            />
            <.td_button
              id="edit-crm-contact"
              variant="primary"
              label="Edit"
              glyph="pencil-simple"
              patch={~p"/admin/crm/#{@contact.id}/edit"}
            />
          </:actions>
        </.td_page_header>

        <div class="td-card">
          <.td_card_header title="Details" />
          <dl class="td-kv-grid is-pad is-3">
            <div class="td-kv">
              <dt class="td-kv-label">Email</dt>
              <dd class="td-kv-value">{@contact.email || "—"}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Phone</dt>
              <dd class="td-kv-value">{@contact.phone || "—"}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Owner</dt>
              <dd class="td-kv-value">{person(@contact.owner)}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">On Thamani Dawa as</dt>
              <dd class="td-kv-value">
                {(@contact.organization && @contact.organization.name) || "Not registered yet"}
              </dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Added</dt>
              <dd class="td-kv-value">{TimeFormat.date(@contact.inserted_at)}</dd>
            </div>
          </dl>
          <p :if={@contact.notes} class="td-crm-notes">
            {@contact.notes}
          </p>
        </div>

        <div class="td-card" id="crm-tasks-card">
          <.td_card_header title="Next steps" subtitle="Follow-ups, each with someone responsible." />
          <div class="td-list-table">
            <table id="crm-contact-tasks" class="td-rows">
              <thead>
                <tr>
                  <th>Task</th>
                  <th>Assigned to</th>
                  <th>Due</th>
                  <th>Status</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={task <- @contact.tasks} id={"crm-task-#{task.id}"}>
                  <td class="is-wrap">
                    {task.title}
                    <span :if={task.notes} class="td-sub">{task.notes}</span>
                  </td>
                  <td>{person(task.assignee)}</td>
                  <td class="td-sub">{TimeFormat.date(task.due_on)}</td>
                  <td><.task_badge task={task} /></td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"toggle-crm-task-#{task.id}"}
                      label={if(task.status == :open, do: "Mark done", else: "Reopen")}
                      phx-click="toggle_task"
                      phx-value-id={task.id}
                    />
                    <.td_button
                      id={"delete-crm-task-#{task.id}"}
                      label="Delete"
                      phx-click="delete_task"
                      phx-value-id={task.id}
                      data-confirm="Delete this task?"
                    />
                  </td>
                </tr>
                <tr :if={@contact.tasks == []}>
                  <td colspan="5" class="td-sub">No follow-ups yet.</td>
                </tr>
              </tbody>
            </table>
          </div>
          <.form
            for={@task_form}
            id="crm-task-form"
            phx-submit="add_task"
            class="td-crm-inline-form"
          >
            <.input
              field={@task_form[:title]}
              label="New task"
              placeholder="e.g. Send pricing proposal"
              required
            />
            <.input
              field={@task_form[:assignee_id]}
              type="select"
              label="Assign to"
              options={member_options(@members)}
            />
            <.input field={@task_form[:due_on]} type="date" label="Due" />
            <.td_button type="submit" variant="primary" label="Add task" />
          </.form>
        </div>

        <div class="td-card" id="crm-activity-card">
          <.td_card_header
            title="Meetings and conversations"
            subtitle="What was discussed, newest first."
          />
          <.form
            for={@activity_form}
            id="crm-activity-form"
            phx-submit="log_activity"
            class="td-crm-inline-form"
          >
            <.input field={@activity_form[:kind]} type="select" label="Type" options={kind_options()} />
            <.input field={@activity_form[:occurred_at]} type="datetime-local" label="When (EAT)" />
            <.input
              field={@activity_form[:summary]}
              type="textarea"
              label="What happened"
              placeholder="Who attended, what was agreed, any concerns"
              required
            />
            <.td_button type="submit" variant="primary" label="Log it" />
          </.form>
          <ol id="crm-activities" class="td-crm-timeline">
            <li :for={activity <- @contact.activities} id={"crm-activity-#{activity.id}"}>
              <div class="td-crm-timeline-hd">
                <.td_badge tone="info" label={kind_label(activity.kind)} />
                <span class="td-sub">
                  {TimeFormat.datetime(activity.occurred_at)} · {person(activity.author)}
                </span>
                <.td_button
                  id={"delete-crm-activity-#{activity.id}"}
                  label="Delete"
                  phx-click="delete_activity"
                  phx-value-id={activity.id}
                  data-confirm="Delete this entry?"
                />
              </div>
              <p class="td-crm-summary">{activity.summary}</p>
            </li>
            <li :if={@contact.activities == []} class="td-sub">Nothing logged yet.</li>
          </ol>
        </div>
      </section>

      <.td_overlay_form
        :if={@live_action == :edit}
        id="crm-contact"
        title="Edit contact"
        on_cancel={JS.patch(~p"/admin/crm/#{@contact.id}")}
      >
        <Index.contact_form form={@form} members={@members} organizations={@organizations} />
      </.td_overlay_form>
    </Layouts.operator_shell>
    """
  end

  attr :task, :any, required: true

  def task_badge(assigns) do
    ~H"""
    <%= cond do %>
      <% @task.status == :done -> %>
        <.td_badge tone="success" label="Done" />
      <% overdue?(@task) -> %>
        <.td_badge tone="danger" label="Overdue" />
      <% true -> %>
        <.td_badge tone="neutral" label="Open" />
    <% end %>
    """
  end
end
