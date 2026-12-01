defmodule ThamaniDawa.Repo.Migrations.ConvertGenerationReconciliationStatus do
  use Ecto.Migration

  def up do
    for column <- ~w(status serial_allocation_status sscc_allocation_status) do
      execute("""
      UPDATE manufacturer_generation_operations
      SET #{column} = 'needs_attention'
      WHERE #{column} = 'reconciliation_required'
      """)
    end
  end

  def down, do: :ok
end
