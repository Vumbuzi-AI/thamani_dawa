defmodule ThamaniDawa.Repo.Migrations.CreateCrm do
  use Ecto.Migration

  def change do
    create table(:crm_contacts) do
      add :name, :string, null: false
      add :company, :string
      add :job_title, :string
      add :email, :string
      add :phone, :string
      add :stage, :string, null: false, default: "lead"
      add :payment_status, :string, null: false, default: "not_started"
      add :notes, :text
      add :organization_id, references(:organizations, on_delete: :nilify_all)
      add :owner_id, references(:users, on_delete: :nilify_all)
      add :created_by_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:crm_contacts, [:stage])
    create index(:crm_contacts, [:owner_id])
    create index(:crm_contacts, [:organization_id])

    create table(:crm_activities) do
      add :contact_id, references(:crm_contacts, on_delete: :delete_all), null: false
      add :kind, :string, null: false
      add :occurred_at, :utc_datetime, null: false
      add :summary, :text, null: false
      add :author_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:crm_activities, [:contact_id, :occurred_at])

    create table(:crm_tasks) do
      add :contact_id, references(:crm_contacts, on_delete: :delete_all)
      add :title, :string, null: false
      add :notes, :text
      add :due_on, :date
      add :status, :string, null: false, default: "open"
      add :completed_at, :utc_datetime
      add :assignee_id, references(:users, on_delete: :nilify_all)
      add :created_by_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:crm_tasks, [:assignee_id, :status])
    create index(:crm_tasks, [:contact_id])
  end
end
