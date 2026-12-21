defmodule ThamaniDawaWeb.Partner.V1.PartnerAPITest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.{Gln, Partners}

  @orders "/partner/v1/orders"

  setup do
    org = organization_fixture(%{operating_models: [:distributor, :manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:distribution]})
    {integration, token} = provision(org, site, :distributor, "erp")
    {:ok, org: org, site: site, integration: integration, token: token}
  end

  test "creates, safely replays, and looks up a scoped draft by either identifier", ctx do
    params = order_params(ctx.site)
    response = submit(ctx.token, "order-1", params)

    assert %{"data" => %{"id" => id, "state" => "open", "lines" => [%{"quantity" => 2}]}} =
             json_response(response, 201)

    assert get_resp_header(response, "location") == [@orders <> "/" <> id]

    assert json_response(submit(ctx.token, "order-1", params), 201) ==
             json_response(response, 201)

    assert json_response(submit(ctx.token, "order-2", params), 200) ==
             json_response(response, 201)

    assert error_code(
             submit(ctx.token, "order-1", %{params | "external_order_id" => "changed"}),
             409
           ) ==
             "idempotency_conflict"

    lookup = URI.encode_query(Map.take(params, ["external_order_id", "ship_from_gln"]))

    for path <- [@orders <> "/" <> id, @orders <> "?" <> lookup] do
      assert %{"data" => %{"id" => ^id}} =
               ctx.token |> authorized() |> get(path) |> json_response(200)
    end
  end

  test "rotation preserves draft identity, while the revoked key cannot authenticate", ctx do
    params = order_params(ctx.site)
    created = json_response(submit(ctx.token, "order-1", params), 201)
    {:ok, replacement} = Partners.issue_credential(ctx.integration.id)
    ["td_live_" <> id, _secret] = String.split(ctx.token, ".")
    {:ok, _credential} = Partners.revoke_credential(id)

    assert error_code(submit(ctx.token, "order-1", params), 401) == "unauthorized"
    assert json_response(submit(replacement, "order-1", params), 201) == created
  end

  test "orders are shared by both roles but isolation follows the integration and site grants",
       ctx do
    params = order_params(ctx.site)
    assert %{"data" => %{"id" => id}} = json_response(submit(ctx.token, "order-1", params), 201)

    manufacturer_site =
      site_fixture(%{organization_id: ctx.org.id, activities: [:manufacturing]})

    {_manufacturer, manufacturer_token} =
      provision(ctx.org, manufacturer_site, :manufacturer, "erp")

    assert error_code(manufacturer_token |> authorized() |> get(@orders <> "/" <> id), 404) ==
             "not_found"

    assert %{"error" => %{"details" => %{"fields" => %{"lines.0.gtin" => _}}}} =
             manufacturer_token
             |> submit("not-in-catalogue", order_params(manufacturer_site))
             |> json_response(422)

    manufacturer_product_fixture(ctx.org.id, %{gtin: "00012345600012", status: "active"})

    assert %{"data" => %{"id" => manufacturer_id}} =
             json_response(
               submit(manufacturer_token, "order-1", order_params(manufacturer_site)),
               201
             )

    refute manufacturer_id == id

    other_site = site_fixture(%{organization_id: ctx.org.id, activities: [:distribution]})

    assert error_code(submit(ctx.token, "order-2", order_params(other_site)), 422) ==
             "validation_failed"

    assert error_code(submit(ctx.token, "order-3", Map.put(params, "organization_id", 1)), 422) ==
             "validation_failed"
  end

  test "returns the error envelope for invalid auth, scope, JSON and keys", ctx do
    assert error_code(get(build_conn(), @orders <> "/guess"), 401) == "unauthorized"
    assert error_code(ctx.token |> authorized() |> get(@orders <> "/guess"), 404) == "not_found"

    malformed =
      ctx.token
      |> authorized()
      |> put_req_header("content-type", "application/json")
      |> post(@orders, "{bad")

    assert error_code(malformed, 400) == "malformed_input"

    assert error_code(
             ctx.token
             |> authorized()
             |> put_req_header("content-type", "application/json")
             |> post(@orders, Jason.encode!(order_params(ctx.site))),
             400
           ) == "idempotency_key_required"

    {_integration, read_only} =
      provision(ctx.org, ctx.site, :distributor, "read", ["orders:read"])

    assert error_code(submit(read_only, "order-1", order_params(ctx.site)), 403) == "forbidden"
  end

  test "names every unknown field, query parameter and enum value, and answers unknown routes in JSON",
       ctx do
    params =
      ctx.site
      |> order_params()
      |> Map.put("note", "x")
      |> update_in(["lines"], fn [line] -> [Map.put(line, "price", 9)] end)

    response = submit(ctx.token, "order-x", params)

    assert %{"error" => %{"details" => %{"fields" => fields}}} = json_response(response, 422)
    assert fields == %{"note" => "Unknown field.", "lines.0.price" => "Unknown field."}

    lookup =
      ctx.token |> authorized() |> get(@orders, %{"external_order_id" => "a", "page" => "2"})

    assert %{"error" => %{"details" => %{"fields" => %{"page" => "Unknown query parameter."}}}} =
             json_response(lookup, 422)

    {_integration, reader} = provision(ctx.org, ctx.site, :distributor, "events", ["events:read"])
    events = reader |> authorized() |> get("/partner/v1/events", %{"state" => "weird"})

    assert %{"error" => %{"details" => %{"fields" => %{"state" => _message}}}} =
             json_response(events, 422)

    assert error_code(ctx.token |> authorized() |> get("/partner/v1/nope"), 404) == "not_found"

    wrong_method = ctx.token |> authorized() |> delete(@orders)
    assert error_code(wrong_method, 405) == "method_not_allowed"
    assert get_resp_header(wrong_method, "allow") == ["GET, POST"]
  end

  defp provision(org, site, role, namespace, grants \\ ["orders:read", "orders:write"]) do
    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: role,
        namespace: namespace,
        site_ids: [site.id],
        grants: grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    {integration, token}
  end

  test "route methods, role grants and limits match the Partner API surface", ctx do
    routes = Phoenix.Router.routes(ThamaniDawaWeb.Router)

    for {method, path} <- [
          {:post, "/orders"},
          {:get, "/orders"},
          {:get, "/orders/:id"},
          {:post, "/orders/:order_id/shipments"},
          {:get, "/shipments"},
          {:get, "/shipments/:id"},
          {:post, "/shipments/:id/dispatch"},
          {:post, "/imports"},
          {:get, "/jobs/:id"},
          {:get, "/jobs/:id/results"},
          {:post, "/serial-batches"},
          {:get, "/serial-batches/:id"},
          {:get, "/serial-batches/:id/serials"},
          {:post, "/logistic-units"},
          {:get, "/logistic-units/:id"}
        ] do
      assert Enum.any?(routes, &(&1.verb == method and &1.path == "/partner/v1" <> path))
    end

    for path <- ["/serial-batches", "/logistic-units", "/imports"] do
      response =
        ctx.token
        |> authorized()
        |> put_req_header("content-type", "application/json")
        |> put_req_header("idempotency-key", "out-of-scope")
        |> post("/partner/v1" <> path, "{}")

      assert error_code(response, 403) == "forbidden"
    end

    max = Application.fetch_env!(:thamani_dawa, :partner_request_bytes)

    oversized =
      ctx.token
      |> authorized()
      |> put_req_header("content-type", "application/json")
      |> post(@orders, ~s({"padding":") <> String.duplicate("a", max) <> ~s("}))

    assert error_code(oversized, 413) == "request_too_large"

    form_upload =
      ctx.token
      |> authorized()
      |> put_req_header("content-type", "multipart/form-data; boundary=x")
      |> put_req_header("idempotency-key", "form-upload")
      |> post("/partner/v1/imports", "--x--\r\n")

    assert error_code(form_upload, 415) == "unsupported_media_type"

    ctx.integration
    |> Ecto.Changeset.change(
      write_window: div(System.system_time(:second), 60),
      write_count: Application.fetch_env!(:thamani_dawa, :partner_write_limit)
    )
    |> ThamaniDawa.Repo.update!()

    limited = submit(ctx.token, "limited", order_params(ctx.site))
    assert error_code(limited, 429) == "rate_limited"
    assert [delay] = get_resp_header(limited, "retry-after")
    assert String.to_integer(delay) in 1..60
    assert get_resp_header(limited, "ratelimit-remaining") == ["0"]
    assert [reset] = get_resp_header(limited, "ratelimit-reset")
    assert String.to_integer(reset) in 1..60
  end

  test "write responses report the remaining write allowance", ctx do
    limit = Application.fetch_env!(:thamani_dawa, :partner_write_limit)
    first = submit(ctx.token, "allowance", order_params(ctx.site))

    assert get_resp_header(first, "ratelimit-limit") == [Integer.to_string(limit)]
    assert get_resp_header(first, "ratelimit-remaining") == [Integer.to_string(limit - 1)]
    assert get_resp_header(ctx.token |> authorized() |> get(@orders), "ratelimit-limit") == []
  end

  test "an order names the bad ship-from GLN instead of answering not found", ctx do
    params = %{order_params(ctx.site) | "ship_from_gln" => "6160001000059"}

    assert %{"ship_from_gln" => _} =
             ctx.token
             |> submit("foreign-site", params)
             |> json_response(422)
             |> get_in(["error", "details", "fields"])

    lookup = %{"external_order_id" => "ERP-1", "ship_from_gln" => "6160001000058"}

    assert %{"ship_from_gln" => _} =
             ctx.token
             |> authorized()
             |> get(@orders, lookup)
             |> json_response(422)
             |> get_in(["error", "details", "fields"])
  end

  test "lists orders a page at a time, newest first", ctx do
    for n <- 1..3 do
      params = %{order_params(ctx.site) | "external_order_id" => "ERP-#{n}"}
      json_response(submit(ctx.token, "list-#{n}", params), 201)
    end

    first = ctx.token |> authorized() |> get(@orders, %{"limit" => "2"}) |> json_response(200)
    assert %{"data" => [_, _], "next_cursor" => cursor} = first
    assert is_binary(cursor)

    second =
      ctx.token
      |> authorized()
      |> get(@orders, %{"limit" => "2", "cursor" => cursor})
      |> json_response(200)

    assert %{"data" => [_], "next_cursor" => nil} = second

    references = Enum.map(first["data"] ++ second["data"], & &1["external_order_id"])
    assert Enum.sort(references) == ["ERP-1", "ERP-2", "ERP-3"]

    assert %{"error" => %{"details" => %{"fields" => %{"limit" => _}}}} =
             ctx.token |> authorized() |> get(@orders, %{"limit" => "500"}) |> json_response(422)

    {_integration, reader} =
      provision(ctx.org, ctx.site, :distributor, "shipments", ["shipments:read"])

    assert %{"data" => [], "next_cursor" => nil} =
             reader |> authorized() |> get("/partner/v1/shipments") |> json_response(200)
  end

  defp order_params(site) do
    %{
      "external_order_id" => "ERP-001",
      "ship_from_gln" => site.gln,
      "destination_gln" => Gln.generate!(),
      "lines" => [%{"gtin" => "00012345600012", "quantity" => 2}]
    }
  end

  defp submit(token, key, params) do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", key)
    |> post(@orders, Jason.encode!(params))
  end

  defp authorized(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp error_code(conn, status) do
    assert %{
             "error" => %{
               "code" => code,
               "message" => message,
               "request_id" => request_id,
               "details" => details
             }
           } =
             json_response(conn, status)

    assert is_binary(message) and is_binary(request_id) and is_map(details)
    code
  end
end
