defmodule ThamaniDawa.OAuth.AuthorizationCode do
  @moduledoc "A one-time authorization code, stored as a hash."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "oauth_authorization_codes" do
    field :code_hash, :binary
    belongs_to :client, ThamaniDawa.OAuth.Client
    belongs_to :user, ThamaniDawa.Accounts.User, type: :id
    belongs_to :integration, ThamaniDawa.Partners.Integration
    field :redirect_uri, :string
    field :code_challenge, :string
    field :resource, :string
    field :grants, {:array, :string}
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime
    field :family_id, :binary_id
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
