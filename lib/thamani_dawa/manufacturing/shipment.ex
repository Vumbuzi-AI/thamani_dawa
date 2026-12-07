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
    if blank?(get_field(changeset, :destination_gln)) do
      validate_address_destination(changeset)
    else
      changeset
    end
  end

  defp validate_address_destination(changeset) do
    if blank?(get_field(changeset, :destination_address)) and
         blank?(get_field(changeset, :destination_city)) do
      add_error(changeset, :destination_gln, "enter a destination GLN or an address")
    else
      changeset
      |> update_change(:destination_country, &upcase_trim/1)
      |> update_change(:destination_contact_phone, &trim/1)
      |> default_country()
      |> validate_required([:destination_company, :destination_address, :destination_city],
        message: "is required for an address destination"
      )
      |> validate_length(:destination_company, max: 150)
      |> validate_length(:destination_address, max: 120)
      |> validate_length(:destination_city, max: 60)
      |> validate_length(:destination_contact_name, max: 100)
      |> validate_length(:destination_contact_phone, max: 40)
      |> validate_inclusion(:destination_country, ThamaniDawa.Countries.codes(),
        message: "is not a recognised country"
      )
    end
  end

  defp default_country(changeset) do
    if blank?(get_field(changeset, :destination_country)),
      do: put_change(changeset, :destination_country, "KE"),
      else: changeset
  end

  defp upcase_trim(nil), do: nil
  defp upcase_trim(value), do: value |> String.trim() |> String.upcase()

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
