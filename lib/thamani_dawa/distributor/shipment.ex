defmodule ThamaniDawa.Distributor.Shipment do
  @moduledoc """
  A distributor shipment: an order moving from one of the organization's own
  sites (origin GLN) to a destination GLN resolved live — another
  organization's site on this platform, or any GS1-registered company. Its
  state machine is owned entirely by `ThamaniDawa.Distributor`:

      draft --submit--> submitted --approve--> approved --ship--> approved + shipped_at
                            |
                         reject (+ reason)
                            v
                         rejected --reopen--> draft

  Origin/destination company, address and P.O. box are snapshotted onto the
  row when the shipment is saved, so it keeps its own copy even if the
  resolved site or registry record changes later.

  An optional `pick_list` (`ThamaniDawa.Distributor.PickLine`) says what
  should be packed: product, batch, quantity and optionally which shipper.
  When present, submission and approval require the packed units to match
  it. Packed contents are the scanned `shippers`/`items`; stock depletes
  from those units at approval.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(draft submitted approved rejected)

  schema "distributor_shipments" do
    field :reference, :string
    field :order_number, :string
    field :status, :string, default: "draft"
    field :participant_tier, :string, default: "distributor"

    field :origin_gln, :string
    field :origin_company, :string
    field :origin_address, :string
    field :origin_po_box, :string

    field :destination_gln, :string
    field :destination_company, :string
    field :destination_address, :string
    field :destination_po_box, :string
    field :destination_city, :string
    field :destination_country, :string
    field :destination_contact_name, :string
    field :destination_contact_phone, :string

    field :is_return, :boolean, default: false

    field :submitted_at, :utc_datetime
    field :approved_at, :utc_datetime
    field :rejected_at, :utc_datetime
    field :rejection_reason, :string
    field :approval_started_at, :utc_datetime
    field :return_reason, :string
    field :shipped_at, :utc_datetime
    field :pending_unpack, {:array, :map}, default: []

    embeds_many :pick_list, ThamaniDawa.Distributor.PickLine, on_replace: :delete

    # How saving splits the pick list into shippers: "keep" (as entered),
    # "none" (packer decides), "per_shipper" (`split_value` units each) or
    # "shippers" (`split_value` shippers, evenly).
    field :split_mode, :string, virtual: true, default: "keep"
    field :split_value, :integer, virtual: true

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :partner_shipment, ThamaniDawa.Partners.Shipment, type: :binary_id
    belongs_to :origin_site, ThamaniDawa.Sites.Site
    belongs_to :destination_site, ThamaniDawa.Sites.Site
    belongs_to :reference_shipment, __MODULE__
    belongs_to :goods_receipt, ThamaniDawa.GoodsReceipts.GoodsReceipt
    belongs_to :created_by, ThamaniDawa.Accounts.User
    belongs_to :approved_by, ThamaniDawa.Accounts.User
    belongs_to :rejected_by, ThamaniDawa.Accounts.User
    belongs_to :shipped_by, ThamaniDawa.Accounts.User

    belongs_to :assigned_to, ThamaniDawa.Distributor.MobileUser,
      foreign_key: :assigned_mobile_user_id

    belongs_to :submitted_by, ThamaniDawa.Distributor.MobileUser,
      foreign_key: :submitted_by_mobile_user_id

    has_many :shippers, ThamaniDawa.Distributor.Shipper, preload_order: [asc: :sequence]
    has_many :items, ThamaniDawa.Distributor.ShipmentItem
    has_many :events, ThamaniDawa.Distributor.ShipmentEvent, preload_order: [desc: :inserted_at]

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  @doc "Approved and waiting to be marked as shipped out."
  def awaiting_ship_out?(%__MODULE__{status: "approved", shipped_at: nil}), do: true
  def awaiting_ship_out?(%__MODULE__{}), do: false

  @return_reasons ~w(expired near_expiry damaged recall wrong_item overstock other)

  @doc "Why stock goes back to its supplier."
  def return_reasons, do: @return_reasons

  @doc "Changeset for the fields a portal administrator enters on a draft."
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
      :destination_contact_phone,
      :is_return,
      :reference_shipment_id,
      :split_mode,
      :split_value
    ])
    |> validate_inclusion(:split_mode, ~w(keep none per_shipper shippers))
    |> validate_split_value()
    |> update_change(:order_number, &trim/1)
    |> update_change(:origin_gln, &trim/1)
    |> update_change(:destination_gln, &trim/1)
    |> validate_required([:order_number], message: "Enter the order number")
    |> validate_required([:origin_gln], message: "Choose an origin GLN")
    |> validate_format(:origin_gln, ~r/^\d{13}$/, message: "must be a 13-digit GLN")
    |> validate_destination()
    |> validate_different_glns()
    |> cast_embed(:pick_list,
      with: &ThamaniDawa.Distributor.PickLine.changeset/2,
      sort_param: :pick_list_sort,
      drop_param: :pick_list_drop
    )
  end

  defp validate_split_value(changeset) do
    if get_field(changeset, :split_mode) in ["per_shipper", "shippers"] do
      changeset
      |> validate_required([:split_value], message: "Enter a number")
      |> validate_number(:split_value, greater_than: 0, less_than_or_equal_to: 100_000)
    else
      changeset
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
      validate_format(changeset, :destination_gln, ~r/^\d{13}$/,
        message: "must be a 13-digit GLN"
      )
    end
  end

  defp validate_address_destination(changeset) do
    if blank?(get_field(changeset, :destination_address)) and
         blank?(get_field(changeset, :destination_city)) do
      add_error(changeset, :destination_gln, "Choose a destination GLN or enter an address")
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

  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(value), do: value

  defp validate_different_glns(changeset) do
    if get_field(changeset, :origin_gln) &&
         get_field(changeset, :origin_gln) == get_field(changeset, :destination_gln) do
      add_error(changeset, :destination_gln, "must be different from the origin GLN")
    else
      changeset
    end
  end
end
