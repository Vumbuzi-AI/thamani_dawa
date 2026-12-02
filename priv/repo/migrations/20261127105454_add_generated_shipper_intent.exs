defmodule ThamaniDawa.Repo.Migrations.AddGeneratedShipperIntent do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_generation_operations) do
      add :create_shippers, :boolean, default: false, null: false
      add :shipper_quantity, :integer
      add :shipper_index, :integer, default: 0, null: false
    end

    alter table(:manufacturer_batches) do
      add :shipper_labels_requested, :boolean, default: false, null: false
    end

    alter table(:manufacturer_shipper_ssccs) do
      add :generation_operation_id,
          references(:manufacturer_generation_operations, on_delete: :nilify_all)

      add :shipper_index, :integer
    end

    create unique_index(
             :manufacturer_shipper_ssccs,
             [:generation_operation_id, :shipper_index],
             name: :manufacturer_shipper_ssccs_generation_index,
             where: "generation_operation_id IS NOT NULL AND shipper_index IS NOT NULL"
           )
  end
end
