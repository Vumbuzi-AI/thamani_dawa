defmodule ThamaniDawa.Repo.Migrations.AddKindToCrmContacts do
  use Ecto.Migration

  def change do
    alter table(:crm_contacts) do
      add :kind, :string
    end

    create index(:crm_contacts, [:kind])
  end
end
