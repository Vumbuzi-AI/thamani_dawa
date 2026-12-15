defmodule ThamaniDawa.Manufacturing.ShipperSscc do
  use Ecto.Schema
  import Ecto.Changeset

  schema "manufacturer_shipper_ssccs" do
    field :code, :string
    field :from_gln, :string
    field :from_company_name, :string
    field :from_address, :string
    field :to_gln, :string
    field :to_company_name, :string
    field :to_address, :string
    field :to_city, :string
    field :to_country, :string
    field :to_contact_name, :string
    field :to_contact_phone, :string
    field :gtin, :string
    field :batch, :string
    field :production_date, :date
    field :expiry_date, :date
    field :count_of_trade_items, :integer
    field :order_number, :string
    field :packed_serials, {:array, :string}, default: []
    field :status, :string, default: "available"
    field :blocked_reason, :string
    field :allocated_at, :utc_datetime
    field :assigned_at, :utc_datetime
    field :label_prepared_at, :utc_datetime
    field :label_print_requested_at, :utc_datetime
    field :verified_at, :utc_datetime
    field :label_confirmed_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :packed_at, :utc_datetime
    field :packed_by_id, :id
    field :trackiq_status, :string, default: "not_started"
    field :shipper_index, :integer
    field :shipped_at, :utc_datetime

    belongs_to :shipment, ThamaniDawa.Manufacturing.Shipment,
      foreign_key: :manufacturer_shipment_id

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :batch_record, ThamaniDawa.Manufacturing.Batch, foreign_key: :manufacturer_batch_id

    belongs_to :generation_operation, ThamaniDawa.Manufacturing.GenerationOperation,
      foreign_key: :generation_operation_id

    belongs_to :pallet, ThamaniDawa.Manufacturing.Pallet, foreign_key: :manufacturer_pallet_id

    has_many :serials, ThamaniDawa.Manufacturing.Serial,
      foreign_key: :manufacturer_shipper_sscc_id

    has_many :sscc_batches, ThamaniDawa.Manufacturing.SsccBatch,
      foreign_key: :manufacturer_shipper_sscc_id

    has_many :batches, through: [:sscc_batches, :batch]

    has_many :aggregation_session_items, ThamaniDawa.Manufacturing.AggregationSessionItem,
      foreign_key: :manufacturer_shipper_sscc_id

    timestamps(type: :utc_datetime)
  end

  @fields [
    :code,
    :manufacturer_batch_id,
    :generation_operation_id,
    :shipper_index,
    :from_gln,
    :from_company_name,
    :from_address,
    :to_gln,
    :to_company_name,
    :to_address,
    :to_city,
    :to_country,
    :to_contact_name,
    :to_contact_phone,
    :gtin,
    :batch,
    :production_date,
    :expiry_date,
    :count_of_trade_items,
    :packed_serials,
    :order_number,
    :manufacturer_pallet_id,
    :status,
    :allocated_at,
    :assigned_at,
    :label_prepared_at,
    :label_print_requested_at,
    :verified_at,
    :completed_at,
    :trackiq_status
  ]

  @doc false
  def changeset(shipper_sscc, attrs) do
    shipper_sscc
    |> cast(attrs, @fields)
    |> update_change(:code, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
    |> validate_required([:code])
    |> validate_inclusion(
      :status,
      ~w(available awaiting_verification awaiting_packing completed in_transit blocked)
    )
    |> validate_inclusion(
      :trackiq_status,
      ~w(not_started pending submitted acknowledged accepted rejected blocked)
    )
    |> unique_constraint(:code)
  end
end
