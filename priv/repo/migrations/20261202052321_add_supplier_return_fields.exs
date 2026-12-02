defmodule ThamaniDawa.Repo.Migrations.AddSupplierReturnFields do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      add :goods_receipt_id, references(:goods_receipts, on_delete: :nilify_all)
      add :return_reason, :string
    end

    create index(:distributor_shipments, [:goods_receipt_id])
  end
end
