defmodule ThamaniDawa.Manufacturing.BatchImportTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()
    organization = manufacturer_organization_fixture()
    product = manufacturer_product_fixture(organization.id)
    %{organization: organization, product: product}
  end

  defp external_batch(product, batch_no, qty, dates \\ %{}) do
    MemberApiStub.post_create_serials(
      Map.merge(
        %{
          "barcode" => product.gtin,
          "batch" => batch_no,
          "production" => "260101",
          "expiry" => "280101",
          "trade_item_qty" => Integer.to_string(qty),
          "create_shippers" => false
        },
        dates
      )
    )
  end

  defp local_serials(organization_id, batch_id) do
    Repo.all(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        order_by: s.serial,
        select: s.serial
    )
  end

  test "stores a batch made in another system with its serials", ctx do
    %{organization: organization, product: product} = ctx
    external_batch(product, "EXT-1", 3)

    assert {:ok, %{serials: serials, batch_id: batch_id}} =
             Manufacturing.sync_batch_serials(organization.id, product, %{batch_no: "EXT-1"})

    assert length(serials) == 3
    assert is_integer(batch_id)

    batch = Repo.get!(Batch, batch_id)
    assert batch.source == "external"
    assert batch.batch_no == "EXT-1"
    assert batch.production_date == ~D[2026-01-01]
    assert batch.expiry_date == ~D[2028-01-01]
    assert batch.issued_count == 3
    assert %DateTime{} = batch.synced_at
    assert local_serials(organization.id, batch_id) == ["0001", "0002", "0003"]
  end

  test "syncing the same batch twice creates no duplicates", ctx do
    %{organization: organization, product: product} = ctx
    external_batch(product, "EXT-2", 2)

    assert {:ok, %{batch_id: first}} =
             Manufacturing.sync_batch_serials(organization.id, product, %{batch_no: "EXT-2"})

    assert {:ok, %{batch_id: ^first}} =
             Manufacturing.sync_batch_serials(organization.id, product, %{batch_no: "EXT-2"})

    assert Repo.aggregate(from(b in Batch, where: b.batch_no == "EXT-2"), :count) == 1
    assert local_serials(organization.id, first) == ["0001", "0002"]
  end

  test "keeps an app-created batch as it is", ctx do
    %{organization: organization, product: product} = ctx

    {:ok, local} =
      Manufacturing.create_batch(organization.id, product.id, %{
        batch_no: "APP-1",
        production_date: ~D[2026-01-01],
        expiry_date: ~D[2028-01-01]
      })

    external_batch(product, "APP-1", 2)

    assert {:ok, %{batch_id: batch_id}} =
             Manufacturing.sync_batch_serials(organization.id, product, %{batch_no: "APP-1"})

    assert batch_id == local.id
    assert Repo.get!(Batch, local.id).source == "app"
    assert local_serials(organization.id, local.id) == ["0001", "0002"]
  end

  test "returns the serials without a local batch when GS1 has no dates", ctx do
    %{organization: organization, product: product} = ctx
    external_batch(product, "NODATE", 2, %{"production" => nil, "expiry" => nil})

    assert {:ok, %{serials: serials, batch_id: nil}} =
             Manufacturing.sync_batch_serials(organization.id, product, %{batch_no: "NODATE"})

    assert length(serials) == 2
    refute Repo.get_by(Batch, manufacturer_product_id: product.id, batch_no: "NODATE")
  end
end
