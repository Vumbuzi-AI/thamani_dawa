defmodule ThamaniDawa.Repo.Migrations.CreatePartnerOrdersShipmentsAndJobs do
  use Ecto.Migration

  def change do
    create table(:partner_orders, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :integration_id, references(:partner_integrations, type: :uuid), null: false
      add :site_id, references(:sites), null: false
      add :external_order_id, :string, null: false
      add :ship_from_gln, :string, null: false
      add :destination_gln, :string, null: false
      add :lines, {:array, :map}, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_orders, [:integration_id, :site_id, :external_order_id],
             name: :partner_orders_external_reference_index
           )

    create table(:partner_shipments, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :order_id, references(:partner_orders, type: :uuid), null: false
      add :integration_id, references(:partner_integrations, type: :uuid), null: false
      add :site_id, references(:sites), null: false
      add :external_shipment_id, :string, null: false
      add :manifest, :map, null: false
      add :allocation_state, :string, null: false
      add :physical_state, :string, null: false
      add :event_time, :utc_datetime_usec
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_shipments, [:integration_id, :site_id, :external_shipment_id],
             name: :partner_shipments_external_reference_index
           )

    create index(:partner_shipments, [:order_id])

    create table(:partner_jobs, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :integration_id, references(:partner_integrations, type: :uuid), null: false
      add :site_id, references(:sites), null: false
      add :shipment_id, references(:partner_shipments, type: :uuid)
      add :kind, :string, null: false
      add :state, :string, null: false
      add :result, :map
      timestamps(type: :utc_datetime)
    end

    create index(:partner_jobs, [:integration_id, :site_id])
    create index(:partner_jobs, [:shipment_id])
  end
end
