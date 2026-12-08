defmodule ThamaniDawa.Repo.Migrations.CreateDistributorUploadContainers do
  use Ecto.Migration

  @parties ~w(from_gln from_company_name from_address from_po_box
              to_gln to_company_name to_address to_po_box)a

  def change do
    create table(:distributor_upload_pallets) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :sscc, :string, null: false
      for field <- @parties, do: add(field, :string)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:distributor_upload_pallets, [:organization_id, :sscc])

    create table(:distributor_upload_shippers) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :pallet_id, references(:distributor_upload_pallets, on_delete: :delete_all)
      add :sscc, :string, null: false
      for field <- @parties, do: add(field, :string)
      add :uploaded_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:distributor_upload_shippers, [:organization_id, :sscc])
    create index(:distributor_upload_shippers, [:pallet_id])

    create table(:distributor_upload_lines) do
      add :shipper_id, references(:distributor_upload_shippers, on_delete: :delete_all),
        null: false

      add :gtin, :string, null: false
      add :batch, :string, null: false
      add :production_date, :date, null: false
      add :expiry_date, :date, null: false
      add :serials, {:array, :string}, null: false, default: []
      add :uploaded_serials, {:array, :string}, null: false, default: []
      add :uploaded_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:distributor_upload_lines, [:shipper_id, :gtin, :batch])
  end
end
