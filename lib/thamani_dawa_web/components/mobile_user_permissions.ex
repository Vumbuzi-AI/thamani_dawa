defmodule ThamaniDawaWeb.MobileUserPermissions do
  @moduledoc """
  Compact permissions display for the mobile user tables: a count in the row,
  and a modal with the full list grouped by area.
  """

  use ThamaniDawaWeb, :html

  alias ThamaniDawa.Authorization.Catalog

  attr :mobile_user, :map, required: true

  @doc "Row button showing how many permissions a user has. Sends `show_permissions`."
  def summary(assigns) do
    assigns = assign(assigns, :count, length(entries(assigns.mobile_user)))

    ~H"""
    <span :if={@count == 0} class="text-sm text-td-ink-3">None</span>
    <button
      :if={@count > 0}
      type="button"
      id={"show-permissions-#{@mobile_user.id}"}
      phx-click="show_permissions"
      phx-value-id={@mobile_user.id}
      aria-haspopup="dialog"
      aria-label={"View #{count_label(@count)} for #{@mobile_user.name}"}
      class="-ml-2 inline-flex cursor-pointer items-center gap-1 whitespace-nowrap rounded-md px-2 py-1 text-sm text-td-ink transition-colors hover:bg-black/5"
    >
      {count_label(@count)} <.icon name="hero-chevron-right" class="size-3.5 opacity-60" />
    </button>
    """
  end

  attr :mobile_user, :map, required: true
  attr :edit_path, :string, required: true

  @doc "Read-only permission list. Sends `close_permissions` when dismissed."
  def details(assigns) do
    entries = entries(assigns.mobile_user)

    assigns =
      assign(assigns, groups: Catalog.grouped(entries), count: length(entries))

    ~H"""
    <.td_modal
      id="mobile-user-permissions-modal"
      show
      title={"#{@mobile_user.name}'s permissions"}
      subtitle={"#{count_label(@count)} in the mobile app"}
      width={440}
      on_cancel={JS.push("close_permissions")}
    >
      <:body>
        <div class="space-y-5">
          <section :for={{group, entries} <- @groups}>
            <h3 class="mb-2 text-xs font-medium text-td-ink-3">{group}</h3>
            <ul class="space-y-2">
              <li
                :for={entry <- entries}
                id={"mobile-user-permission-#{entry.key}"}
                class="flex items-start gap-2 text-sm text-td-ink"
              >
                <.icon name="hero-check" class="mt-0.5 size-4 shrink-0 text-td-accent" />
                {entry.label}
              </li>
            </ul>
          </section>
        </div>
      </:body>
      <:footer>
        <.td_button
          type="button"
          variant="secondary"
          label="Close"
          phx-click={JS.push("close_permissions")}
        />
        <.td_button
          id="edit-mobile-user-permissions"
          variant="primary"
          label="Edit permissions"
          patch={@edit_path}
        />
      </:footer>
    </.td_modal>
    """
  end

  defp entries(mobile_user) do
    mobile_user.capabilities
    |> List.wrap()
    |> Enum.map(&Catalog.normalize/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.map(&Catalog.get/1)
  end

  defp count_label(1), do: "1 permission"
  defp count_label(count), do: "#{number(count)} permissions"
end
