defmodule ThamaniDawa.Repo.Migrations.AddPartnerDispatchFieldsToDistributorShipments do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      add :partner_shipment_id, references(:partner_shipments, type: :uuid)
    end

    create unique_index(:distributor_shipments, [:partner_shipment_id])
  end
end
