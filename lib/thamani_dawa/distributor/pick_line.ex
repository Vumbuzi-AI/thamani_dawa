defmodule ThamaniDawa.Distributor.PickLine do
  @moduledoc """
  One line of a shipment's optional pick list: what the packer should pack.

    * `gtin` + `quantity` are required.
    * `batch` narrows the line to one batch; blank means any batch.
    * `shipper_number` places the units in a particular shipper (matched
      against the shipper's `sequence`, i.e. "Shipper 2"); blank means any
      shipper.

  `ThamaniDawa.Distributor.pick_list_check/1` compares the packed units
  with these lines, and `validate_shipment/1` refuses submission and
  approval until they match.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  embedded_schema do
    field :gtin, :string
    field :batch, :string
    field :quantity, :integer
    field :shipper_number, :integer
    field :product_name, :string
  end

  def changeset(line, attrs) do
    line
    |> cast(attrs, [:gtin, :batch, :quantity, :shipper_number, :product_name])
    |> update_change(:gtin, &normalize_gtin/1)
    |> update_change(:batch, &blank_to_nil/1)
    |> update_change(:product_name, &blank_to_nil/1)
    |> validate_required([:gtin], message: "Enter a GTIN")
    |> validate_required([:quantity], message: "Enter a quantity")
    |> validate_format(:gtin, ~r/^\d{14}$/, message: "must be an 8–14 digit GTIN")
    |> validate_number(:quantity, greater_than: 0, less_than_or_equal_to: 1_000_000)
    |> validate_number(:shipper_number, greater_than: 0, less_than_or_equal_to: 10_000)
    |> validate_length(:batch, max: 20)
  end

  defp normalize_gtin(value) when is_binary(value) do
    value = String.trim(value)

    if value =~ ~r/^\d{8,14}$/,
      do: String.pad_leading(value, 14, "0"),
      else: value
  end

  defp normalize_gtin(value), do: value

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value
end
