defmodule ThamaniDawa.Manufacturing.GenerationRequest do
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(serials serials_only together shipper shipper_only shipper_pack)
  @statuses ~w(pending sent in_flight completed failed unknown needs_attention reconciling reconciled partial)

  schema "manufacturer_generation_requests" do
    field :kind, :string
    field :status, :string, default: "pending"
    field :request_key, :string
    field :idempotency_key, :string
    field :chunk_index, :integer, default: 0
    field :shipper_index, :integer
    field :serial_count, :integer, default: 0
    field :shipper_count, :integer, default: 0
    field :units_per_shipper, :integer
    field :request_payload, :map
    field :response_payload, :map
    field :reconciliation_payload, :map
    field :allocated_serials, {:array, :string}, default: []
    field :allocated_ssccs, {:array, :string}, default: []
    field :error_message, :string
    field :error_reason, :string
    field :attempt_count, :integer, default: 0
    field :resend_count, :integer, default: 0
    field :local_serial_count_at_send, :integer, default: 0
    field :sent_at, :utc_datetime
    field :last_attempted_at, :utc_datetime
    field :reconciled_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :lock_version, :integer, default: 1

    belongs_to :organization, ThamaniDawa.Organizations.Organization

    belongs_to :generation_operation, ThamaniDawa.Manufacturing.GenerationOperation,
      foreign_key: :manufacturer_generation_operation_id

    belongs_to :batch, ThamaniDawa.Manufacturing.Batch, foreign_key: :manufacturer_batch_id

    belongs_to :product, ThamaniDawa.Manufacturing.Product, foreign_key: :manufacturer_product_id

    timestamps(type: :utc_datetime)
  end

  def changeset(request, attrs) do
    request
    |> cast(attrs, [
      :organization_id,
      :manufacturer_generation_operation_id,
      :manufacturer_batch_id,
      :manufacturer_product_id,
      :kind,
      :status,
      :request_key,
      :idempotency_key,
      :chunk_index,
      :shipper_index,
      :serial_count,
      :shipper_count,
      :units_per_shipper,
      :request_payload,
      :response_payload,
      :reconciliation_payload,
      :allocated_serials,
      :allocated_ssccs,
      :error_message,
      :error_reason,
      :attempt_count,
      :resend_count,
      :local_serial_count_at_send,
      :sent_at,
      :last_attempted_at,
      :reconciled_at,
      :completed_at
    ])
    |> validate_required([
      :organization_id,
      :manufacturer_generation_operation_id,
      :manufacturer_batch_id,
      :manufacturer_product_id,
      :kind,
      :status,
      :request_key,
      :chunk_index
    ])
    |> validate_inclusion(:kind, @kinds)
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:chunk_index, greater_than_or_equal_to: 0)
    |> validate_number(:serial_count, greater_than_or_equal_to: 0)
    |> validate_number(:shipper_count, greater_than_or_equal_to: 0)
    |> validate_number(:attempt_count, greater_than_or_equal_to: 0)
    |> validate_number(:resend_count, greater_than_or_equal_to: 0)
    |> validate_number(:local_serial_count_at_send, greater_than_or_equal_to: 0)
    |> unique_constraint(:request_key, name: :manufacturer_generation_requests_request_key_index)
    |> unique_constraint([:manufacturer_generation_operation_id, :kind, :chunk_index],
      name: :manufacturer_generation_requests_operation_kind_chunk_index
    )
    |> optimistic_lock(:lock_version)
  end

  def kinds, do: @kinds
  def statuses, do: @statuses
end
