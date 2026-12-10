defmodule ThamaniDawa.Repo.Migrations.AddWebOwnerToManufacturerPackBoxes do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_pack_boxes) do
      add :user_id, references(:users, on_delete: :delete_all)
      modify :mobile_user_id, :bigint, null: true, from: {:bigint, null: false}
    end

    create constraint(:manufacturer_pack_boxes, :manufacturer_pack_boxes_one_owner,
             check:
               "(mobile_user_id IS NOT NULL AND user_id IS NULL) OR (mobile_user_id IS NULL AND user_id IS NOT NULL)"
           )

    create unique_index(:manufacturer_pack_boxes, [:user_id, :manufacturer_batch_id],
             where: "status = 'draft' AND user_id IS NOT NULL",
             name: :manufacturer_pack_boxes_one_draft_per_web_user_batch
           )

    alter table(:manufacturer_pack_box_scans) do
      add :source, :string, null: false, default: "scan"
    end
  end
end
