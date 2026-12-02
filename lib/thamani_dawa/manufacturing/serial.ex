defmodule ThamaniDawa.Manufacturing.Serial do
  use Ecto.Schema
  import Ecto.Changeset

  schema "manufacturer_serials" do
    field :serial, :string
    field :status, :string, default: "available"
    field :commissioned_at, :utc_datetime

    belongs_to :organization, ThamaniDawa.Organizations.Organization

    belongs_to :declaration, ThamaniDawa.Manufacturing.SerialDeclaration,
      foreign_key: :manufacturer_serial_declaration_id

    belongs_to :product, ThamaniDawa.Manufacturing.Product, foreign_key: :manufacturer_product_id
    belongs_to :batch, ThamaniDawa.Manufacturing.Batch, foreign_key: :manufacturer_batch_id

    belongs_to :shipper_sscc, ThamaniDawa.Manufacturing.ShipperSscc,
      foreign_key: :manufacturer_shipper_sscc_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(serial, attrs) do
    serial
    |> cast(attrs, [:serial, :manufacturer_shipper_sscc_id])
    |> update_change(:serial, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
    |> validate_required([:serial])
    |> unique_constraint([:manufacturer_product_id, :serial])
  end
end
