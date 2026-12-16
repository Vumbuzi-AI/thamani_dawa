defmodule ThamaniDawaWeb.MCP.DocsToolsTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawaWeb.MCP.DocsTools

  defp ok!(name, args) do
    assert {:ok, text, structured} = DocsTools.call(name, args)
    assert is_binary(text)
    assert is_map(structured)
    # structured output must survive JSON encoding
    assert {:ok, _} = Jason.encode(structured)
    {text, structured}
  end

  test "definitions match the callable tools" do
    names = Enum.map(DocsTools.definitions(), & &1["name"])
    assert length(names) == 7
    assert Enum.all?(names, &DocsTools.tool?/1)
    refute DocsTools.tool?("call_api")
    refute DocsTools.tool?("create_order")
  end

  test "required inputs are declared in each schema" do
    required = Map.new(DocsTools.definitions(), &{&1["name"], &1["inputSchema"]["required"]})
    assert required["search_docs"] == ["query"]
    assert required["get_operation"] == ["operation_id"]
    assert required["generate_sample"] == ["operation_id", "language"]
  end

  test "list_operations returns every documented operation, with its status" do
    {text, %{"operations" => operations}} = ok!("list_operations", %{})
    assert length(operations) == length(Spec.operations())

    {_, %{"operations" => planned}} = ok!("list_operations", %{"status" => "planned"})
    assert length(planned) == length(Spec.planned_operations())
    assert Enum.all?(planned, &(&1["status"] == "planned"))

    {planned_text, _} = ok!("list_operations", %{"status" => "planned"})
    assert planned_text =~ "pushEvent (planned): POST /partner/v1/events"

    assert operations |> Enum.map(& &1["operation_id"]) |> Enum.sort() ==
             Enum.sort(Spec.operation_ids())

    assert text =~ "createOrder: POST /partner/v1/orders"
  end

  test "list_operations filters by tag and role" do
    {_, %{"operations" => orders}} = ok!("list_operations", %{"tag" => "orders"})
    assert Enum.all?(orders, &(&1["tag"] == "Orders"))

    {_, %{"operations" => manufacturer}} = ok!("list_operations", %{"role" => "manufacturer"})
    assert Enum.all?(manufacturer, &("manufacturer" in &1["roles"]))
    refute Enum.any?(manufacturer, &(&1["operation_id"] == "createImport"))

    {text, %{"operations" => []}} = ok!("list_operations", %{"tag" => "Nope"})
    assert text == "No operations match."
  end

  test "get_operation returns the reference page and the contract details" do
    {text, detail} = ok!("get_operation", %{"operation_id" => "createShipment"})
    assert text =~ "# createShipment"
    assert detail["idempotency_key_required"] == true
    assert detail["grants"] == ["shipments:write"]

    examples = detail["request_body"]["content"]["application/json"]["examples"]
    assert examples |> Map.keys() |> Enum.sort() == ["distributor", "manufacturer"]
  end

  test "get_page and get_schema" do
    {text, %{"kind" => "guide"}} = ok!("get_page", %{"slug" => "errors"})
    assert text =~ "# Errors"

    {_, %{"schemas" => names}} = ok!("get_schema", %{})
    assert "Order" in names

    {text, %{"schema" => schema}} = ok!("get_schema", %{"name" => "Order"})
    assert schema["type"] == "object"
    assert text =~ "\"properties\""
  end

  test "generate_sample returns code for every language, using the configured API host" do
    for language <- ["curl", "python", "node", "java", "Python"] do
      {code, %{"code" => code, "api_key_env" => "TD_API_KEY"}} =
        ok!("generate_sample", %{"operation_id" => "createOrder", "language" => language})

      assert code =~ "TD_API_KEY"
      assert code =~ "/partner/v1/orders"
      refute code =~ "tdp_"
    end
  end

  test "generate_sample takes a named example and a media type" do
    {manufacturer, _} =
      ok!("generate_sample", %{
        "operation_id" => "createShipment",
        "language" => "curl",
        "example" => "manufacturer"
      })

    {distributor, _} =
      ok!("generate_sample", %{"operation_id" => "createShipment", "language" => "curl"})

    assert manufacturer =~ "units"
    assert distributor =~ "parcels"

    {csv, _} =
      ok!("generate_sample", %{
        "operation_id" => "createImport",
        "language" => "curl",
        "media_type" => "text/csv"
      })

    assert csv =~ "text/csv"
  end

  test "explain_error by code, by status and as a list" do
    {text, %{"errors" => [error]}} = ok!("explain_error", %{"code" => "validation_failed"})
    assert error["status"] == 422
    assert text =~ "details.fields"
    assert "createOrder" in error["operations"]

    {_, %{"errors" => by_status}} = ok!("explain_error", %{"status" => 409})

    assert by_status |> Enum.map(& &1["code"]) |> Enum.sort() ==
             ~w(allocation_in_progress gs1_unconfigured idempotency_conflict reference_conflict state_conflict stock_conflict)

    {_, %{"errors" => all}} = ok!("explain_error", %{})
    assert length(all) == length(Spec.error_codes())
  end

  test "generate_sample refuses planned operations" do
    assert {:error, message} =
             DocsTools.call("generate_sample", %{
               "operation_id" => "pushEvent",
               "language" => "curl"
             })

    assert message =~ "planned"
  end

  test "invalid input comes back as an error message, never a crash" do
    assert {:error, "query is required."} = DocsTools.call("search_docs", %{})

    assert {:error, "query must be a string."} =
             DocsTools.call("search_docs", %{"query" => %{"a" => 1}})

    assert {:error, "limit must be an integer from 1 to 20."} =
             DocsTools.call("search_docs", %{"query" => "a", "limit" => "5"})

    assert {:error, "query must not be empty."} =
             DocsTools.call("search_docs", %{"query" => "   "})

    assert {:error, "role must be one of: distributor, manufacturer."} =
             DocsTools.call("list_operations", %{"role" => "admin"})

    assert {:error, "No operation \"x\"" <> _} =
             DocsTools.call("get_operation", %{"operation_id" => "x"})
  end

  # Checks the exact inputs rather than the global atom count, which other
  # async tests move while modules load.
  test "unknown atoms are never created from input" do
    role = "role#{System.unique_integer([:positive])}"
    language = "klingon#{System.unique_integer([:positive])}"

    DocsTools.call("list_operations", %{"role" => role})
    DocsTools.call("generate_sample", %{"operation_id" => "getOrder", "language" => language})

    for input <- [role, language] do
      assert_raise ArgumentError, fn -> String.to_existing_atom(input) end
    end
  end
end
