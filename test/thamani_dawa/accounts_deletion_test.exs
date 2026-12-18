defmodule ThamaniDawa.AccountsDeletionTest do
  use ThamaniDawa.DataCase, async: true
  import ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope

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
