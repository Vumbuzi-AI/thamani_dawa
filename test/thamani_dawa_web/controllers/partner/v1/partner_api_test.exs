defmodule ThamaniDawaWeb.Partner.V1.PartnerAPITest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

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

    assert %{"data" => %{"id" => id, "state" => "draft", "lines" => [%{"quantity" => 2}]}} =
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
               authorized(ctx.token) |> get(path) |> json_response(200)
    end
  end

  test "rotation preserves draft identity, while the revoked key cannot authenticate", ctx do
    params = order_params(ctx.site)
    created = json_response(submit(ctx.token, "order-1", params), 201)
    {:ok, replacement} = Partners.issue_credential(ctx.integration.id)
    ["tdp_" <> id, _secret] = String.split(ctx.token, ".")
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

    assert error_code(authorized(manufacturer_token) |> get(@orders <> "/" <> id), 404) ==
             "not_found"

    assert %{"data" => %{"id" => manufacturer_id}} =
             json_response(
               submit(manufacturer_token, "order-1", order_params(manufacturer_site)),
               201
             )

    refute manufacturer_id == id

    other_site = site_fixture(%{organization_id: ctx.org.id, activities: [:distribution]})
    assert error_code(submit(ctx.token, "order-2", order_params(other_site)), 404) == "not_found"

    assert error_code(submit(ctx.token, "order-3", Map.put(params, "organization_id", 1)), 422) ==
             "validation_failed"
  end

  test "returns the error envelope for invalid auth, scope, JSON and keys", ctx do
    assert error_code(get(build_conn(), @orders <> "/guess"), 401) == "unauthorized"
    assert error_code(authorized(ctx.token) |> get(@orders <> "/guess"), 404) == "not_found"

    malformed =
      authorized(ctx.token)
      |> put_req_header("content-type", "application/json")
      |> post(@orders, "{bad")

    assert error_code(malformed, 400) == "malformed_input"

    assert error_code(
             authorized(ctx.token)
             |> put_req_header("content-type", "application/json")
             |> post(@orders, Jason.encode!(order_params(ctx.site))),
             400
           ) == "idempotency_key_required"

    {_integration, read_only} =
      provision(ctx.org, ctx.site, :distributor, "read", ["orders:read"])

    assert error_code(submit(read_only, "order-1", order_params(ctx.site)), 403) == "forbidden"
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
        authorized(ctx.token)
        |> put_req_header("content-type", "application/json")
        |> put_req_header("idempotency-key", "out-of-scope")
        |> post("/partner/v1" <> path, "{}")

      assert error_code(response, 403) == "forbidden"
    end

    max = Application.fetch_env!(:thamani_dawa, :partner_request_bytes)

    oversized =
      authorized(ctx.token)
      |> put_req_header("content-type", "application/json")
      |> post(@orders, ~s({"padding":") <> String.duplicate("a", max) <> ~s("}))

    assert error_code(oversized, 413) == "request_too_large"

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
    authorized(token)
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
