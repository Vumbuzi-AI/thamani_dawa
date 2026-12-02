defmodule ThamaniDawa.Repo.Migrations.AddDispatchFieldsToManufacturerShipments do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipments) do
      add :destination_site_id, references(:sites, on_delete: :nilify_all)
      add :destination_organization_id, references(:organizations, on_delete: :nilify_all)
      add :transfer_kind, :string
      add :cancelled_at, :utc_datetime
      add :cancelled_by_id, references(:users, on_delete: :nilify_all)
    end

    create index(:manufacturer_shipments, [:destination_site_id])
    create index(:manufacturer_shipments, [:destination_organization_id])
  end
end
