defmodule ThamaniDawa.Repo.Migrations.AddAddressDestinationsToManufacturing do
  use Ecto.Migration

  def change do
    for table <- [:manufacturer_batches, :manufacturer_shipper_ssccs, :manufacturer_pallets] do
      alter table(table) do
        add :to_city, :string
        add :to_country, :string
        add :to_contact_name, :string
        add :to_contact_phone, :string
      end
    end

    alter table(:manufacturer_shipments) do
      add :destination_city, :string
      add :destination_country, :string
      add :destination_contact_name, :string
      add :destination_contact_phone, :string
    end
  end
end
