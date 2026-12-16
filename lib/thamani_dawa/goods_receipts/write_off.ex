defmodule ThamaniDawa.GoodsReceipts.WriteOff do
  @moduledoc """
  Stock a receipt kept out of stock at the door: damaged packs, or a batch
  that had already expired. The batch rows themselves can be folded into an
  earlier row of the same lot and status, so the receipt keeps its own count.
  """

  use Ecto.Schema

  schema "goods_receipt_write_offs" do
    field :kind, Ecto.Enum, values: [:damaged, :expired]
    field :gtin, :string
    field :batch_no, :string
    field :sscc, :string
    field :expiry_date, :date
    field :quantity, :integer

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :goods_receipt, ThamaniDawa.GoodsReceipts.GoodsReceipt
    belongs_to :product, ThamaniDawa.Products.Product
    belongs_to :site, ThamaniDawa.Sites.Site

    timestamps(type: :utc_datetime)
  end
end
