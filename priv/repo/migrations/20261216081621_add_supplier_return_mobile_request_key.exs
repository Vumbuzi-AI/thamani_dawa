defmodule ThamaniDawa.Repo.Migrations.AddSupplierReturnMobileRequestKey do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      add :mobile_return_request_key, :uuid
      add :mobile_return_fingerprint, :string

      add :created_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)
    end

    create unique_index(:distributor_shipments, [:organization_id, :mobile_return_request_key],
             where: "mobile_return_request_key IS NOT NULL"
           )
  end
end
