defmodule ThamaniDawaWeb.Partner.V1.DirectoryEventsTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.{Partners, Repo}

  setup do
    org = organization_fixture(%{operating_models: [:distributor, :manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})

    {integration, token} =
      provision(org, site, :manufacturer, ~w(locations:read products:read gs1:read events:read))

    {:ok, org: org, site: site, integration: integration, token: token}
  end

  describe "GET /me and /locations" do
    test "describes the integration and only its scoped sites", ctx do
      _unscoped = site_fixture(%{organization_id: ctx.org.id, activities: [:manufacturing]})

      assert %{
               "data" => %{
                 "integration_id" => id,
                 "environment" => "production",
                 "role" => "manufacturer",
                 "grants" => grants,
                 "locations" => [%{"gln" => gln}]
               }
             } = get_json(ctx.token, "/partner/v1/me", 200)

      assert id == ctx.integration.id
      assert gln == ctx.site.gln
      assert "events:read" in grants

      assert %{"data" => [%{"gln" => ^gln, "activities" => activities}]} =
               get_json(ctx.token, "/partner/v1/locations", 200)

      assert "manufacturing" in activities
    end

    test "/me needs no grant but /locations does", ctx do
      {_integration, token} = provision(ctx.org, ctx.site, :manufacturer, ["jobs:read"], "bare")

      assert %{"data" => _} = get_json(token, "/partner/v1/me", 200)
      assert error_code(get_conn(token, "/partner/v1/locations"), 403) == "forbidden"
    end
  end

  describe "GET /products" do
    test "pages the organization's GTIN master and hides other tenants", ctx do
      for gtin <- ~w(00000000000017 00000000000024 00000000000031), do: product!(ctx.org, gtin)
      other = organization_fixture(%{operating_models: [:manufacturer]})
      product!(other, "09999999999994")

      assert %{"data" => products, "next_cursor" => nil} =
               get_json(ctx.token, "/partner/v1/products", 200)

      assert Enum.map(products, & &1["gtin"]) ==
               ["00000000000017", "00000000000024", "00000000000031"]

      assert %{"data" => %{"gtin" => "00000000000024"}} =
               get_json(ctx.token, "/partner/v1/products/00000000000024", 200)

      assert error_code(get_conn(ctx.token, "/partner/v1/products/09999999999994"), 404) ==
               "not_found"

      assert error_code(get_conn(ctx.token, "/partner/v1/products?cursor=bad!"), 422) ==
               "validation_failed"
    end

    test "finds a product under any GTIN spelling and returns GTIN-14", ctx do
      product!(ctx.org, "6164005056647")
      product!(ctx.org, "96385074")

      for path <- ~w(6164005056647 06164005056647) do
        assert %{"data" => %{"gtin" => "06164005056647"}} =
                 get_json(ctx.token, "/partner/v1/products/" <> path, 200)
      end

      assert %{"data" => %{"gtin" => "00000096385074"}} =
               get_json(ctx.token, "/partner/v1/products/96385074", 200)

      assert ["00000096385074", "06164005056647"] ==
               get_json(ctx.token, "/partner/v1/products", 200)["data"]
               |> Enum.map(& &1["gtin"])
               |> Enum.sort()

      for bad <- ~w(6164005056648 123 0306406152) do
        assert %{"error" => %{"details" => %{"fields" => %{"gtin" => _}}}} =
                 json_response(get_conn(ctx.token, "/partner/v1/products/" <> bad), 422)
      end
    end

    test "is not granted to distributor integrations", ctx do
      assert {:error, %Ecto.Changeset{}} =
               Partners.create_integration(ctx.org.id, %{
                 role: :distributor,
                 namespace: "dist",
                 site_ids: [ctx.site.id],
                 grants: ["products:read"]
               })
    end
  end

  describe "POST /gs1/parse" do
    test "parses element strings and bare SSCCs, rejects junk", ctx do
      assert %{
               "data" => %{
                 "gtin" => "09506000134352",
                 "serial" => "ABC123",
                 "expiry_date" => expiry
               }
             } =
               ctx.token
               |> post_json("/partner/v1/gs1/parse", %{
                 "scan" => "(01)09506000134352(17)271231(10)LOT1(21)ABC123"
               })
               |> json_response(200)

      assert expiry == "2027-12-31"

      assert %{"data" => %{"sscc" => "106141410000000019"}} =
               ctx.token
               |> post_json("/partner/v1/gs1/parse", %{"scan" => "106141410000000019"})
               |> json_response(200)

      assert error_code(post_json(ctx.token, "/partner/v1/gs1/parse", %{"scan" => "hello"}), 422) ==
               "validation_failed"

      assert error_code(post_json(ctx.token, "/partner/v1/gs1/parse", %{}), 422) ==
               "validation_failed"
    end

    test "rejects identifiers that fail GS1 check digits or AI rules, naming each", ctx do
      fields = fn scan ->
        ctx.token
        |> post_json("/partner/v1/gs1/parse", %{"scan" => scan})
        |> json_response(422)
        |> get_in(["error", "details", "fields"])
      end

      assert fields.("(01)06164005056648(10)" <> String.duplicate("A", 21)) == %{
               "scan.gtin" => "The GTIN (01) fails its check digit.",
               "scan.batch_no" => "The lot (10) must be 1 to 20 GS1 characters."
             }

      assert %{"scan.sscc" => _} = fields.("106164005000000002")
      assert %{"scan.sscc" => _} = fields.("(00)106164005000000002")

      assert %{"data" => %{"gtin" => "06164005056647", "batch_no" => "LOT-1"}} =
               ctx.token
               |> post_json("/partner/v1/gs1/parse", %{
                 "scan" => "(01)06164005056647(10)LOT-1(21)X1"
               })
               |> json_response(200)
    end

    test "GLN lookups tell a bad check digit from a definite miss", ctx do
      assert %{"error" => %{"details" => %{"fields" => %{"gln" => _}}}} =
               json_response(get_conn(ctx.token, "/partner/v1/gs1/gln/6160001000058"), 422)

      assert error_code(get_conn(ctx.token, "/partner/v1/gs1/gln/0000000000000"), 404) ==
               "not_found"
    end

    test "GLN lookups validate before reaching GS1", ctx do
      assert error_code(get_conn(ctx.token, "/partner/v1/gs1/gln/123"), 422) ==
               "validation_failed"

      assert %{"data" => %{"gln" => gln, "on_platform" => true}} =
               get_json(ctx.token, "/partner/v1/gs1/gln/#{ctx.site.gln}", 200)

      assert gln == ctx.site.gln
    end
  end

  describe "GET /events" do
    test "lists the tier's events newest first with partner states and filters", ctx do
      queued = event!(ctx.org, "manufacturer", "commissioning", %{status: "pending"})

      confirmed =
        event!(ctx.org, "manufacturer", "shipping", %{status: "accepted", http_status: 201})

      rejected =
        event!(ctx.org, "manufacturer", "packing", %{
          status: "rejected",
          http_status: 400,
          response: %{"detail" => "Unknown SGTIN"}
        })

      _other_tier = event!(ctx.org, "distributor", "shipping", %{status: "pending"})

      _other_org =
        event!(organization_fixture(), "manufacturer", "shipping", %{status: "pending"})

      assert %{"data" => events, "next_cursor" => nil} =
               get_json(ctx.token, "/partner/v1/events", 200)

      assert Enum.map(events, & &1["id"]) ==
               Enum.map([rejected, confirmed, queued], & &1.event_id)

      assert Enum.map(events, & &1["epcis_state"]) == ["rejected", "confirmed", "queued"]

      assert %{"rejection" => %{"source" => "ppb_hub", "reason" => "Unknown SGTIN"}} =
               hd(events)

      assert %{"data" => [%{"type" => "shipping"}]} =
               get_json(ctx.token, "/partner/v1/events?state=confirmed", 200)

      assert %{"data" => [%{"type" => "commissioning"}]} =
               get_json(ctx.token, "/partner/v1/events?type=commissioning", 200)

      assert %{"data" => %{"epcis" => %{"type" => "ObjectEvent"}}} =
               get_json(ctx.token, "/partner/v1/events/#{queued.event_id}", 200)

      assert error_code(get_conn(ctx.token, "/partner/v1/events?state=bogus"), 422) ==
               "validation_failed"

      assert error_code(get_conn(ctx.token, "/partner/v1/events/#{Ecto.UUID.generate()}"), 404) ==
               "not_found"
    end

    test "paginates with an opaque cursor", ctx do
      for _ <- 1..101, do: event!(ctx.org, "manufacturer", "commissioning", %{status: "pending"})

      assert %{"data" => first, "next_cursor" => cursor} =
               get_json(ctx.token, "/partner/v1/events", 200)

      assert length(first) == 100 and is_binary(cursor)

      assert %{"data" => [_last], "next_cursor" => nil} =
               get_json(ctx.token, "/partner/v1/events?cursor=#{cursor}", 200)
    end
  end

  defp provision(org, site, role, grants, namespace \\ "erp") do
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

  defp product!(org, gtin) do
    Repo.insert!(%Product{organization_id: org.id, gtin: gtin, name: "Product " <> gtin})
  end

  defp event!(org, tier, type, attrs) do
    Repo.insert!(
      struct!(
        %OutboxEvent{
          organization_id: org.id,
          event_id: Ecto.UUID.generate(),
          event_type: type,
          participant_tier: tier,
          payload: %{"type" => "ObjectEvent"},
          occurred_at: DateTime.utc_now(:second)
        },
        attrs
      )
    )
  end

  defp authorized(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
  defp get_conn(token, path), do: token |> authorized() |> get(path)
  defp get_json(token, path, status), do: token |> get_conn(path) |> json_response(status)

  defp post_json(token, path, body) do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end

  defp error_code(conn, status) do
    assert %{"error" => %{"code" => code, "request_id" => request_id}} =
             json_response(conn, status)

    assert is_binary(request_id)
    code
  end
end
