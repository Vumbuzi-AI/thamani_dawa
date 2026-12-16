defmodule ThamaniDawa.Notifications.Rule do
  use Ecto.Schema
  import Ecto.Changeset

  @triggers ~w(serials_created shipper_packed pallet_built dispatched damaged stock_received shipment_dispatched)
  @groupable ~w(shipper_packed pallet_built)
  @groupings ~w(each together)
  @statuses ~w(draft active paused)
  @email_format ~r/^[^\s]+@[^\s]+\.[a-zA-Z]{2,}$/

  schema "notification_rules" do
    field :trigger, :string
    field :grouping, :string
    field :all_products, :boolean, default: true
    field :product_ids, {:array, :integer}, default: []
    field :recipients, {:array, :string}, default: []
    field :attach_csv, :boolean, default: true
    field :attach_pdf, :boolean, default: false
    field :message, :string
    field :status, :string, default: "draft"

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :created_by, ThamaniDawa.Accounts.User
    belongs_to :updated_by, ThamaniDawa.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def triggers, do: @triggers
  def groupable?(trigger), do: trigger in @groupable

  @doc "Lenient changeset for drafts saved as the user goes."
  def draft_changeset(rule, attrs) do
    rule
    |> cast(attrs, [
      :trigger,
      :grouping,
      :all_products,
      :product_ids,
      :recipients,
      :attach_csv,
      :attach_pdf,
      :message
    ])
    |> validate_required([:trigger])
    |> validate_inclusion(:trigger, @triggers)
    |> normalize_grouping()
    |> require_list_for_serials()
    |> normalize_recipients()
    |> normalize_message()
    |> validate_length(:message, max: 2000)
    |> validate_recipient_formats()
  end

  @doc "Full changeset used when turning a rule on."
  def activate(changeset) do
    changeset
    |> put_change(:status, "active")
    |> validate_activatable()
  end

  def status_changeset(rule, status) do
    rule
    |> change(status: status)
    |> validate_inclusion(:status, @statuses)
  end

  defp validate_activatable(changeset) do
    changeset
    |> validate_recipients_present()
    |> validate_products()
  end

  defp normalize_grouping(changeset) do
    trigger = get_field(changeset, :trigger)

    cond do
      not groupable?(trigger) ->
        put_change(changeset, :grouping, nil)

      get_field(changeset, :grouping) in @groupings ->
        changeset

      true ->
        put_change(changeset, :grouping, "together")
    end
  end

  defp require_list_for_serials(changeset) do
    if get_field(changeset, :trigger) == "serials_created",
      do: put_change(changeset, :attach_csv, true),
      else: changeset
  end

  defp normalize_recipients(changeset) do
    case fetch_change(changeset, :recipients) do
      {:ok, list} when is_list(list) ->
        cleaned =
          list
          |> Enum.map(&(&1 |> to_string() |> String.trim() |> String.downcase()))
          |> Enum.reject(&(&1 == ""))
          |> Enum.uniq()

        put_change(changeset, :recipients, cleaned)

      _ ->
        changeset
    end
  end

  defp normalize_message(changeset) do
    case fetch_change(changeset, :message) do
      {:ok, message} when is_binary(message) ->
        if String.trim(message) == "",
          do: put_change(changeset, :message, nil),
          else: changeset

      _ ->
        changeset
    end
  end

  defp validate_recipient_formats(changeset) do
    validate_change(changeset, :recipients, fn :recipients, list ->
      case Enum.reject(list, &Regex.match?(@email_format, &1)) do
        [] -> []
        bad -> [recipients: "check the spelling of #{Enum.join(bad, ", ")}"]
      end
    end)
  end

  defp validate_recipients_present(changeset) do
    if get_field(changeset, :recipients) in [nil, []],
      do: add_error(changeset, :recipients, "add at least one email address"),
      else: changeset
  end

  defp validate_products(changeset) do
    if get_field(changeset, :all_products) == false and get_field(changeset, :product_ids) == [] do
      add_error(changeset, :product_ids, "pick at least one product")
    else
      changeset
    end
  end
end
