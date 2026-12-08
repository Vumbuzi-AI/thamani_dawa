defmodule ThamaniDawa.Distributor.UploadPallet do
  @moduledoc """
  A pallet SSCC a distributor already holds, declared for GS1 Data Upload.
  Its shipper SSCCs share its from/to parties. GS1 records the pallet when
  its first shipper is uploaded.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Distributor.UploadParties

  schema "distributor_upload_pallets" do
    field :sscc, :string
    for field <- UploadParties.fields(), do: field(field, :string)

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    has_many :shippers, ThamaniDawa.Distributor.UploadShipper, foreign_key: :pallet_id

    timestamps(type: :utc_datetime)
  end

  def changeset(pallet, attrs) do
    pallet
    |> cast(attrs, [:sscc])
    |> update_change(:sscc, &String.trim/1)
    |> validate_required([:sscc])
    |> validate_change(:sscc, fn :sscc, sscc ->
      if ThamaniDawa.GS1.Sscc.valid?(sscc), do: [], else: [sscc: "must be a valid 18-digit SSCC"]
    end)
    |> UploadParties.cast_required(attrs)
    |> unique_constraint([:organization_id, :sscc], message: "has already been added")
  end
end
