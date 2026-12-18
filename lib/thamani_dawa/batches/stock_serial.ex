defmodule ThamaniDawa.Batches.StockSerial do
  @moduledoc """
  One serialised pack held by an organization, and where it is now: the
  logistic unit it sits in (nil when loose), its batch and site, and its
  status. Receiving writes these rows; shipments, returns and break bulk
  update them.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses [:in_stock, :reserved, :shipped, :returned, :unseen, :not_found]

  schema "stock_serials" do
    field :gtin, :string
    field :serial, :string
    field :status, Ecto.Enum, values: @statuses, default: :in_stock

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :site, ThamaniDawa.Sites.Site
    belongs_to :batch, ThamaniDawa.Batches.Batch
    belongs_to :logistic_unit, ThamaniDawa.Batches.LogisticUnit
    belongs_to :shipment, ThamaniDawa.Distributor.Shipment
    belongs_to :goods_receipt, ThamaniDawa.GoodsReceipts.GoodsReceipt

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(stock_serial, attrs) do
    stock_serial
    |> cast(attrs, [:gtin, :serial, :status, :site_id, :batch_id, :logistic_unit_id])
    |> validate_required([:gtin, :serial, :status])
    |> unique_constraint([:organization_id, :gtin, :serial],
      name: :stock_serials_organization_id_gtin_serial_index,
      message: "is already in stock"
    )
  end
end
