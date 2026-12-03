defmodule ThamaniDawa.Manufacturing.ShipmentDestinationChange do
  use Ecto.Schema

  schema "manufacturer_shipment_destination_changes" do
    field :from_gln, :string
    field :from_company, :string
    field :to_gln, :string
    field :to_company, :string
    field :reason, :string
    belongs_to :manufacturer_shipment, ThamaniDawa.Manufacturing.Shipment
    belongs_to :changed_by, ThamaniDawa.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
