defmodule ThamaniDawa.Manufacturing.ProductSyncTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Operations

  setup do
    organization = manufacturer_organization_fixture()

    MemberApiStub.put_products([
      %{"gtin" => "06141410000014", "name" => "Amoxicillin 250mg", "status" => "active"},
      %{"gtin" => "06141410000021", "name" => nil, "status" => "active"},
      %{"gtin" => "123", "name" => "Short GTIN", "status" => "active"},
      %{"gtin" => "06141410000038", "name" => "Retired syrup", "status" => "inactive"}
    ])

    %{organization: organization}
  end

  test "sync_products reports products it could not save", %{organization: organization} do
    assert {:ok, %{synced: 2, skipped: skipped}} =
             Manufacturing.sync_products(organization.id)

    assert [%{gtin: "06141410000021"}, %{gtin: "123"}] = skipped
    assert Enum.all?(skipped, &(&1.reasons != []))
  end

  test "list_gs1_products returns skipped products alongside entries", %{
    organization: organization
  } do
    assert {:ok, entries, skipped} = Manufacturing.list_gs1_products(organization.id)

    assert entries |> Enum.map(& &1.product.gtin) |> Enum.sort() ==
             ["06141410000014", "06141410000038"]

    assert skipped |> Enum.map(& &1.gtin) |> Enum.sort() == ["06141410000021", "123"]
  end

  test "list_gs1_products stores GS1 products with text longer than 255 characters", %{
    organization: organization
  } do
    long = String.duplicate("Long GS1 description. ", 20)

    MemberApiStub.put_products([
      %{
        "gtin" => "06141410000052",
        "name" => String.slice(long, 0, 300),
        "description" => long,
        "brand_owner_address" => long,
        "status" => "active"
      }
    ])

    assert {:ok, [entry], []} = Manufacturing.list_gs1_products(organization.id)
    assert entry.product.description == long
  end

  test "reading the catalogue mirrors GS1 status but leaves other local fields alone", %{
    organization: organization
  } do
    {:ok, local} =
      Manufacturing.create_product(organization.id, %{
        gtin: "06141410000038",
        name: "Local name",
        description: "Local description",
        status: "active"
      })

    assert {:ok, entries, _skipped} = Manufacturing.list_gs1_products(organization.id)
    entry = Enum.find(entries, &(&1.product.gtin == local.gtin))

    assert entry.product.id == local.id
    assert entry.product.status == "inactive"
    assert entry.product.name == "Local name"
    assert entry.product.description == "Local description"
  end

  test "sync refreshes all fields from GS1", %{organization: organization} do
    {:ok, _} =
      Manufacturing.create_product(organization.id, %{
        gtin: "06141410000038",
        name: "Local name",
        status: "active"
      })

    {:ok, _} = Manufacturing.sync_products(organization.id)
    product = Manufacturing.get_product_by_gtin!(organization.id, "06141410000038")

    assert product.name == "Retired syrup"
    assert product.status == "inactive"
  end

  test "GS1 brand_name maps to the product's brand owner" do
    assert {:ok, [product]} =
             ThamaniDawa.GS1.MemberApi.decode_products_response(
               {:ok, 200,
                %{"products" => [%{"gtin" => "06141410000014", "brand_name" => "Acme Pharma"}]}}
             )

    assert product["brand_owner"] == "Acme Pharma"
  end

  test "only an explicit false GS1 status is inactive, matching the GS1 portal" do
    assert {:ok, products} =
             ThamaniDawa.GS1.MemberApi.decode_products_response(
               {:ok, 200,
                %{
                  "products" => [
                    %{"gtin" => "06141410000014", "status" => "true"},
                    %{"gtin" => "06141410000021", "status" => nil},
                    %{"gtin" => "06141410000038", "status" => "false"}
                  ]
                }}
             )

    assert Enum.map(products, & &1["status"]) == ["active", "active", "inactive"]
  end

  test "prepare_generation refuses inactive products", %{organization: organization} do
    {:ok, _} = Manufacturing.sync_products(organization.id)
    product = Manufacturing.get_product_by_gtin!(organization.id, "06141410000038")

    assert {:error, :inactive_product} =
             Operations.prepare_generation(organization.id, product.id, %{
               "batch_no" => "BINACTIVE",
               "quantity" => "10"
             })
  end
end
