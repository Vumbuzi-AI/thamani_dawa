defmodule ThamaniDawaWeb.Docs.SearchTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.Search

  defp titles(groups), do: for({_g, results} <- groups, r <- results, do: r.title)
  defp group_ids(groups), do: Enum.map(groups, &elem(&1, 0))

  test "Tab cycles All, Pages, API and wraps" do
    assert Search.next_filter(:all) == :pages
    assert Search.next_filter(:pages) == :api
    assert Search.next_filter(:api) == :all
  end

  test "blank queries return nothing" do
    assert Search.search("") == []
    assert Search.search("   ") == []
  end

  test "a query with no match returns nothing" do
    assert Search.search("zzqxjw") == []
  end

  test "search returns REST documentation without AI or MCP discovery" do
    groups = Search.search("shipment")

    assert group_ids(groups) == [:pages, :operations, :webhooks]
    refute ~s|search_docs("shipment")| in titles(groups)
    assert Search.search("MCP") == []
    assert "shipment.dispatched" in titles(groups)
    assert "POST /shipments/{id}/dispatch" in titles(Search.search("dispatch shipment"))
  end

  test "the Pages filter returns only pages" do
    groups = Search.search("shipment", :pages)
    assert group_ids(groups) == [:pages]
  end

  test "the API filter returns operations and webhooks only" do
    groups = Search.search("shipment", :api)
    assert Enum.all?(group_ids(groups), &(&1 in [:operations, :webhooks]))
    refute ~s|search_docs("shipment")| in titles(groups)
  end

  test "results are capped per group" do
    for {_group, results} <- Search.search("a") do
      assert length(results) <= 6
    end
  end

  test "an operation id finds its reference page" do
    assert Enum.any?(titles(Search.search("createOrder")), &String.contains?(&1, "/orders"))
  end

  test "highlight marks matched text, case-insensitively" do
    assert Search.highlight("Dispatch a shipment", ["ship"]) ==
             [{"Dispatch a ", false}, {"ship", true}, {"ment", false}]

    assert Search.highlight("Nothing here", ["zz"]) == [{"Nothing here", false}]
  end

  test "highlight does not double-mark overlapping terms" do
    segments = Search.highlight("shipments", ["ship", "shipment"])
    assert Enum.join(for {t, _} <- segments, do: t) == "shipments"
    assert Enum.count(segments, &elem(&1, 1)) == 1
  end
end
