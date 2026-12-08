defmodule ThamaniDawa.Distributor.UploadParties do
  @moduledoc """
  The from/to party fields an uploaded pallet or loose shipper SSCC carries,
  shaped as GS1 Data Upload's `from` and `to` objects.
  """

  import Ecto.Changeset

  @fields ~w(from_gln from_company_name from_address from_po_box
             to_gln to_company_name to_address to_po_box)a
  @required ~w(from_gln from_company_name from_address to_gln to_company_name to_address)a

  def fields, do: @fields

  @doc "Casts and requires the parties; GLNs must be 13 digits."
  def cast_required(changeset, attrs) do
    changeset
    |> cast(attrs, @fields)
    |> validate_required(@required)
    |> validate_format(:from_gln, ~r/\A\d{13}\z/, message: "must be a 13-digit GLN")
    |> validate_format(:to_gln, ~r/\A\d{13}\z/, message: "must be a 13-digit GLN")
  end

  @doc "The `from` and `to` objects GS1 expects."
  def payload(record) do
    %{
      "from" => party(record, "from"),
      "to" => party(record, "to")
    }
  end

  defp party(record, side) do
    for field <- ~w(gln company_name address po_box), into: %{} do
      {field, Map.get(record, String.to_existing_atom("#{side}_#{field}")) || ""}
    end
  end
end
