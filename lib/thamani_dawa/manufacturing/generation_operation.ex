defmodule ThamaniDawa.Manufacturing.GenerationOperation do
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending allocating needs_attention completed failed)
  @allocation_statuses ~w(pending allocating needs_attention completed failed not_required)
  @modes ~w(serials_only together shipper_only)

  schema "manufacturer_generation_operations" do
    field :operation_key, Ecto.UUID
    field :serial_quantity, :integer
    field :sscc_quantity, :integer, default: 0
    field :status, :string, default: "pending"
    field :serial_allocation_status, :string, default: "pending"
    field :sscc_allocation_status, :string, default: "pending"
    field :serial_request_payload, :map
    field :serial_response, :map
    field :create_shippers, :boolean, default: false
    field :shipper_quantity, :integer
    field :shipper_index, :integer, default: 0
    field :sscc_request_payload, :map
    field :sscc_attempted_at, :utc_datetime
    field :reconciliation_note, :string
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :serials_allocated_at, :utc_datetime
    field :mode, :string
    field :request_status, :string
    field :last_error, :string
    field :last_error_reason, :string
    field :reconciled_at, :utc_datetime
    field :next_retry_at, :utc_datetime
    field :serials_confirmed_count, :integer, default: 0
    field :shippers_confirmed_count, :integer, default: 0
    field :generation_request_count, :integer, default: 0

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :product, ThamaniDawa.Manufacturing.Product, foreign_key: :manufacturer_product_id
    belongs_to :batch, ThamaniDawa.Manufacturing.Batch, foreign_key: :manufacturer_batch_id

    timestamps(type: :utc_datetime)
  end

  def changeset(operation, attrs) do
    operation
    |> cast(attrs, [
      :operation_key,
      :serial_quantity,
      :sscc_quantity,
      :status,
      :serial_allocation_status,
      :sscc_allocation_status,
      :serial_request_payload,
      :serial_response,
      :create_shippers,
      :shipper_quantity,
      :shipper_index,
      :sscc_request_payload,
      :sscc_attempted_at,
      :reconciliation_note,
      :started_at,
      :completed_at,
      :serials_allocated_at,
      :mode,
      :request_status,
      :last_error,
      :last_error_reason,
      :reconciled_at,
      :next_retry_at,
      :serials_confirmed_count,
      :shippers_confirmed_count,
      :generation_request_count
    ])
    |> validate_required([:operation_key, :serial_quantity, :status, :serial_allocation_status])
    |> validate_number(:serial_quantity, greater_than: 0)
    |> validate_number(:sscc_quantity, greater_than_or_equal_to: 0)
    |> validate_number(:shipper_index, greater_than_or_equal_to: 0)
    |> validate_change(:shipper_quantity, fn :shipper_quantity, value ->
      if is_nil(value) or (is_integer(value) and value > 0),
        do: [],
        else: [shipper_quantity: "must be positive"]
    end)
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:serial_allocation_status, @allocation_statuses)
    |> validate_inclusion(:sscc_allocation_status, @allocation_statuses)
    |> validate_inclusion(:mode, @modes)
    |> unique_constraint(:operation_key)
  end
end
