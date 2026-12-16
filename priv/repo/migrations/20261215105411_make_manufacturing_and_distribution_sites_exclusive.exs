defmodule ThamaniDawa.Repo.Migrations.MakeManufacturingAndDistributionSitesExclusive do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE sites
    SET activities = array_remove(activities, 'distribution')
    WHERE activities @> ARRAY['manufacturing', 'distribution']::varchar[]
    """)

    create constraint(:sites, :sites_manufacturing_distribution_exclusive,
             check: "NOT (activities @> ARRAY['manufacturing', 'distribution']::varchar[])"
           )
  end

  def down do
    drop constraint(:sites, :sites_manufacturing_distribution_exclusive)
  end
end
