defmodule ThamaniDawaWeb.Partner.V1.TestModeTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  import Ecto.Query

  alias ThamaniDawa.{Gln, Partners, Repo}
  alias ThamaniDawa.Partners.{ApiRequest, Order}

  @orders "/partner/v1/orders"

  setup do
    org = organization_fixture(%{operating_models: [:distributor]})
    site = site_fixture(%{organization_id: org.id, activities: [:distribution]})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "erp",
        site_ids: [site.id],
        grants: ["orders:read", "orders:write", "gs1:read"]
      })

    {:ok, live} = Partners.issue_credential(integration.id, :live)
    {:ok, test} = Partners.issue_credential(integration.id, :test)
    {:ok, site: site, integration: integration, live: live, test_key: test}
  end

  test "keys are issued with a prefix per mode and authenticate as that mode", ctx do
    assert "td_live_" <> _ = ctx.live
    assert "td_test_" <> _ = ctx.test_key
    assert {:ok, %{mode: :live}} = Partners.authenticate(ctx.live)
    assert {:ok, %{mode: :test}} = Partners.authenticate(ctx.test_key)

    # A test secret cannot be passed off as a live key, or the other way round.
    "td_test_" <> rest = ctx.test_key
    assert {:error, :unauthorized} = Partners.authenticate("td_live_" <> rest)
  end

  test "a test write returns the real response but saves nothing", ctx do
    response = submit(ctx.test_key, "order-1", order_params(ctx.site))

    assert %{"data" => %{"id" => _id, "state" => "open"}} = json_response(response, 201)
    assert get_resp_header(response, "thamani-mode") == ["test"]
    assert Repo.aggregate(Order, :count) == 0
  end

  test "a test write still fails validation like a live one", ctx do
    params = Map.put(order_params(ctx.site), "lines", [])

    assert %{"error" => %{"code" => "validation_failed"}} =
             json_response(submit(ctx.test_key, "order-1", params), 422)
  end

  test "a test key reads real data", ctx do
    %{"data" => %{"id" => id}} =
      json_response(submit(ctx.live, "order-1", order_params(ctx.site)), 201)

    conn = ctx.test_key |> authorized() |> get(@orders <> "/" <> id)

    assert %{"data" => %{"id" => ^id}} = json_response(conn, 200)
    assert get_resp_header(conn, "thamani-mode") == ["test"]
  end

  test "every call is logged against the key that made it", ctx do
    submit(ctx.test_key, "order-1", order_params(ctx.site))

    ctx.live
    |> authorized()
    |> get(@orders <> "?external_order_id=x&ship_from_gln=#{ctx.site.gln}")

    "td_test_" <> rest = ctx.test_key
    [test_id, _] = String.split(rest, ".")
    "td_live_" <> rest = ctx.live
    [live_id, _] = String.split(rest, ".")

    assert [%{mode: :test, method: "POST", status: 201}] =
             Repo.all(from r in ApiRequest, where: r.credential_id == ^test_id)

    usage =
      Partners.usage_by_credential(
        [test_id, live_id],
        DateTime.add(DateTime.utc_now(), -60)
      )

    assert usage[test_id] == %{total: 1, writes: 1, errors: 0}
    assert usage[live_id].total == 1
    assert usage[live_id].writes == 0
  end

  test "GLN search through GS1 needs at least two characters", ctx do
    conn = ctx.test_key |> authorized() |> get("/partner/v1/gs1/glns?q=a")

    assert %{"error" => %{"code" => "validation_failed", "details" => %{"fields" => %{"q" => _}}}} =
             json_response(conn, 422)
  end

  defp order_params(site) do
    %{
      "external_order_id" => "ERP-001",
      "ship_from_gln" => site.gln,
      "destination_gln" => Gln.generate!(),
      "lines" => [%{"gtin" => "00012345600012", "quantity" => 2}]
    }
  end

  test "with account test mode on, a live key runs as a test call", ctx do
    Repo.update_all(
      from(o in ThamaniDawa.Organizations.Organization,
        where: o.id == ^ctx.integration.organization_id
      ),
      set: [partner_test_mode: true]
    )

    response = submit(ctx.live, "order-1", order_params(ctx.site))

    assert %{"data" => %{"state" => "open"}} = json_response(response, 201)
    assert get_resp_header(response, "thamani-mode") == ["test"]
    assert Repo.aggregate(Order, :count) == 0

    me = ctx.live |> authorized() |> get("/partner/v1/me") |> json_response(200)
    assert %{"data" => %{"mode" => "test", "test_mode" => true}} = me
  end

  test "account test mode affects only that account", ctx do
    other = organization_fixture(%{operating_models: [:distributor]})

    Repo.update_all(from(o in ThamaniDawa.Organizations.Organization, where: o.id == ^other.id),
      set: [partner_test_mode: true]
    )

    assert {:ok, %{mode: :live}} = Partners.authenticate(ctx.live)
  end

  defp submit(token, key, params) do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", key)
    |> post(@orders, Jason.encode!(params))
  end

  defp authorized(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
end
