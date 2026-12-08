defmodule ThamaniDawa.PartnerDocs.SpecTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @published ~w(createOrder lookupOrder createShipment getOrder lookupShipment getShipment
                dispatchShipment createSerialBatch getSerialBatch listSerials packLogisticUnit
                getLogisticUnit createImport getJob listJobResults)

  @error_json Path.expand(
                "../../../lib/thamani_dawa_web/controllers/partner/v1/error_json.ex",
                __DIR__
              )

  test "publishes exactly the 15 documented operations" do
    assert Enum.sort(Spec.operation_ids()) == Enum.sort(@published)
    assert length(Spec.operation_ids()) == length(Enum.uniq(Spec.operation_ids()))
  end

  test "every operation carries the metadata the docs and MCP rely on" do
    for %Operation{} = op <- Spec.operations() do
      assert is_binary(op.summary) and op.summary != "", "#{op.id} needs a summary"
      assert is_binary(op.description) and op.description != "", "#{op.id} needs a description"
      assert is_binary(op.tag), "#{op.id} needs a tag"
      assert is_binary(op.grant), "#{op.id} needs an x-grant"
      assert op.roles != [] and Enum.all?(op.roles, &(&1 in [:distributor, :manufacturer]))
      assert op.grant in op.grants
      assert String.starts_with?(op.path, "/")
    end
  end

  test "every POST requires an Idempotency-Key and every GET does not" do
    for op <- Spec.operations() do
      assert op.idempotent? == Operation.write?(op), "#{op.id}: idempotency flag mismatch"
    end
  end

  test "every operation documents a success response with a JSON example" do
    for op <- Spec.operations() do
      successes =
        Enum.filter(op.responses, fn {status, _} -> String.starts_with?(status, "2") end)

      assert successes != [], "#{op.id} has no 2xx response"

      for {status, response} <- successes do
        refute Map.has_key?(response, "$ref"), "#{op.id} #{status} should be defined inline"
        content = response["content"]
        json = content["application/json"] || content["text/csv"]
        assert json, "#{op.id} #{status} has no content"

        if content["application/json"] do
          assert Map.has_key?(json, "example"), "#{op.id} #{status} needs an example"
        end
      end
    end
  end

  test "every request body carries at least one example" do
    for op <- Spec.operations(), op.request_body do
      for {media, body} <- op.request_body["content"] do
        assert Map.has_key?(body, "example") or Map.has_key?(body, "examples"),
               "#{op.id} #{media} request body needs an example"
      end
    end
  end

  test "asynchronous operations document the Location header" do
    for id <- ~w(createSerialBatch packLogisticUnit createImport) do
      {:ok, op} = Spec.operation(id)
      assert get_in(op.responses, ["202", "headers", "Location"]), "#{id} 202 needs Location"
    end
  end

  describe "error codes" do
    test "each documented code is a real code emitted by the partner error module" do
      source = File.read!(@error_json)

      for %{code: code} <- Spec.error_codes() do
        assert source =~ ~s("#{code}"), "#{code} is documented but ErrorJSON never emits it"
      end
    end

    test "every error status an operation documents has at least one documented code" do
      statuses = MapSet.new(Spec.error_codes(), & &1.status)

      for op <- Spec.operations(),
          {status, _} <- op.responses,
          not String.starts_with?(status, "2") do
        assert MapSet.member?(statuses, String.to_integer(status)),
               "#{op.id} documents #{status} but no error code has that status"
      end
    end

    test "codes are unique and have meanings" do
      codes = Enum.map(Spec.error_codes(), & &1.code)
      assert codes == Enum.uniq(codes)
      assert Enum.all?(Spec.error_codes(), &(is_binary(&1.meaning) and &1.meaning != ""))
    end
  end

  describe "for_grants/2" do
    test "filters by role" do
      ids = Enum.map(Spec.for_grants(:manufacturer, all_grants(:manufacturer)), & &1.id)

      assert "createSerialBatch" in ids
      assert "createOrder" in ids
      refute "createImport" in ids
    end

    test "filters by grant" do
      assert ["getSerialBatch", "listSerials"] ==
               Enum.map(Spec.for_grants(:manufacturer, ["serial_batches:read"]), & &1.id)

      assert [] == Spec.for_grants(:distributor, [])
    end

    test "bulk import needs every grant it requires, not only imports:write" do
      {:ok, import} = Spec.operation("createImport")
      assert Enum.sort(import.grants) == ["imports:write", "orders:write", "shipments:write"]

      refute "createImport" in ids_for(:distributor, ["imports:write"])
      refute "createImport" in ids_for(:distributor, ["imports:write", "orders:write"])

      assert "createImport" in ids_for(:distributor, [
               "imports:write",
               "orders:write",
               "shipments:write"
             ])
    end
  end

  describe "openapi_yaml/1" do
    test "replaces only the servers block and stays valid yaml" do
      yaml =
        Spec.openapi_yaml([
          %{url: "https://api.example.test/partner/v1", description: "Production"},
          %{url: "https://sandbox.example.test/partner/v1"}
        ])

      assert {:ok, doc} = YamlElixir.read_from_string(yaml)

      assert doc["servers"] == [
               %{"url" => "https://api.example.test/partner/v1", "description" => "Production"},
               %{"url" => "https://sandbox.example.test/partner/v1"}
             ]

      assert doc["paths"] == Spec.document()["paths"]
      assert doc["components"] == Spec.document()["components"]
    end

    test "the stored default server is the relative base path" do
      assert Spec.document()["servers"] == [%{"url" => "/partner/v1"}]
    end
  end

  test "resolve/1 follows component references" do
    assert %{"name" => "Idempotency-Key", "in" => "header"} =
             Spec.resolve(%{"$ref" => "#/components/parameters/IdempotencyKey"})

    assert %{"type" => "object"} = Spec.resolve(%{"$ref" => "#/components/schemas/Order"})
    assert %{"a" => 1} == Spec.resolve(%{"a" => 1})
  end

  test "path_with/2 fills path parameters and leaves the rest" do
    {:ok, op} = Spec.operation("createShipment")
    assert Operation.path_with(op, %{"order_id" => "abc"}) == "/orders/abc/shipments"
    assert Operation.path_with(op, %{}) == "/orders/{order_id}/shipments"
  end

  defp ids_for(role, grants), do: Enum.map(Spec.for_grants(role, grants), & &1.id)

  defp all_grants(role), do: ThamaniDawa.Partners.Integration.allowed_grants(role)
end
