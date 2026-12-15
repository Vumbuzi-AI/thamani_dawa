defmodule ThamaniDawaWeb.CrmLive.Tasks do
  @moduledoc "Every CRM follow-up, filterable by who it's assigned to. Opens on your own open tasks."
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.CrmLive.Helpers

  alias ThamaniDawa.Crm
  alias ThamaniDawa.Crm.Task
  alias ThamaniDawaWeb.CrmLive.Show
  alias ThamaniDawaWeb.TimeFormat

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "CRM tasks")
     |> assign(:members, Crm.list_team_members())
     |> assign(:contacts, Enum.map(Crm.list_contacts(), & &1.contact))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    me = to_string(socket.assigns.current_scope.user.id)

    filters = %{
      "assignee_id" => Map.get(params, "assignee_id", me),
      "status" => Map.get(params, "status", "open")
    }

    socket =
      socket
      |> assign(:filters, filters)
      |> load_tasks()

    socket =
      if socket.assigns.live_action == :new do
        task = %Task{assignee_id: socket.assigns.current_scope.user.id}
        assign(socket, :form, to_form(Crm.change_task(task)))
      else
        socket
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["assignee_id", "status"] do
    {:noreply, push_patch(socket, to: path(Map.put(socket.assigns.filters, field, value)))}
  end

  def handle_event("toggle_task", %{"id" => id}, socket) do
    task = Crm.get_task!(id)
    if task.status == :open, do: Crm.complete_task(task), else: Crm.reopen_task(task)
    {:noreply, load_tasks(socket)}
  end

  def handle_event("validate", %{"task" => params}, socket) do
    changeset = %Task{} |> Crm.change_task(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, :form, to_form(changeset))}
  end

  def handle_event("save", %{"task" => params}, socket) do
    case Crm.create_task(params, socket.assigns.current_scope.user) do
      {:ok, _task} ->
        {:noreply,
         socket
         |> put_flash(:info, "Task added.")
         |> push_patch(to: path(socket.assigns.filters))}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  defp load_tasks(socket) do
    %{"assignee_id" => assignee_id, "status" => status} = socket.assigns.filters
    assign(socket, :tasks, Crm.list_tasks(assignee_id: assignee_id, status: status))
  end

  # Keep empty values in the URL: "" means "anyone" / "any status", which
  # differs from the defaults (me / open).
  defp path(filters), do: ~p"/admin/crm/tasks?#{filters}"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.operator_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/admin/crm/tasks"
      crumb="CRM tasks"
    >
      <.td_list_page title="CRM tasks" subtitle="Follow-ups the team owes, and who is on each.">
        <:actions>
          <.td_button
            id="new-crm-task"
            variant="primary"
            label="Add task"
            glyph="plus"
            patch={~p"/admin/crm/tasks/new?#{@filters}"}
          />
        </:actions>
        <:filters>
          <div class="td-filter-row">
            <.td_filter_menu
              id="crm-tasks"
              field="assignee_id"
              label="Assigned to"
              value={@filters["assignee_id"]}
              options={[{"", "Anyone"} | Enum.map(@members, &{to_string(&1.id), person(&1)})]}
            />
            <.td_filter_menu
              id="crm-tasks"
              field="status"
              label="Status"
              value={@filters["status"]}
              options={[{"", "Any"}, {"open", "Open"}, {"overdue", "Overdue"}, {"done", "Done"}]}
            />
            <span class="td-sub">{number(length(@tasks))} tasks</span>
          </div>
        </:filters>

        <div class="td-list-table">
          <table id="crm-task-list" class="td-rows">
            <thead>
              <tr>
                <th>Task</th>
                <th>Contact</th>
                <th>Assigned to</th>
                <th>Due</th>
                <th>Status</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={task <- @tasks} id={"crm-task-#{task.id}"}>
                <td class="is-wrap">
                  {task.title} <span :if={task.notes} class="td-sub">{task.notes}</span>
                </td>
                <td>
                  <.link
                    :if={task.contact}
                    class="td-link"
                    navigate={~p"/admin/crm/#{task.contact.id}"}
                  >
                    {task.contact.name}
                  </.link>
                  <span :if={!task.contact} class="td-sub">—</span>
                </td>
                <td>{person(task.assignee)}</td>
                <td class="td-sub">{TimeFormat.date(task.due_on)}</td>
                <td><Show.task_badge task={task} /></td>
                <td class="td-row-actions">
                  <.td_button
                    id={"toggle-crm-task-#{task.id}"}
                    label={if(task.status == :open, do: "Mark done", else: "Reopen")}
                    phx-click="toggle_task"
                    phx-value-id={task.id}
                  />
                </td>
              </tr>
              <tr :if={@tasks == []}>
                <td colspan="6" class="td-sub">Nothing here. Change the filters to see more.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </.td_list_page>

      <.td_overlay_form
        :if={@live_action == :new}
        id="crm-task"
        title="Add task"
        submit="Add task"
        on_cancel={JS.patch(path(@filters))}
      >
        <.form for={@form} id="crm-task-form" phx-change="validate" phx-submit="save">
          <.input field={@form[:title]} label="Task" required />
          <.input
            field={@form[:assignee_id]}
            type="select"
            label="Assign to"
            options={member_options(@members)}
          />
          <.input field={@form[:due_on]} type="date" label="Due" />
          <.input
            field={@form[:contact_id]}
            type="select"
            label="About contact"
            prompt="Not about a specific contact"
            options={Enum.map(@contacts, &{&1.name, &1.id})}
          />
          <.input field={@form[:notes]} type="textarea" label="Notes" />
        </.form>
      </.td_overlay_form>
    </Layouts.operator_shell>
    """
  end
end
