defmodule ThamaniDawa.OAuth.Client do
  @moduledoc "A dynamically registered OAuth client (RFC 7591). Public: PKCE, no secret."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "oauth_clients" do
    field :client_id, :string
    field :client_name, :string
    field :redirect_uris, {:array, :string}
    timestamps(type: :utc_datetime)
  end
end
