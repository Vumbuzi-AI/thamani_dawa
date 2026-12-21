defmodule ThamaniDawa.Partners.ApiRequest do
  @moduledoc "One authenticated Partner API call, logged against the key that made it."
  use Ecto.Schema

  schema "partner_api_requests" do
    belongs_to :credential, ThamaniDawa.Partners.Credential, type: :binary_id
    belongs_to :integration, ThamaniDawa.Partners.Integration, type: :binary_id
    field :mode, Ecto.Enum, values: [:live, :test]
    field :method, :string
    field :path, :string
    field :status, :integer
    field :inserted_at, :utc_datetime
  end
end
