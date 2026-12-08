defmodule ThamaniDawa.Distributor.UploadLine do
  @moduledoc """
  One GTIN and batch packed in an uploaded shipper SSCC, with its serials.
  `uploaded_at` is set once GS1 holds the GTIN and batch in the shipper;
  `uploaded_serials` are the serials GS1 has already recorded.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "distributor_upload_lines" do
    field :gtin, :string
    field :batch, :string
    field :production_date, :date
    field :expiry_date, :date
    field :serials, {:array, :string}, default: []
    field :uploaded_serials, {:array, :string}, default: []
    field :uploaded_at, :utc_datetime

    belongs_to :shipper, ThamaniDawa.Distributor.UploadShipper

    timestamps(type: :utc_datetime)
  end

  def changeset(line, attrs) do
    line
    |> cast(attrs, [:gtin, :batch, :production_date, :expiry_date])
    |> update_change(:gtin, &String.trim/1)
    |> update_change(:batch, &String.trim/1)
    |> validate_required([:gtin, :batch, :production_date, :expiry_date])
    |> validate_format(:gtin, ~r/\A(\d{8}|\d{12}|\d{13}|\d{14})\z/,
      message: "must be an 8, 12, 13 or 14-digit GTIN"
    )
    |> validate_format(:batch, ~r/\A[A-Za-z0-9\-\/\.]{1,20}\z/,
      message: "must be 1–20 letters, numbers, dashes, slashes or dots"
    )
    |> validate_dates()
    |> unique_constraint([:shipper_id, :gtin, :batch],
      message: "this GTIN and batch is already in the shipper"
    )
  end

  defp validate_dates(changeset) do
    production = get_field(changeset, :production_date)
    expiry = get_field(changeset, :expiry_date)

    if production && expiry && Date.compare(expiry, production) != :gt,
      do: add_error(changeset, :expiry_date, "must be after the production date"),
      else: changeset
  end
end
