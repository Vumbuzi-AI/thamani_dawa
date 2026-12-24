defmodule ThamaniDawa.Repo.Migrations.AddGs1RegisteredAtToSites do
  use Ecto.Migration

  # When GS1 Kenya registered a contract manufacturing site's GLN under the
  # organization's GS1 account (register_contract_location). Until then GS1
  # refuses SSCCs shipped from that site. Existing contract sites start nil
  # and are registered by ContractManufacturers.RegistrationWorker.
  def change do
    alter table(:sites) do
      add :gs1_registered_at, :utc_datetime
    end
  end
end
