defmodule ThamaniDawa.Repo.Migrations.AddShortCountToLogisticUnits do
  use Ecto.Migration

  def change do
    alter table(:logistic_units) do
      add :short_count, :integer, null: false, default: 0
    end
  end
end
