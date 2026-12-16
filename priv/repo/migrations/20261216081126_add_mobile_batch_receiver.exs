defmodule ThamaniDawa.Repo.Migrations.AddMobileBatchReceiver do
  use Ecto.Migration

  def change do
    alter table(:batches) do
      add :received_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)
    end

    create index(:batches, [:received_by_mobile_user_id])
  end
end
