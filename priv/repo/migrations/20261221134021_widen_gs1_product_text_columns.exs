defmodule ThamaniDawa.Repo.Migrations.WidenGs1ProductTextColumns do
  use Ecto.Migration

  # GS1 product names, descriptions and brand owner addresses can exceed 255
  # characters; inserting them raised string_data_right_truncation and crashed
  # the Products page. The description also flows into shipper material
  # descriptions on the distributor side.
  def up do
    alter table(:manufacturer_products) do
      modify :name, :text, null: false
      modify :description, :text
      modify :brand_owner, :text
      modify :brand_owner_address, :text
    end

    alter table(:distributor_shippers) do
      modify :material_description, :text
    end
  end

  def down do
    alter table(:manufacturer_products) do
      modify :name, :string, null: false
      modify :description, :string
      modify :brand_owner, :string
      modify :brand_owner_address, :string
    end

    alter table(:distributor_shippers) do
      modify :material_description, :string
    end
  end
end
