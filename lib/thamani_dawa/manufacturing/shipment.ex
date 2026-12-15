defmodule ThamaniDawa.Manufacturing.Shipment do
  use Ecto.Schema
  import Ecto.Changeset

  schema "manufacturer_shipments" do
    field :reference, :string
    field :order_number, :string
    field :status, :string, default: "draft"
    field :origin_gln, :string
    field :origin_company, :string
    field :origin_address, :string
    field :destination_gln, :string
    field :destination_company, :string
    field :destination_address, :string
    field :destination_city, :string
    field :destination_country, :string
    field :destination_contact_name, :string
    field :destination_contact_phone, :string
    field :transfer_kind, :string
    field :shipped_at, :utc_datetime
    field :cancelled_at, :utc_datetime
    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :partner_shipment, ThamaniDawa.Partners.Shipment, type: :binary_id
    belongs_to :created_by, ThamaniDawa.Accounts.User
    belongs_to :shipped_by, ThamaniDawa.Accounts.User
    belongs_to :cancelled_by, ThamaniDawa.Accounts.User
    belongs_to :destination_site, ThamaniDawa.Sites.Site
    belongs_to :destination_organization, ThamaniDawa.Organizations.Organization

    has_many :items, ThamaniDawa.Manufacturing.ShipmentItem,
      foreign_key: :manufacturer_shipment_id

    has_many :shipper_ssccs, through: [:items, :shipper_sscc]

    has_one :goods_receipt, ThamaniDawa.GoodsReceipts.GoodsReceipt,
      foreign_key: :manufacturer_shipment_id

    timestamps(type: :utc_datetime)
  end

  def changeset(shipment, attrs) do
    shipment
    |> cast(attrs, [
      :order_number,
      :origin_gln,
      :destination_gln,
      :destination_company,
      :destination_address,
      :destination_city,
      :destination_country,
      :destination_contact_name,
      :destination_contact_phone
    ])
    |> update_change(:order_number, &trim/1)
    |> update_change(:origin_gln, &trim/1)
    |> update_change(:destination_gln, &trim/1)
    |> validate_required([:origin_gln])
    |> validate_destination()
    |> validate_inclusion(:status, ~w(draft submitted approved rejected cancelled))
    |> validate_inclusion(:transfer_kind, ~w(own_site linked_org external), allow_nil: true)
  end

  @doc "The place a shipment was sent, for confirmations."
  def destination_label(shipment) do
    cond do
      not blank?(shipment.destination_company) -> shipment.destination_company
      not blank?(shipment.destination_gln) -> "GLN #{shipment.destination_gln}"
      not blank?(shipment.destination_address) -> shipment.destination_address
      true -> "the destination"
    end
  end

  @doc "True when the shipment goes to an address rather than a GLN."
  def address_destination?(shipment) do
    blank?(shipment.destination_gln) and not blank?(shipment.destination_address) and
      not blank?(shipment.destination_city)
  end

  defp validate_destination(changeset) do
    changeset
    |> validate_required([:destination_gln], message: "choose a destination GLN")
    |> validate_format(:destination_gln, ~r/^\d{13}$/, message: "must be a 13-digit GLN")
  end

  def validate_order_number(changeset) do
    order_number = Ecto.Changeset.get_field(changeset, :order_number)

    if Ecto.Changeset.get_field(changeset, :transfer_kind) == "external" and blank?(order_number) do
      Ecto.Changeset.add_error(changeset, :order_number, "is required for external destinations")
    else
      changeset
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(value), do: value

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false
end
