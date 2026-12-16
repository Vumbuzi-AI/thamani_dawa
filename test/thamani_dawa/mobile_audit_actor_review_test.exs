defmodule ThamaniDawa.MobileAuditActorReviewTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Products.Product
  alias ThamaniDawa.Repo

  test "mobile writes name the actual operator and restore the prior actor" do
    portal = distributor_user_fixture()
    mobile = mobile_user_fixture(portal.organization_id)
    Repo.put_audit_actor(portal)
    previous = Repo.get_audit_actor()

    product =
      Repo.with_audit_actor(mobile, fn ->
        %Product{organization_id: mobile.organization_id}
        |> Product.changeset(valid_product_attributes())
        |> Repo.audited_insert!()
      end)

    log = Repo.get_by!(AuditLog, table_name: "products", record_id: product.id)
    assert log.mobile_user_id == mobile.id
    assert log.user_id == nil
    assert log.organization_id == mobile.organization_id
    assert Repo.get_audit_actor() == previous
    Repo.clear_audit_actor()
  end

  test "a mobile actor cannot audit another tenant's write" do
    mobile = mobile_user_fixture(distributor_organization_fixture().id)
    other = distributor_organization_fixture()
    attrs = valid_product_attributes()

    assert {:error, :audit_actor_organization_mismatch} =
             Repo.with_audit_actor(mobile, fn ->
               %Product{organization_id: other.id}
               |> Product.changeset(attrs)
               |> Repo.audited_insert()
             end)

    refute Repo.exists?(from p in Product, where: p.organization_id == ^other.id)
    assert Repo.get_audit_actor() == nil
  end

  test "exceptions restore the prior actor" do
    mobile = mobile_user_fixture(distributor_organization_fixture().id)

    assert_raise RuntimeError, "interrupted", fn ->
      Repo.with_audit_actor(mobile, fn -> raise "interrupted" end)
    end

    assert Repo.get_audit_actor() == nil
  end
end
