defmodule ThamaniDawa.Crm do
  @moduledoc """
  The GS1 team's CRM: contacts they talk to, the meetings and calls they
  log, and follow-up tasks assigned to team members.

  The team is every active user in an organization that holds a platform
  operator account (`:platform_operator_emails`, e.g. gs1@gs1kenya.org).
  Authorization stays at the web boundary (`Scope.crm_access?/1`).
  """

  import Ecto.Query

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Crm.{Activity, Contact, Task}
  alias ThamaniDawa.Repo

  ## Team

  @doc "Organization ids whose staff form the CRM team."
  def team_organization_ids do
    emails =
      :thamani_dawa
      |> Application.get_env(:platform_operator_emails, [])
      |> Enum.map(&String.downcase/1)

    Repo.all(
      from u in User,
        where: fragment("lower(?)", u.email) in ^emails and not is_nil(u.organization_id),
        distinct: true,
        select: u.organization_id
    )
  end

  @doc "Whether the user is on the CRM team (an operator, or staff of an operator's organization)."
  def team_member?(%User{is_active: true} = user) do
    User.platform_operator?(user) or
      (not is_nil(user.organization_id) and user.organization_id in team_organization_ids())
  end

  def team_member?(_user), do: false

  @doc "Active team members, for the assignee and owner pickers."
  def list_team_members do
    org_ids = team_organization_ids()

    Repo.all(
      from u in User,
        where: u.is_active and u.organization_id in ^org_ids,
        order_by: [asc: fragment("coalesce(?, ?)", u.name, u.email)]
    )
  end

  defp team_member_id?(nil), do: false

  defp team_member_id?(id) do
    org_ids = team_organization_ids()

    Repo.exists?(
      from u in User, where: u.id == ^id and u.is_active and u.organization_id in ^org_ids
    )
  end

  ## Contacts

  @doc """
  Contacts with their open-task count, next due date and last activity.
  Options: `search`, `kind`, `stage`, `payment_status`, `owner_id`.
  """
  def list_contacts(opts \\ []) do
    open_tasks =
      from t in Task,
        where: t.status == :open,
        group_by: t.contact_id,
        select: %{contact_id: t.contact_id, count: count(t.id), next_due: min(t.due_on)}

    last_activity =
      from a in Activity,
        group_by: a.contact_id,
        select: %{contact_id: a.contact_id, at: max(a.occurred_at)}

    from(c in Contact,
      as: :contact,
      left_join: t in subquery(open_tasks),
      on: t.contact_id == c.id,
      left_join: a in subquery(last_activity),
      on: a.contact_id == c.id,
      preload: [:owner, :organization],
      order_by: [desc: coalesce(a.at, c.inserted_at)],
      select: %{
        contact: c,
        open_tasks: coalesce(t.count, 0),
        next_due: t.next_due,
        last_activity_at: a.at
      }
    )
    |> filter_contact_search(opts[:search])
    |> filter_enum(:kind, opts[:kind], Contact.kinds())
    |> filter_enum(:stage, opts[:stage], Contact.stages())
    |> filter_enum(:payment_status, opts[:payment_status], Contact.payment_statuses())
    |> filter_owner(opts[:owner_id])
    |> Repo.all()
  end

  defp filter_contact_search(query, s) when s in [nil, ""], do: query

  defp filter_contact_search(query, search) do
    pattern = "%" <> escape_like(String.trim(search)) <> "%"

    where(
      query,
      [contact: c],
      ilike(c.name, ^pattern) or ilike(c.company, ^pattern) or ilike(c.email, ^pattern) or
        ilike(c.phone, ^pattern)
    )
  end

  defp filter_enum(query, _field, value, _allowed) when value in [nil, ""], do: query

  defp filter_enum(query, field, value, allowed) do
    case Enum.find(allowed, &(to_string(&1) == value)) do
      nil -> query
      atom -> where(query, [contact: c], field(c, ^field) == ^atom)
    end
  end

  defp filter_owner(query, id) when id in [nil, ""], do: query

  defp filter_owner(query, id) do
    case Integer.parse(to_string(id)) do
      {id, ""} -> where(query, [contact: c], c.owner_id == ^id)
      _ -> query
    end
  end

  @doc "Counts for the top of the CRM page."
  def overview do
    today = Date.utc_today()

    %{
      contacts: Repo.aggregate(Contact, :count),
      customers: Repo.aggregate(from(c in Contact, where: c.stage == :customer), :count),
      paying:
        Repo.aggregate(
          from(c in Contact, where: c.payment_status in [:partially_paid, :paid]),
          :count
        ),
      open_tasks: Repo.aggregate(from(t in Task, where: t.status == :open), :count),
      overdue_tasks:
        Repo.aggregate(
          from(t in Task, where: t.status == :open and t.due_on < ^today),
          :count
        )
    }
  end

  def get_contact!(id) do
    activities = from a in Activity, order_by: [desc: a.occurred_at, desc: a.id]
    tasks = from t in Task, order_by: [asc: t.status, asc_nulls_last: t.due_on, asc: t.id]

    Contact
    |> Repo.get!(id)
    |> Repo.preload([
      :owner,
      :organization,
      activities: {activities, :author},
      tasks: {tasks, :assignee}
    ])
  end

  def change_contact(%Contact{} = contact, attrs \\ %{}), do: Contact.changeset(contact, attrs)

  def create_contact(attrs, %User{} = actor) do
    %Contact{created_by_id: actor.id}
    |> Contact.changeset(attrs)
    |> validate_owner()
    |> Repo.insert()
  end

  def update_contact(%Contact{} = contact, attrs) do
    contact
    |> Contact.changeset(attrs)
    |> validate_owner()
    |> Repo.update()
  end

  def delete_contact(%Contact{} = contact), do: Repo.delete(contact)

  defp validate_owner(changeset) do
    Ecto.Changeset.validate_change(changeset, :owner_id, fn :owner_id, id ->
      if team_member_id?(id), do: [], else: [owner_id: "must be on the GS1 team"]
    end)
  end

  ## Activities

  def change_activity(attrs \\ %{}) do
    Activity.changeset(%Activity{occurred_at: DateTime.utc_now(:second)}, attrs)
  end

  def log_activity(%Contact{} = contact, attrs, %User{} = actor) do
    %Activity{contact_id: contact.id, author_id: actor.id}
    |> Activity.changeset(attrs)
    |> Repo.insert()
  end

  def delete_activity(%Contact{} = contact, id) do
    case Repo.get_by(Activity, id: id, contact_id: contact.id) do
      nil -> {:error, :not_found}
      activity -> Repo.delete(activity)
    end
  end

  ## Tasks

  @doc """
  Tasks with contact and assignee. Options: `assignee_id`, `status`
  (`"open"`, `"done"`, `"overdue"`), `contact_id`.
  """
  def list_tasks(opts \\ []) do
    today = Date.utc_today()

    from(t in Task,
      as: :task,
      preload: [:assignee, :contact],
      order_by: [asc: t.status, asc_nulls_last: t.due_on, desc: t.inserted_at]
    )
    |> then(fn query ->
      case opts[:status] do
        "open" -> where(query, [task: t], t.status == :open)
        "done" -> where(query, [task: t], t.status == :done)
        "overdue" -> where(query, [task: t], t.status == :open and t.due_on < ^today)
        _ -> query
      end
    end)
    |> then(fn query ->
      case opts[:assignee_id] && Integer.parse(to_string(opts[:assignee_id])) do
        {id, ""} -> where(query, [task: t], t.assignee_id == ^id)
        _ -> query
      end
    end)
    |> Repo.all()
  end

  def change_task(%Task{} = task, attrs \\ %{}), do: Task.changeset(task, attrs)

  def create_task(attrs, %User{} = actor) do
    %Task{created_by_id: actor.id}
    |> Task.changeset(attrs)
    |> validate_assignee()
    |> Repo.insert()
  end

  def update_task(%Task{} = task, attrs) do
    task
    |> Task.changeset(attrs)
    |> validate_assignee()
    |> Repo.update()
  end

  def get_task!(id), do: Repo.get!(Task, id)

  def complete_task(%Task{} = task) do
    task
    |> Ecto.Changeset.change(status: :done, completed_at: DateTime.utc_now(:second))
    |> Repo.update()
  end

  def reopen_task(%Task{} = task) do
    task
    |> Ecto.Changeset.change(status: :open, completed_at: nil)
    |> Repo.update()
  end

  def delete_task(%Task{} = task), do: Repo.delete(task)

  defp validate_assignee(changeset) do
    Ecto.Changeset.validate_change(changeset, :assignee_id, fn :assignee_id, id ->
      if team_member_id?(id), do: [], else: [assignee_id: "must be on the GS1 team"]
    end)
  end

  defp escape_like(text), do: String.replace(text, ~w(\\ % _), &("\\" <> &1))
end
