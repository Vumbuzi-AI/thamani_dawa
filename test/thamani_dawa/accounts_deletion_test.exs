defmodule ThamaniDawa.AccountsDeletionTest do
  use ThamaniDawa.DataCase, async: true
  import ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope

  test "organization deletion removes manufacturer products and batches" do
    actor = superadmin_fixture()
    org = ThamaniDawa.ManufacturerFixtures.manufacturer_organization_fixture()
    target = user_fixture(%{organization_id: org.id})
    product = ThamaniDawa.ManufacturerFixtures.manufacturer_product_fixture(org.id)
    batch = ThamaniDawa.ManufacturerFixtures.manufacturer_batch_fixture(org.id, product.id)

    assert {:ok, _} = Accounts.delete_organization_account(Scope.for_user(actor), target.id)
    refute Repo.get(ThamaniDawa.Manufacturing.Product, product.id)
    refute Repo.get(ThamaniDawa.Manufacturing.Batch, batch.id)
  end

  test "cross organization references roll back the whole deletion" do
    actor = superadmin_fixture()
    target = user_fixture()
    item = ThamaniDawa.StockTakesFixtures.stock_take_item_fixture()
    item |> Ecto.Changeset.change(counted_by_id: target.id) |> Repo.update!()

    product =
      ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: target.organization_id})

    assert {:error, :referenced_organization} =
             Accounts.delete_organization_account(Scope.for_user(actor), target.id)

    assert Repo.get(Accounts.User, target.id)
    assert Repo.get(ThamaniDawa.Products.Product, product.id)
    assert Repo.get(ThamaniDawa.Organizations.Organization, target.organization_id)
    assert Repo.get(ThamaniDawa.StockTakes.StockTakeItem, item.id).counted_by_id == target.id
  end

  test "platform deletion removes the whole organization including its last admin and stock history" do
    actor = superadmin_fixture()
    target = user_fixture()
    staff = staff_fixture(%{organization_id: target.organization_id})

    product =
      ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: target.organization_id})

    stock_take =
      ThamaniDawa.StockTakesFixtures.stock_take_fixture(%{
        organization_id: target.organization_id,
        requested_by_id: target.id
      })

    token = Accounts.generate_user_session_token(staff)

    assert {:ok, _} = Accounts.delete_organization_account(Scope.for_user(actor), target.id)
    refute Repo.get(ThamaniDawa.Organizations.Organization, target.organization_id)
    refute Repo.get(Accounts.User, target.id)
    refute Repo.get(Accounts.User, staff.id)
    refute Repo.get(ThamaniDawa.Products.Product, product.id)
    refute Repo.get(ThamaniDawa.StockTakes.StockTake, stock_take.id)
    refute Accounts.get_user_by_session_token(token)
    assert Repo.get(Accounts.User, actor.id)
  end

  test "organization deletion requires platform access and protects every platform member" do
    actor = superadmin_fixture()
    target = user_fixture()

    assert {:error, :unauthorized} =
             Accounts.delete_organization_account(Scope.for_user(target), target.id)

    assert {:error, :cannot_delete_own_organization} =
             Accounts.delete_organization_account(Scope.for_user(actor), actor.id)

    protected = user_fixture(%{email: "gs1@gs1kenya.org"})
    staff = staff_fixture(%{organization_id: protected.organization_id})

    assert {:error, :protected_account} =
             Accounts.delete_organization_account(Scope.for_user(actor), staff.id)

    assert Repo.get(Accounts.User, staff.id)
  end

  test "admins can delete their staff but not themselves or another tenant's staff" do
    admin = user_fixture()
    staff = staff_fixture(%{organization_id: admin.organization_id})
    foreign = staff_fixture()
    scope = Scope.for_user(admin)
    assert {:error, :cannot_delete_self} = Accounts.delete_user(scope, admin.id)
    assert {:error, :unauthorized} = Accounts.delete_user(scope, foreign.id)
    assert {:error, :unauthorized} = Accounts.delete_user(Scope.for_user(staff), admin.id)
    token = Accounts.generate_user_session_token(staff)
    assert {:ok, _} = Accounts.delete_user(scope, staff.id)
    refute Accounts.get_user_by_session_token(token)
  end

  test "platform admins protect the last active org admin and other platform admins" do
    actor = superadmin_fixture()
    target = user_fixture()
    scope = Scope.for_user(actor)
    assert {:error, :last_active_admin} = Accounts.delete_user(scope, target.id)
    assert {:error, :protected_account} = Accounts.delete_user(scope, superadmin_fixture().id)
    user_fixture(%{organization_id: target.organization_id})
    assert {:ok, _} = Accounts.delete_user(scope, target.id)
  end

  test "deletion preserves batch records when the approver can be cleared" do
    admin = user_fixture()
    staff = staff_fixture(%{organization_id: admin.organization_id})
    batch = ThamaniDawa.BatchesFixtures.batch_fixture(%{organization_id: admin.organization_id})
    batch |> Ecto.Changeset.change(approver_id: staff.id) |> Repo.update!()

    assert {:ok, _} = Accounts.delete_user(Scope.for_user(admin), staff.id)
    assert Repo.get(ThamaniDawa.Batches.Batch, batch.id).approver_id == nil
  end

  test "deletion preserves accounts required by stock count history" do
    admin = user_fixture()
    staff = staff_fixture(%{organization_id: admin.organization_id})
    item = ThamaniDawa.StockTakesFixtures.stock_take_item_fixture()
    item |> Ecto.Changeset.change(counted_by_id: staff.id) |> Repo.update!()

    assert {:error, :referenced_account} = Accounts.delete_user(Scope.for_user(admin), staff.id)
    assert Repo.get(Accounts.User, staff.id)
  end
end
