defmodule ThamaniDawa.Repo.Migrations.AddPalletMintClaimToAggregationSessions do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_aggregation_sessions) do
      add :allocated_sscc, :text
      add :mint_claimed_at, :utc_datetime
    end
  end
end
