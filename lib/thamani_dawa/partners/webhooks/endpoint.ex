defmodule ThamaniDawa.Partners.Webhooks.Endpoint do
  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Partners.Webhooks

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_webhook_endpoints" do
    belongs_to :integration, ThamaniDawa.Partners.Integration, type: :binary_id
    field :url, :string
    field :secret, ThamaniDawa.Encrypted.Binary, redact: true
    field :event_types, {:array, :string}
    field :active, :boolean, default: true
    field :disabled_reason, :string
    timestamps(type: :utc_datetime)
  end

  def changeset(endpoint, attrs) do
    endpoint
    |> cast(attrs, [:url, :event_types])
    |> update_change(:url, &String.trim/1)
    |> update_change(:event_types, &Enum.uniq/1)
    |> validate_required([:url, :event_types])
    |> validate_length(:url, max: 2048)
    |> validate_length(:event_types, min: 1)
    |> validate_subset(:event_types, Webhooks.event_types())
    |> validate_change(:url, fn :url, url ->
      case Webhooks.validate_url(url) do
        :ok -> []
        {:error, message} -> [url: message]
      end
    end)
  end
end
