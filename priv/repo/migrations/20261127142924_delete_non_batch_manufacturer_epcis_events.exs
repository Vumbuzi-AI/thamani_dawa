defmodule ThamaniDawa.Repo.Migrations.DeleteNonBatchManufacturerEpcisEvents do
  use Ecto.Migration

  def up do
    execute """
    DELETE FROM epcis_outbox_events
    WHERE participant_tier = 'manufacturer' AND manufacturer_batch_id IS NULL
    """
  end

  def down, do: :ok
end
