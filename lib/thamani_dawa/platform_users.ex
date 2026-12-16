defmodule ThamaniDawa.PlatformUsers do
  @moduledoc """
  Cross-organization user directory for platform operators
  (`ThamaniDawa.Accounts.Scope.platform_operator?/1`): every registered user,
  with simple usage figures. Authorization stays at the web boundary.
  """

  import Ecto.Query

  alias ThamaniDawa.Accounts.{User, UserLoginSession, UserToken}
  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  @page_size 25
  @usage_window_days 30

  def usage_window_days, do: @usage_window_days

  # Seed/demo accounts (`:seed_account_emails`) are left out everywhere here.
  defp real_users do
    seeds =
      :thamani_dawa
      |> Application.get_env(:seed_account_emails, [])
      |> Enum.map(&String.downcase/1)

    from u in User, as: :user, where: fragment("lower(?)", u.email) not in ^seeds
  end

  @doc "Headline counts for the top of the users page."
  def overview do
    since = window_start()

    %{
      total_users: Repo.aggregate(real_users(), :count),
      active_users: Repo.aggregate(where(real_users(), [user: u], u.is_active), :count),
      signed_in_recently:
        Repo.one(
          from [user: u] in real_users(),
            join: s in UserLoginSession,
            on: s.user_id == u.id,
            where: s.logged_in_at >= ^since,
            select: count(u.id, :distinct)
        ),
      new_users: Repo.aggregate(where(real_users(), [user: u], u.inserted_at >= ^since), :count)
    }
  end

  @doc "Organizations that have at least one user, for the filter menu."
  def list_organizations do
    Repo.all(
      from o in Organization,
        join: u in subquery(real_users()),
        on: u.organization_id == o.id,
        distinct: true,
        order_by: [asc: o.name],
        select: {o.id, o.name}
    )
  end

  @doc """
  Paginated users with usage. Options: `search` (name, email or organization),
  `organization_id`, `status` (`"active"` | `"inactive"`), `page`.

  Each entry is `%{user:, organization:, logins:, actions:, last_seen_at:}`,
  where `logins` and `actions` cover the last #{@usage_window_days} days.
  """
  def list_users(opts \\ []) do
    page = max(opts[:page] || 1, 1)
    since = window_start()

    logins =
      from s in UserLoginSession,
        where: s.logged_in_at >= ^since,
        group_by: s.user_id,
        select: %{user_id: s.user_id, count: count(s.id)}

    actions =
      from a in AuditLog,
        where: a.inserted_at >= ^since and not is_nil(a.user_id),
        group_by: a.user_id,
        select: %{user_id: a.user_id, count: count(a.id)}

    seen =
      from t in UserToken,
        where: t.context in ["session", "remember"],
        group_by: t.user_id,
        select: %{user_id: t.user_id, at: max(t.last_used_at)}

    base =
      from([user: u] in real_users(), left_join: o in assoc(u, :organization), as: :org)
      |> filter_search(opts[:search])
      |> filter_organization(opts[:organization_id])
      |> filter_status(opts[:status])

    total = Repo.aggregate(base, :count)
    total_pages = max(div(total + @page_size - 1, @page_size), 1)

    entries =
      from([user: u, org: o] in base,
        left_join: l in subquery(logins),
        on: l.user_id == u.id,
        left_join: a in subquery(actions),
        on: a.user_id == u.id,
        left_join: s in subquery(seen),
        on: s.user_id == u.id,
        order_by: [desc_nulls_last: coalesce(s.at, u.last_logged_in_at), asc: u.id],
        limit: @page_size,
        offset: ^((page - 1) * @page_size),
        select: %{
          user: u,
          organization: o,
          logins: coalesce(l.count, 0),
          actions: coalesce(a.count, 0),
          last_seen_at: coalesce(s.at, u.last_logged_in_at)
        }
      )
      |> Repo.all()

    %{
      entries: entries,
      page_number: page,
      page_size: @page_size,
      total_pages: total_pages,
      total_entries: total
    }
  end

  defp filter_search(query, search) when search in [nil, ""], do: query

  defp filter_search(query, search) do
    pattern = "%" <> escape_like(String.trim(search)) <> "%"

    where(
      query,
      [user: u, org: o],
      ilike(u.name, ^pattern) or ilike(u.email, ^pattern) or ilike(o.name, ^pattern)
    )
  end

  defp filter_organization(query, id) when id in [nil, ""], do: query

  defp filter_organization(query, id) do
    case Integer.parse(to_string(id)) do
      {id, ""} -> where(query, [user: u], u.organization_id == ^id)
      _ -> query
    end
  end

  defp filter_status(query, "active"), do: where(query, [user: u], u.is_active)
  defp filter_status(query, "inactive"), do: where(query, [user: u], not u.is_active)
  defp filter_status(query, _status), do: query

  defp escape_like(text), do: String.replace(text, ~w(\\ % _), &("\\" <> &1))

  defp window_start do
    DateTime.utc_now() |> DateTime.add(-@usage_window_days * 86_400, :second)
  end
end
