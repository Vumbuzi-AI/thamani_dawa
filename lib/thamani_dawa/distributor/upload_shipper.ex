defmodule ThamaniDawa.Distributor.UploadShipper do
  @moduledoc """
  A shipper (case) SSCC a distributor already holds, with the GTINs, batches
  and serials packed in it. On a pallet it uses the pallet's parties;
  otherwise it carries its own.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Distributor.UploadParties

  schema "distributor_upload_shippers" do
    field :sscc, :string
    for field <- UploadParties.fields(), do: field(field, :string)
    field :uploaded_at, :utc_datetime

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :pallet, ThamaniDawa.Distributor.UploadPallet
    has_many :lines, ThamaniDawa.Distributor.UploadLine, foreign_key: :shipper_id

    timestamps(type: :utc_datetime)
  end

  @doc "A shipper on a pallet: only its SSCC."
  def changeset(shipper, attrs, pallet?: true) do
    shipper
    |> cast(attrs, [:sscc])
    |> validate_sscc()
  end

  def changeset(shipper, attrs, pallet?: false) do
    shipper
    |> cast(attrs, [:sscc])
    |> validate_sscc()
    |> UploadParties.cast_required(attrs)
  end

  defp validate_sscc(changeset) do
    changeset
    |> update_change(:sscc, &String.trim/1)
    |> validate_required([:sscc])
    |> validate_change(:sscc, fn :sscc, sscc ->
      if ThamaniDawa.GS1.Sscc.valid?(sscc), do: [], else: [sscc: "must be a valid 18-digit SSCC"]
    end)
    |> unique_constraint([:organization_id, :sscc], message: "has already been added")
  end
end
