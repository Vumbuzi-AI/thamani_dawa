defmodule ThamaniDawa.Repo.Migrations.CreatePartnerParcelAllocations do
  use Ecto.Migration

  def change do
    create table(:partner_parcel_allocations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :shipment_id, references(:partner_shipments, type: :uuid), null: false
      add :shipper_id, references(:distributor_shippers), null: false
      add :external_parcel_id, :string, null: false
      add :requested_sscc, :string
      add :sscc, :string
      add :state, :string, default: "queued", null: false
      add :reason, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_parcel_allocations, [:shipment_id, :external_parcel_id])
    create unique_index(:partner_parcel_allocations, [:shipper_id])
  end
end
