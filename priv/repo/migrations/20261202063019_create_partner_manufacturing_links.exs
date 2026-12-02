defmodule ThamaniDawa.Repo.Migrations.CreatePartnerManufacturingLinks do
  use Ecto.Migration

  def change do
    alter table(:partner_jobs) do
      add :external_reference, :string
      add :input, :map
      add :generation_operation_id, references(:manufacturer_generation_operations)
      add :aggregation_session_id, references(:manufacturer_aggregation_sessions)
    end

    create unique_index(:partner_jobs, [:integration_id, :site_id, :kind, :external_reference])

    alter table(:manufacturer_shipments) do
      add :partner_shipment_id, references(:partner_shipments, type: :uuid)
    end

    create unique_index(:manufacturer_shipments, [:partner_shipment_id])

    alter table(:manufacturer_aggregation_sessions) do
      add :partner_integration_id, references(:partner_integrations, type: :uuid)
    end
  end
end
