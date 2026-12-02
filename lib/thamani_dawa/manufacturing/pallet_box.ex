defmodule ThamaniDawa.Manufacturing.PalletBox do
  @moduledoc """
  A manufacturer packer's draft or saved pallet, owned by one PIN or web user.
  Shipper claims live on `PalletBoxScan` until Save mints the SSCC.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :id

  schema "manufacturer_pallet_boxes" do
    field :status, :string, default: "draft"
    field :idempotency_key, :string
    field :order_number, :string
    field :to_gln, :string

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :mobile_user, ThamaniDawa.Distributor.MobileUser
    belongs_to :user, ThamaniDawa.Accounts.User
    belongs_to :site, ThamaniDawa.Sites.Site

    belongs_to :pallet, ThamaniDawa.Manufacturing.Pallet, foreign_key: :manufacturer_pallet_id

    has_many :scans, ThamaniDawa.Manufacturing.PalletBoxScan, foreign_key: :box_id

    timestamps(type: :utc_datetime)
  end

  def changeset(box, attrs) do
    box
    |> cast(attrs, [
      :status,
      :idempotency_key,
      :order_number,
      :to_gln,
      :manufacturer_pallet_id
    ])
    |> validate_inclusion(:status, ~w(draft saved))
    |> unique_constraint([:mobile_user_id],
      name: :manufacturer_pallet_boxes_one_draft_per_mobile_user
    )
    |> unique_constraint([:user_id], name: :manufacturer_pallet_boxes_one_draft_per_user)
    |> unique_constraint(:idempotency_key, name: :manufacturer_pallet_boxes_idempotency_key_index)
  end
end
