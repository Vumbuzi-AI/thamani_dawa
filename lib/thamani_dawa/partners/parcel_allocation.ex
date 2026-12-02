defmodule ThamaniDawa.Partners.ParcelAllocation do
  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.Partners.Shipment
  alias ThamaniDawa.Repo

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_parcel_allocations" do
    belongs_to :shipment, Shipment, type: :binary_id
    belongs_to :shipper, ThamaniDawa.Distributor.Shipper
    field :external_parcel_id, :string
    field :requested_sscc, :string
    field :sscc, :string
    field :state, :string, default: "queued"
    field :reason, :string
    timestamps(type: :utc_datetime)
  end

  def for_shipment(shipment_id) do
    Repo.all(from p in __MODULE__, where: p.shipment_id == ^shipment_id, order_by: p.shipper_id)
  end

  def public(parcel) do
    %{
      "external_parcel_id" => parcel.external_parcel_id,
      "sscc" => parcel.sscc,
      "state" => parcel.state,
      "reason" => parcel.reason
    }
  end
end
