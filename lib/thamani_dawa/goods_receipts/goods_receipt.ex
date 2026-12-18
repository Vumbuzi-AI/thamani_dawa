defmodule ThamaniDawa.GoodsReceipts.GoodsReceipt do
  use Ecto.Schema
  import Ecto.Changeset

  schema "goods_receipts" do
    field :number, :string
    field :posting_key, Ecto.UUID
    field :posting_fingerprint, :string
    field :received_at, :utc_datetime

    # Set only for distributor-portal receipts, where the sender's GLN is
    # resolved live (one party per whole receipt) instead of picking a
    # stored `Suppliers.Supplier` per line — see `ThamaniDawa.GoodsReceipts.receive_delivery/5`.
    field :origin_gln, :string
    field :origin_company, :string
    field :origin_address, :string
    field :origin_po_box, :string
    field :sscc, :string
    field :sscc_kind, Ecto.Enum, values: [:case, :pallet]
    field :is_return, :boolean, default: false
    field :needs_review, :boolean, default: false
    field :reviewed_at, :utc_datetime

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :manufacturer_shipment, ThamaniDawa.Manufacturing.Shipment
    belongs_to :received_by, ThamaniDawa.Accounts.User
    belongs_to :received_by_mobile_user, ThamaniDawa.Distributor.MobileUser
    belongs_to :origin_site, ThamaniDawa.Sites.Site
    belongs_to :reference_receipt, __MODULE__
    belongs_to :reviewed_by, ThamaniDawa.Accounts.User
    has_many :items, ThamaniDawa.Batches.Batch, foreign_key: :goods_receipt_id
    has_many :attachments, ThamaniDawa.GoodsReceipts.Attachment
    has_many :discrepancies, ThamaniDawa.GoodsReceipts.ReceivingDiscrepancy
    has_many :write_offs, ThamaniDawa.GoodsReceipts.WriteOff

    timestamps(type: :utc_datetime)
  end

  def changeset(receipt, attrs) do
    receipt
    |> cast(attrs, [
      :number,
      :posting_key,
      :received_at,
      :received_by_id,
      :received_by_mobile_user_id,
      :posting_fingerprint,
      :is_return,
      :reference_receipt_id
    ])
    |> validate_required([:number, :posting_key, :received_at])
    |> validate_receiver()
    |> unique_constraint(:number, name: :goods_receipts_organization_id_number_index)
    |> unique_constraint(:posting_key, name: :goods_receipts_organization_id_posting_key_index)
    |> foreign_key_constraint(:received_by_id)
    |> foreign_key_constraint(:received_by_mobile_user_id)
    |> unique_constraint(:manufacturer_shipment_id,
      name: :goods_receipts_manufacturer_shipment_id_index
    )
  end

  defp validate_receiver(changeset) do
    if get_field(changeset, :received_by_id) || get_field(changeset, :received_by_mobile_user_id) do
      changeset
    else
      add_error(changeset, :received_by_id, "a receiver is required")
    end
  end
end
