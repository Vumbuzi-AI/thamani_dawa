defmodule ThamaniDawa.Repo.Migrations.AddAutoApproveDistributorShipmentsToOrganizations do
  use Ecto.Migration

  def change do
    alter table(:organizations) do
      add :auto_approve_distributor_shipments, :boolean, null: false, default: false
    end
  end
end
