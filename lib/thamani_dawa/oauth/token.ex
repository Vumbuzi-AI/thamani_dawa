defmodule ThamaniDawa.OAuth.Token do
  @moduledoc """
  An access or refresh token, stored as a hash. Tokens issued from one
  authorization share a `family_id`, so reuse of a rotated refresh token can
  revoke the whole family.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "oauth_tokens" do
    field :kind, Ecto.Enum, values: [:access, :refresh]
    field :token_hash, :binary
    field :family_id, :binary_id
    belongs_to :client, ThamaniDawa.OAuth.Client
    belongs_to :user, ThamaniDawa.Accounts.User, type: :id
    belongs_to :integration, ThamaniDawa.Partners.Integration
    field :resource, :string
    field :grants, {:array, :string}
    field :expires_at, :utc_datetime
    field :used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
