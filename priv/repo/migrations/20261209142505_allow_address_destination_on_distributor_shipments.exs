defmodule ThamaniDawa.Repo.Migrations.AllowAddressDestinationOnDistributorShipments do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      modify :destination_gln, :string, null: true, from: {:string, null: false}
    end
  end
end
