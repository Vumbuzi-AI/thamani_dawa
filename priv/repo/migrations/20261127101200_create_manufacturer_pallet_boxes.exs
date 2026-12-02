defmodule ThamaniDawa.Repo.Migrations.CreateManufacturerPalletBoxes do
  use Ecto.Migration

  def change do
    create table(:manufacturer_pallet_boxes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :mobile_user_id, references(:distributor_mobile_users, on_delete: :delete_all)
      add :user_id, references(:users, on_delete: :delete_all)

      add :manufacturer_pallet_id,
          references(:manufacturer_pallets, on_delete: :nilify_all)

      add :status, :string, null: false, default: "draft"
      add :idempotency_key, :string
      add :order_number, :string
      add :to_gln, :string

      timestamps(type: :utc_datetime)
    end

    create constraint(:manufacturer_pallet_boxes, :manufacturer_pallet_boxes_one_owner,
             check:
               "(mobile_user_id IS NOT NULL AND user_id IS NULL) OR (mobile_user_id IS NULL AND user_id IS NOT NULL)"
           )

    create index(:manufacturer_pallet_boxes, [:organization_id])
    create index(:manufacturer_pallet_boxes, [:manufacturer_pallet_id])

    create unique_index(:manufacturer_pallet_boxes, [:mobile_user_id],
             where: "status = 'draft'",
             name: :manufacturer_pallet_boxes_one_draft_per_mobile_user
           )

    create unique_index(:manufacturer_pallet_boxes, [:user_id],
             where: "status = 'draft'",
             name: :manufacturer_pallet_boxes_one_draft_per_user
           )

    create unique_index(:manufacturer_pallet_boxes, [:idempotency_key],
             where: "idempotency_key IS NOT NULL",
             name: :manufacturer_pallet_boxes_idempotency_key_index
           )

    create table(:manufacturer_pallet_box_scans) do
      add :box_id,
          references(:manufacturer_pallet_boxes, type: :binary_id, on_delete: :delete_all),
          null: false

      add :organization_id, references(:organizations, on_delete: :delete_all), null: false

      add :manufacturer_shipper_sscc_id,
          references(:manufacturer_shipper_ssccs, on_delete: :delete_all),
          null: false

      add :claimed_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:manufacturer_pallet_box_scans, [:box_id])

    create unique_index(:manufacturer_pallet_box_scans, [:manufacturer_shipper_sscc_id],
             name: :manufacturer_pallet_box_scans_claim_index
           )
  end
end
