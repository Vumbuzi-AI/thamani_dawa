defmodule ThamaniDawa.Repo.Migrations.AddGs1VerificationToCustomers do
  use Ecto.Migration

  def change do
    alter table(:customers) do
      add :verification_status, :string, null: false, default: "pending"
      add :verified_at, :utc_datetime
      add :verified_by_id, references(:users, on_delete: :nilify_all)
    end

    create index(:customers, [:verified_by_id])
  end
end
