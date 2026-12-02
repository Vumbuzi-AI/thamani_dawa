defmodule ThamaniDawa.Partners.Credential do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_credentials" do
    belongs_to :integration, ThamaniDawa.Partners.Integration, type: :binary_id
    field :secret_hash, :binary, redact: true
    field :revoked_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
