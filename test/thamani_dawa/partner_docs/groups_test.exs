defmodule ThamaniDawa.PartnerDocs.GroupsTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.PartnerDocs.{Groups, Spec}

  test "every documented operation is in exactly one group" do
    grouped = Groups.operation_ids()

    assert Enum.sort(grouped) == Enum.sort(Spec.operation_ids())
    assert grouped == Enum.uniq(grouped)
  end

  test "groups are numbered in order" do
    assert Enum.map(Groups.all(), & &1.number) == ~w(01 02 03 04 05 06 07 08 09 10 11 12 13)
  end

  test "totals match the spec's live and planned counts" do
    totals = Groups.totals()

    assert totals.groups == 13
    assert totals.live == length(Spec.live_operations())
    assert totals.planned == length(Spec.planned_operations())
    assert {totals.live, totals.planned} == {52, 9}
  end

  test "each group's counts add up to its operations" do
    for group <- Groups.all() do
      assert group.live + group.planned == length(group.operations)
    end
  end

  test "each group's operations include planned ones, giving the home card totals" do
    assert Enum.map(Groups.all(), &length(&1.operations)) == [
             2,
             2,
             8,
             4,
             5,
             5,
             4,
             7,
             3,
             4,
             6,
             2,
             9
           ]
  end

  test "for_operation finds the owning group" do
    assert {:ok, %{id: "orders"}} = Groups.for_operation("createOrder")
    assert :error = Groups.for_operation("noSuchOperation")
  end
end
