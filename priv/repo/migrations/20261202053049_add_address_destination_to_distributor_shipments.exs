defmodule ThamaniDawa.Repo.Migrations.AddAddressDestinationToDistributorShipments do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      add :destination_city, :string
      add :destination_country, :string
      add :destination_contact_name, :string
      add :destination_contact_phone, :string
    end
  end
end
