defmodule ThamaniDawa.Repo.Migrations.CreatePartnerImportResults do
  use Ecto.Migration

  def change do
    create table(:partner_import_results) do
      add :job_id, references(:partner_jobs, type: :uuid), null: false
      add :ordinal, :integer, null: false
      add :entry, :map, null: false
      add :state, :string, null: false
      add :data, :map
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_import_results, [:job_id, :ordinal])
  end
end
