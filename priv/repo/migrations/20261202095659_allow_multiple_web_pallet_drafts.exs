defmodule ThamaniDawa.Repo.Migrations.AllowMultipleWebPalletDrafts do
  use Ecto.Migration

  def up do
    drop index(:manufacturer_pallet_boxes, [:user_id],
           name: :manufacturer_pallet_boxes_one_draft_per_user
         )

    create index(:manufacturer_pallet_boxes, [:user_id, :site_id, :status])
  end

  def down do
    drop index(:manufacturer_pallet_boxes, [:user_id, :site_id, :status])

    create unique_index(:manufacturer_pallet_boxes, [:user_id, :site_id],
             where: "status = 'draft'",
             name: :manufacturer_pallet_boxes_one_draft_per_user
           )
  end
end
