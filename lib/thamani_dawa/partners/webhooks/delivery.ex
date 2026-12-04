defmodule ThamaniDawa.Partners.Webhooks.Delivery do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}

  @states ~w(pending delivered failed)

  schema "partner_webhook_deliveries" do
    belongs_to :endpoint, ThamaniDawa.Partners.Webhooks.Endpoint, type: :binary_id
    field :event_id, Ecto.UUID
    field :event_type, :string
    field :payload, :map
    field :state, :string, default: "pending"
    field :attempts, :integer, default: 0
    field :last_status, :integer
    field :last_error, :string
    field :delivered_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def states, do: @states
end
