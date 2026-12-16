defmodule ThamaniDawa.PartnerDocs.ContentTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.PartnerDocs.{Content, Spec}

  @guides ~w(overview authentication idempotency async-jobs errors orders-and-shipments manufacturer-workflow bulk-import webhooks connect-agents)

  test "every guide file is listed, and every listed guide exists" do
    files =
      "../../../priv/partner_docs/guides/*.md"
      |> Path.expand(__DIR__)
      |> Path.wildcard()
      |> Enum.map(&Path.basename(&1, ".md"))

    assert Enum.sort(files) == Enum.sort(@guides)
    assert Content.guide_slugs() == @guides
  end

  test "there is one reference page per documented operation, and no others" do
    reference = for %{kind: :reference} = page <- Content.pages(), do: page.operation_id
    assert Enum.sort(reference) == Enum.sort(Spec.operation_ids())
  end

  test "planned operations are clearly labelled and have no sample" do
    for op <- Spec.planned_operations() do
      {:ok, page} = Content.page("reference/" <> op.id)
      assert page.title =~ "(planned)", op.id
      assert page.summary =~ "Planned", op.id
      assert page.body =~ "**Status: planned.** Not available yet.", op.id
      refute page.body =~ "## cURL sample", op.id
    end

    for op <- Spec.live_operations() do
      {:ok, page} = Content.page("reference/" <> op.id)
      refute page.title =~ "planned", op.id
      assert page.body =~ "## cURL sample", op.id
    end
  end

  test "pages have unique slugs, titles, summaries and bodies" do
    pages = Content.pages()
    assert pages |> Enum.map(& &1.slug) |> Enum.uniq() |> length() == length(pages)

    for page <- pages do
      assert page.title != "", page.slug
      assert page.summary != "", page.slug
      assert String.length(page.body) > 100, page.slug
    end
  end

  test "reference pages state method, path, grants and idempotency from the contract" do
    {:ok, page} = Content.page("reference/dispatchShipment")
    assert page.body =~ "`POST /partner/v1/shipments/{id}/dispatch`"
    assert page.body =~ "Grants needed: shipments:dispatch"
    assert page.body =~ "Idempotency-Key: required"

    {:ok, page} = Content.page("reference/getOrder")
    assert page.body =~ "Idempotency-Key: not used"
    assert page.body =~ "```sh\ncurl -X GET"
  end

  test "the import reference lists all three grants the endpoint requires" do
    {:ok, page} = Content.page("reference/createImport")
    assert page.body =~ "imports:write, orders:write, shipments:write"
    assert page.body =~ "text/csv"
  end

  test "error statuses name the codes they carry" do
    {:ok, page} = Content.page("reference/createOrder")
    assert page.body =~ "| 409 | Error: `idempotency_conflict`, `reference_conflict`"
    refute page.body =~ "Stable error envelope"
  end

  test "pages never contain credentials, internal commands or local-only wording" do
    for page <- Content.pages() do
      refute page.body =~ ~r/mix td\.|powershell|TD_PARTNER_|simulated upstream/i, page.slug
      refute page.body =~ ~r/tdp_[0-9a-f]{8}-/, page.slug
    end
  end

  describe "page/1" do
    test "finds guides and references, and refuses anything else" do
      assert {:ok, %{kind: :guide, title: "Idempotency"}} = Content.page("idempotency")

      assert {:ok, %{kind: :reference, operation_id: "createOrder"}} =
               Content.page("reference/createOrder")

      assert :error = Content.page("reference/nope")
      assert :error = Content.page("../../etc/passwd")
      assert :error = Content.page(nil)
    end
  end

  describe "search/2" do
    test "ranks the matching guide first" do
      assert [%{slug: "idempotency"} | _] = Content.search("idempotency key")
      assert [%{slug: "authentication"} | _] = Content.search("bearer token rotate")
      assert [%{slug: "bulk-import"} | _] = Content.search("csv")
    end

    test "finds operations by id, by words in the id, and by path" do
      assert [%{slug: "reference/createOrder"} | _] = Content.search("createOrder")
      assert [%{slug: "reference/dispatchShipment"} | _] = Content.search("dispatch shipment")
      assert "reference/getJob" in Enum.map(Content.search("jobs", 20), & &1.slug)
    end

    test "matches word prefixes of three letters or more" do
      assert "reference/packLogisticUnit" in Enum.map(Content.search("logist", 20), & &1.slug)
      assert Content.search("zz") == []
    end

    test "respects the limit and returns snippets" do
      results = Content.search("order", 3)
      assert length(results) == 3
      assert Enum.all?(results, &(is_binary(&1.snippet) and &1.snippet != ""))
      assert Enum.all?(results, &(String.length(&1.snippet) <= 240))
    end

    test "empty and symbol-only queries return nothing" do
      assert Content.search("") == []
      assert Content.search("   ") == []
      assert Content.search("!!! ??? ---") == []
    end

    test "tokens split camelCase and snake_case" do
      assert Content.tokens("createOrder external_order_id GTIN") ==
               ["create", "order", "external", "id", "gtin"]
    end
  end

  describe "error advice" do
    test "every documented error code has advice" do
      for %{code: code} <- Spec.error_codes() do
        assert is_binary(Content.error_advice(code)), code
      end
    end

    test "operations_for_status lists the operations whose contract carries the status" do
      assert "createOrder" in Content.operations_for_status(409)
      refute "getJob" in Content.operations_for_status(409)
    end
  end
end
