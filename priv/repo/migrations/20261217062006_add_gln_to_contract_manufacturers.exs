defmodule ThamaniDawa.Repo.Migrations.AddGlnToContractManufacturers do
  use Ecto.Migration

  # Contract manufacturers are now registered by their verified GLN, not a GCP.
  # The GCP column stays (nullable) so existing partners keep their history.
  def change do
    alter table(:contract_manufacturers) do
      add :gln, :string
      modify :gcp, :string, null: true, from: {:string, null: false}
    end

    create unique_index(:contract_manufacturers, [:organization_id, :gln])
  end
end
