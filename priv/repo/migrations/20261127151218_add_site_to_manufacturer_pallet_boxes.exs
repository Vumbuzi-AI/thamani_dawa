defmodule ThamaniDawa.Repo.Migrations.AddSiteToManufacturerPalletBoxes do
  use Ecto.Migration

  def up do
    alter table(:manufacturer_pallet_boxes) do
      add :site_id, references(:sites, on_delete: :nilify_all)
    end

    flush()

    execute """
    UPDATE manufacturer_pallet_boxes AS box
    SET site_id = site.id
    FROM sites AS site
    WHERE site.organization_id = box.organization_id
      AND 'manufacturing' = ANY(site.activities)
      AND EXISTS (
        SELECT 1 FROM manufacturer_pallet_box_scans AS scan
        WHERE scan.box_id = box.id
      )
      AND NOT EXISTS (
        SELECT 1 FROM manufacturer_pallet_box_scans AS scan
        JOIN manufacturer_shipper_ssccs AS shipper
          ON shipper.id = scan.manufacturer_shipper_sscc_id
        WHERE scan.box_id = box.id
          AND btrim(coalesce(shipper.from_gln, '')) <> btrim(site.gln)
      )
    """

    execute "DELETE FROM manufacturer_pallet_boxes WHERE status = 'draft' AND site_id IS NULL"

    drop_draft_indexes()
    create_draft_indexes([:site_id])
  end

  def down do
    drop_draft_indexes()

    execute "DELETE FROM manufacturer_pallet_boxes WHERE status = 'draft'"

    create_draft_indexes([])

    alter table(:manufacturer_pallet_boxes) do
      remove :site_id
    end
  end

  defp drop_draft_indexes do
    for owner <- [:mobile_user, :user] do
      drop index(:manufacturer_pallet_boxes, [:"#{owner}_id"],
             name: :"manufacturer_pallet_boxes_one_draft_per_#{owner}"
           )
    end
  end

  defp create_draft_indexes(extra_columns) do
    for owner <- [:mobile_user, :user] do
      create unique_index(:manufacturer_pallet_boxes, [:"#{owner}_id" | extra_columns],
               where: "status = 'draft'",
               name: :"manufacturer_pallet_boxes_one_draft_per_#{owner}"
             )
    end
  end
end
