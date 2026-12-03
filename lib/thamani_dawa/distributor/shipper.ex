defmodule ThamaniDawa.Distributor.Shipper do
  @moduledoc """
  A logistics unit inside a shipment. `kind` says how it was packed:

    * `"new_shipper"`: loose units scanned into a new case (break bulk).
      Gets a new SSCC on approval.
    * `"existing_shipper"` / `"existing_pallet"`: a received unit shipped
      with the same contents (`source_logistic_unit_id`). It gets a new
      SSCC on approval and its original SSCC is retired.
    * `"new_pallet"`: shippers of this shipment wrapped onto a new pallet.
      Its children point to it with `parent_shipper_id`; it holds no
      items itself. Gets a new SSCC on approval.

  On approval each shipper's contents are snapshotted: a single
  GTIN/batch/dates combination is recorded, a mixed shipper records none.
  """

  use Ecto.Schema

  schema "distributor_shippers" do
    field :sequence, :integer
    field :name, :string
    field :material_description, :string
    field :sscc, :string
    field :gtin, :string
    field :batch, :string
    field :production_date, :date
    field :expiry_date, :date
    field :product_name, :string
    field :unit_count, :integer
    field :sscc_assigned_at, :utc_datetime
    field :kind, :string, default: "new_shipper"

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :shipment, ThamaniDawa.Distributor.Shipment
    belongs_to :source_logistic_unit, ThamaniDawa.Batches.LogisticUnit
    belongs_to :parent_shipper, __MODULE__
    has_many :children, __MODULE__, foreign_key: :parent_shipper_id
    has_many :items, ThamaniDawa.Distributor.ShipmentItem, preload_order: [asc: :scanned_at]

    timestamps(type: :utc_datetime)
  end

  @kinds ~w(new_shipper existing_shipper existing_pallet new_pallet)

  def kinds, do: @kinds

  @doc "Whether approval must mint a new SSCC for this shipper."
  def needs_new_sscc?(%__MODULE__{kind: kind}), do: kind in @kinds

  def pallet?(%__MODULE__{kind: kind}), do: kind in ["existing_pallet", "new_pallet"]
end
