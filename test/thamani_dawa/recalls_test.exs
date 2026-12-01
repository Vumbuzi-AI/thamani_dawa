defmodule ThamaniDawa.RecallsTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Batches
  alias ThamaniDawa.BatchesFixtures
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.Recalls

  describe "initiate_recall/6" do
    test "creates a Recall and a RecallHolder per matching batch, cascading :recalled" do
      gtin = BatchesFixtures.unique_gtin()
      batch_no = "BATCH-SHARED-#{rem(System.unique_integer([:positive]), 1_000_000)}"

      batch_a = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no})
      batch_b = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no})
      superadmin = AccountsFixtures.superadmin_fixture()

      assert {:ok, recall} =
               Recalls.initiate_recall(
                 gtin,
                 batch_no,
                 "INC-1",
                 :class_ii,
                 "contamination",
                 superadmin
               )

      assert recall.status == :open
      assert recall.classification == :class_ii

      reloaded = Recalls.get_recall!(recall.id)
      assert length(reloaded.holders) == 2

      assert reloaded.holders |> Enum.map(& &1.organization_id) |> Enum.sort() ==
               Enum.sort([batch_a.organization_id, batch_b.organization_id])

      assert Batches.get_batch!(batch_a.organization_id, batch_a.id).status == :recalled
      assert Batches.get_batch!(batch_b.organization_id, batch_b.id).status == :recalled
    end

    test "does not recall a batch already destroyed" do
      gtin = BatchesFixtures.unique_gtin()
      batch_no = "BATCH-SHARED-#{rem(System.unique_integer([:positive]), 1_000_000)}"

      destroyed = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no})
      superadmin = AccountsFixtures.superadmin_fixture()
      {:ok, destroyed} = Batches.mark_damaged(destroyed, "DMG-1", superadmin)
      {:ok, destroyed} = Batches.mark_destroyed(destroyed, "DST-1", superadmin)

      assert {:ok, recall} =
               Recalls.initiate_recall(gtin, batch_no, "INC-2", :class_i, nil, superadmin)

      reloaded = Recalls.get_recall!(recall.id)
      assert reloaded.holders == []
      assert Batches.get_batch!(destroyed.organization_id, destroyed.id).status == :destroyed
    end
  end

  test "searches recall history before paginating and treats wildcard characters literally" do
    superadmin = AccountsFixtures.superadmin_fixture()
    gtin = BatchesFixtures.unique_gtin()

    for reference <- ["INC_1", "INC-1"] do
      assert {:ok, _recall} =
               Recalls.initiate_recall(gtin, reference, reference, :class_ii, nil, superadmin)
    end

    assert %{total_entries: 1, entries: [%{reference: "INC_1"}]} =
             Recalls.paginate_recalls("inc_", 1)

    assert %{total_entries: 2} = Recalls.paginate_recalls(gtin, 1)
    assert %{total_entries: 0} = Recalls.paginate_recalls("unmatched", 1)
  end

  describe "acknowledge_holder/2" do
    test "succeeds for an admin of the holder's own organization" do
      gtin = BatchesFixtures.unique_gtin()
      batch_no = "BATCH-SHARED-#{rem(System.unique_integer([:positive]), 1_000_000)}"
      batch = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no})
      superadmin = AccountsFixtures.superadmin_fixture()

      {:ok, recall} =
        Recalls.initiate_recall(gtin, batch_no, "INC-3", :class_iii, nil, superadmin)

      [holder] = Recalls.get_recall!(recall.id).holders
      admin = AccountsFixtures.user_fixture(%{organization_id: batch.organization_id})

      assert {:ok, acknowledged} = Recalls.acknowledge_holder(holder.id, admin)
      assert acknowledged.acknowledged_at
      assert acknowledged.acknowledged_by_id == admin.id
    end

    test "rejects an admin from a different organization" do
      gtin = BatchesFixtures.unique_gtin()
      batch_no = "BATCH-SHARED-#{rem(System.unique_integer([:positive]), 1_000_000)}"
      _batch = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no})
      superadmin = AccountsFixtures.superadmin_fixture()

      {:ok, recall} =
        Recalls.initiate_recall(gtin, batch_no, "INC-4", :class_iii, nil, superadmin)

      [holder] = Recalls.get_recall!(recall.id).holders
      outsider = AccountsFixtures.user_fixture()

      assert {:error, :not_authorized} = Recalls.acknowledge_holder(holder.id, outsider)
    end
  end

  describe "progress/1" do
    test "reflects acknowledgement and recovery read live off batch status" do
      gtin = BatchesFixtures.unique_gtin()
      batch_no = "BATCH-SHARED-#{rem(System.unique_integer([:positive]), 1_000_000)}"
      batch = batch_with_prefix_fixture(%{gtin: gtin, batch_no: batch_no, quantity: 50})
      superadmin = AccountsFixtures.superadmin_fixture()

      {:ok, recall} = Recalls.initiate_recall(gtin, batch_no, "INC-5", :class_i, nil, superadmin)
      reloaded = Recalls.get_recall!(recall.id)

      assert Recalls.progress(reloaded) == %{
               holders: 1,
               acknowledged: 0,
               units_total: 50,
               units_recovered: 0
             }

      recalled_batch = Batches.get_batch!(batch.organization_id, batch.id)
      {:ok, _} = Batches.mark_destroyed(recalled_batch, "DST-2", superadmin)

      assert Recalls.progress(Recalls.get_recall!(recall.id)) == %{
               holders: 1,
               acknowledged: 0,
               units_total: 50,
               units_recovered: 50
             }
    end
  end

  defp batch_with_prefix_fixture(attrs) do
    organization = OrganizationsFixtures.organization_with_prefix_fixture()

    attrs
    |> Map.put(:organization_id, organization.id)
    |> BatchesFixtures.batch_fixture()
  end
end
