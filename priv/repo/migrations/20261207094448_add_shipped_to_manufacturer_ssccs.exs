defmodule ThamaniDawa.Repo.Migrations.AddShippedToManufacturerSsccs do
  use Ecto.Migration

  def up do
    for table <- [:manufacturer_shipper_ssccs, :manufacturer_pallets] do
      alter table(table) do
        add :shipped_at, :utc_datetime
        add :manufacturer_shipment_id, references(:manufacturer_shipments, on_delete: :nilify_all)
      end

      create index(table, [:organization_id],
               where: "shipped_at IS NULL",
               name: :"#{table}_unshipped_index"
             )

      create index(table, [:manufacturer_shipment_id])
    end

    execute """
    UPDATE manufacturer_shipper_ssccs s
    SET shipped_at = sh.shipped_at, manufacturer_shipment_id = sh.id
    FROM manufacturer_shipment_items i
    JOIN manufacturer_shipments sh ON sh.id = i.manufacturer_shipment_id
    WHERE i.manufacturer_shipper_sscc_id = s.id
      AND sh.status = 'approved'
      AND sh.shipped_at IS NOT NULL
    """

    execute """
    UPDATE manufacturer_pallets p
    SET shipped_at = sh.shipped_at, manufacturer_shipment_id = sh.id
    FROM manufacturer_shipment_items i
    JOIN manufacturer_shipments sh ON sh.id = i.manufacturer_shipment_id
    WHERE i.manufacturer_pallet_id = p.id
      AND sh.status = 'approved'
      AND sh.shipped_at IS NOT NULL
    """
  end

  def down do
    for table <- [:manufacturer_shipper_ssccs, :manufacturer_pallets] do
      alter table(table) do
        remove :shipped_at
        remove :manufacturer_shipment_id
      end
    end
  end
end
