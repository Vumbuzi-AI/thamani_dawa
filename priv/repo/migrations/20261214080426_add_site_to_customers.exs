defmodule ThamaniDawa.Repo.Migrations.AddSiteToCustomers do
  use Ecto.Migration

  def up do
    alter table(:customers) do
      add :site_id, references(:sites, on_delete: :restrict)
    end

    # Deliveries and returns show which site a customer belongs to. Customers
    # used by several sites stay unassigned, which keeps them visible to all.
    execute """
    UPDATE customers c SET site_id = used.site_id
    FROM (
      SELECT customer_id, min(site_id) AS site_id
      FROM (
        SELECT c.id AS customer_id, s.origin_site_id AS site_id
        FROM customers c
        JOIN distributor_shipments s
          ON s.organization_id = c.organization_id AND s.destination_gln = c.gln
        WHERE s.origin_site_id IS NOT NULL
        UNION
        SELECT customer_id, site_id FROM customer_returns
        UNION
        SELECT customer_id, site_id FROM manufacturer_pallet_boxes
        WHERE customer_id IS NOT NULL AND site_id IS NOT NULL
      ) uses
      GROUP BY customer_id
      HAVING count(DISTINCT site_id) = 1
    ) used
    WHERE used.customer_id = c.id
    """

    execute """
    UPDATE customers c SET site_id = only_site.site_id
    FROM (
      SELECT organization_id, min(id) AS site_id
      FROM sites GROUP BY organization_id HAVING count(*) = 1
    ) only_site
    WHERE c.site_id IS NULL AND only_site.organization_id = c.organization_id
    """

    drop unique_index(:customers, [:organization_id, :gln])

    create unique_index(:customers, [:organization_id, :gln],
             where: "gln IS NOT NULL AND site_id IS NULL"
           )

    create unique_index(:customers, [:organization_id, :site_id, :gln], where: "gln IS NOT NULL")
    create index(:customers, [:site_id])
  end

  # Fails if two sites have since saved the same GLN: those rows can't share
  # the old organization-wide index.
  def down do
    drop index(:customers, [:site_id])
    drop unique_index(:customers, [:organization_id, :site_id, :gln])
    drop unique_index(:customers, [:organization_id, :gln])
    create unique_index(:customers, [:organization_id, :gln], where: "gln IS NOT NULL")

    alter table(:customers) do
      remove :site_id
    end
  end
end
