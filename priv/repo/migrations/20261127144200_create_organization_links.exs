defmodule ThamaniDawa.Repo.Migrations.CreateOrganizationLinks do
  use Ecto.Migration

  def change do
    create table(:organization_links) do
      add :supplier_organization_id, references(:organizations, on_delete: :delete_all),
        null: false

      add :customer_organization_id, references(:organizations, on_delete: :delete_all),
        null: false

      add :status, :string, null: false, default: "pending"
      add :requested_by_id, references(:users, on_delete: :nilify_all)
      add :accepted_by_id, references(:users, on_delete: :nilify_all)
      add :revoked_by_id, references(:users, on_delete: :nilify_all)
      add :accepted_at, :utc_datetime
      add :revoked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:organization_links, [
             :supplier_organization_id,
             :customer_organization_id
           ])

    create constraint(:organization_links, :organization_links_different_organizations,
             check: "supplier_organization_id <> customer_organization_id"
           )
  end
end
