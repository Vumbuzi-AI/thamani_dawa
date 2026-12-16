defmodule ThamaniDawa.Repo.Migrations.AddMobileReceivingAndReturnActors do
  use Ecto.Migration

  def change do
    alter table(:goods_receipts) do
      modify :received_by_id, :bigint, null: true, from: {:bigint, null: false}
      add :received_by_mobile_user_id, references(:distributor_mobile_users, on_delete: :restrict)
      add :posting_fingerprint, :string
    end

    create index(:goods_receipts, [:received_by_mobile_user_id])

    create constraint(:goods_receipts, :goods_receipts_receiver_present,
             check: "received_by_id IS NOT NULL OR received_by_mobile_user_id IS NOT NULL"
           )

    alter table(:customer_returns) do
      add :created_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)

      add :received_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)

      add :inspected_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)

      add :completed_by_mobile_user_id,
          references(:distributor_mobile_users, on_delete: :nilify_all)
    end

    create index(:customer_returns, [:created_by_mobile_user_id])

    alter table(:audit_logs) do
      add :mobile_user_id, references(:distributor_mobile_users, on_delete: :nilify_all)
    end

    create index(:audit_logs, [:mobile_user_id, :inserted_at])
  end
end
