defmodule ThamaniDawa.Manufacturing.BulkPackRun do
  @moduledoc """
  One "pack in groups of N" request for a batch. `ThamaniDawa.Manufacturing.BulkPack`
  packs the batch's unpacked serials, in serial order, into shippers of
  `group_size` (the last one holds the balance), one GS1 shipper SSCC at a time.
  """

  use Ecto.Schema

  @statuses ~w(running completed failed cancelled)

  schema "manufacturer_bulk_pack_runs" do
    field :organization_id, :id
    field :manufacturer_batch_id, :id
    field :requested_by_id, :id
    field :group_size, :integer
    field :status, :string, default: "running"
    field :total_serials, :integer, default: 0
    field :shippers_created, :integer, default: 0
    field :serials_packed, :integer, default: 0
    field :shipper_attrs, :map, default: %{}
    field :site_gln, :string
    field :last_error, :string
    field :finished_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  @doc "Shippers this run will create in total: full groups plus one for any balance."
  def expected_shippers(%__MODULE__{total_serials: total, group_size: size})
      when is_integer(size) and size > 0,
      do: div(total + size - 1, size)

  def expected_shippers(_run), do: 0
end
