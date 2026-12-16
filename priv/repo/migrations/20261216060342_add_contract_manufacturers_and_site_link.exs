defmodule ThamaniDawa.Repo.Migrations.AddContractManufacturersAndSiteLink do
  use Ecto.Migration

  def change do
    create table(:contract_manufacturers) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :gcp, :string, null: false
      add :verified_at, :utc_datetime, null: false
      add :verification_status, :string, null: false, default: "verified"
      timestamps(type: :utc_datetime)
    end

    create unique_index(:contract_manufacturers, [:organization_id, :gcp])

    alter table(:sites) do
      add :contract_manufacturer_id, references(:contract_manufacturers, on_delete: :restrict)
    end

    create index(:sites, [:contract_manufacturer_id])

    # An organization's own premises keep a platform-wide unique GLN. A contract
    # manufacturer's plant may serve several brand owners, so its GLN is unique
    # only within each organization.
    drop unique_index(:sites, [:gln])

    create unique_index(:sites, [:gln],
             name: :sites_gln_index,
             where: "contract_manufacturer_id IS NULL"
           )

    create unique_index(:sites, [:organization_id, :gln])
  end
end
