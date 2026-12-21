defmodule ThamaniDawa.Partners.Webhooks.Endpoint do
  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawa.Partners.Webhooks.Catalog

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_webhook_endpoints" do
    belongs_to :integration, ThamaniDawa.Partners.Integration, type: :binary_id
    field :url, :string
    field :secret, ThamaniDawa.Encrypted.Binary, redact: true
    field :previous_secret, ThamaniDawa.Encrypted.Binary, redact: true
    field :previous_secret_expires_at, :utc_datetime
    field :event_types, {:array, :string}
    field :active, :boolean, default: true
    field :disabled_reason, :string
    timestamps(type: :utc_datetime)
  end

  def changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [:url, :event_types, :active])
    |> validate_endpoint()
  end

  def update_changeset(endpoint, attrs) do
    changeset = cast(endpoint, attrs, [:url, :event_types, :active])

    changeset =
      if get_change(changeset, :active) == true,
        do: put_change(changeset, :disabled_reason, nil),
        else: changeset

    validate_endpoint(changeset)
  end

  # "*" already covers every event, so nothing is stored beside it.
  defp normalize_event_types(types) do
    types = Enum.uniq(types)
    if Catalog.all() in types, do: [Catalog.all()], else: types
  end

  @doc "True when the endpoint receives every event, including ones added later."
  def all_events?(%__MODULE__{event_types: types}), do: Catalog.all() in (types || [])

  defp validate_endpoint(changeset) do
    changeset
    |> update_change(:url, &String.trim/1)
    |> update_change(:event_types, &normalize_event_types/1)
    |> validate_required([:url, :event_types])
    |> validate_length(:url, max: 2048)
    |> validate_length(:event_types, min: 1)
    |> validate_subset(:event_types, Catalog.subscribable())
    |> validate_change(:url, fn :url, url ->
      case Webhooks.validate_url(url) do
        :ok -> []
        {:error, message} -> [url: message]
      end
    end)
  end
end
