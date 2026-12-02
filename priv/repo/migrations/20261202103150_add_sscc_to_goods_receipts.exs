defmodule ThamaniDawa.Repo.Migrations.AddSsccToGoodsReceipts do
  use Ecto.Migration

  def up do
    alter table(:goods_receipts) do
      add :sscc, :string
      add :sscc_kind, :string
    end

    flush()

    execute("""
    UPDATE goods_receipts AS r
    SET sscc = u.sscc, sscc_kind = u.kind
    FROM (
      SELECT DISTINCT ON (goods_receipt_id) goods_receipt_id, sscc, kind
      FROM logistic_units
      WHERE goods_receipt_id IS NOT NULL AND parent_logistic_unit_id IS NULL
      ORDER BY goods_receipt_id, id
    ) AS u
    WHERE u.goods_receipt_id = r.id AND r.sscc IS NULL
    """)
  end

  def down do
    alter table(:goods_receipts) do
      remove :sscc
      remove :sscc_kind
    end
  end
end
