defmodule ThamaniDawa.Manufacturing.PalletBoxScan do
  @moduledoc """
  Exclusive claim of one shipper SSCC onto a packer's pallet draft.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "manufacturer_pallet_box_scans" do
    field :claimed_at, :utc_datetime

    belongs_to :box, ThamaniDawa.Manufacturing.PalletBox, foreign_key: :box_id, type: :binary_id
    belongs_to :organization, ThamaniDawa.Organizations.Organization

    belongs_to :shipper_sscc, ThamaniDawa.Manufacturing.ShipperSscc,
      foreign_key: :manufacturer_shipper_sscc_id

    timestamps(type: :utc_datetime)
  end

  def changeset(scan, attrs) do
    scan
    |> cast(attrs, [
      :claimed_at,
      :box_id,
      :organization_id,
      :manufacturer_shipper_sscc_id
    ])
    |> validate_required([
      :claimed_at,
      :box_id,
      :organization_id,
      :manufacturer_shipper_sscc_id
    ])
    |> unique_constraint(:manufacturer_shipper_sscc_id,
      name: :manufacturer_pallet_box_scans_claim_index
    )
  end
end
