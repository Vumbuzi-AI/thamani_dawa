defmodule ThamaniDawaWeb.Partner.V1.WarehouseApiTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.{Distributor, Gln, Partners, Repo}
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Distributor.SerialReservation
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.InventoryDisposals.InventoryDisposal
  alias ThamaniDawa.Partners.{Order, Shipment}
  alias ThamaniDawa.Partners.Webhooks.Delivery

  @sscc "261640050560029314"
  @grants ~w(receipts:read receipts:write stock:read disposals:read disposals:write shipments:read shipments:write webhooks:manage)

  setup do
    org = distributor_organization_fixture()
    _user = distributor_user_fixture(%{organization_id: org.id})
    site = warehouse_fixture(org.id)

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "erp",
        site_ids: [site.id],
        grants: @grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    %{org: org, site: site, integration: integration, token: token}
  end

  describe "POST /receipts" do
    test "missing serials stay out of stock, are recorded and show on GET /receipts/:id", ctx do
      sscc = "261640050560029321"
      put_case(sscc, ["MS0001", "MS0002", "MS0003"])

      body = %{
        "ship_to_gln" => ctx.site.gln,
        "from_gln" => Gln.generate!(),
        "ssccs" => [sscc]
      }

      assert %{"error" => %{"details" => %{"fields" => %{"missing_serials.0" => _}}}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 Map.put(body, "missing_serials", ["NOPE"]),
                 "ms-bad"
               )
               |> json_response(422)

      assert %{"error" => %{"details" => %{"fields" => %{"missing_serials" => _}}}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 Map.put(body, "missing_serials", ["MS0001", "MS0002", "MS0003"]),
                 "ms-all"
               )
               |> json_response(422)

      conn =
        post_json(
          ctx.token,
          "/partner/v1/receipts",
          Map.put(body, "missing_serials", ["MS0002"]),
          "ms-1"
        )

      assert %{"data" => %{"id" => id, "missing_serials" => ["MS0002"]}} =
               json_response(conn, 201)

      assert get_resp_header(conn, "location") == ["/partner/v1/receipts/#{id}"]

      replay =
        post_json(
          ctx.token,
          "/partner/v1/receipts",
          Map.put(body, "missing_serials", ["MS0002"]),
          "ms-1"
        )

      assert json_response(replay, 201) == json_response(conn, 201)

      assert %{
               "data" => %{
                 "id" => ^id,
                 "lines" => [%{"sscc" => ^sscc, "lot" => "666999", "quantity" => 2}],
                 "missing" => [%{"serial" => "MS0002", "status" => "open", "quantity" => 1}]
               }
             } = get_json(ctx.token, "/partner/v1/receipts/#{id}", 200)

      assert %{"data" => [%{"units" => 2}]} =
               get_json(ctx.token, "/partner/v1/stock?site_gln=#{ctx.site.gln}", 200)

      assert get_json(ctx.token, "/partner/v1/receipts/999999999", 404)
    end

    test "receives an SSCC delivery once, then stock shows it", ctx do
      put_case(@sscc, "000001")
      body = %{"ship_to_gln" => ctx.site.gln, "ssccs" => [@sscc]}

      assert %{"error" => %{"details" => %{"fields" => %{"from_gln" => _}}}} =
               ctx.token
               |> post_json("/partner/v1/receipts", body, "no-origin")
               |> json_response(422)

      assert %{"error" => %{"details" => %{"fields" => %{"from_gln" => _}}}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 Map.put(body, "from_gln", "6164001000014"),
                 "bad"
               )
               |> json_response(422)

      body = Map.put(body, "from_gln", Gln.generate!())
      first = post_json(ctx.token, "/partner/v1/receipts", body, "rcpt-1")
      assert %{"data" => %{"number" => number, "ssccs" => [@sscc]}} = json_response(first, 201)

      assert json_response(post_json(ctx.token, "/partner/v1/receipts", body, "rcpt-1"), 201) ==
               json_response(first, 201)

      assert %{
               "data" => [
                 %{"lot" => "666999", "units" => 1, "batch_id" => batch_id, "gtin" => gtin}
               ],
               "next_cursor" => nil
             } = get_json(ctx.token, "/partner/v1/stock?site_gln=#{ctx.site.gln}", 200)

      assert is_binary(number) and is_integer(batch_id)
      assert gtin =~ ~r/\A\d{14}\z/

      past_end = ThamaniDawa.Partners.Cursor.encode(100)

      assert %{"data" => [], "next_cursor" => nil} =
               get_json(
                 ctx.token,
                 "/partner/v1/stock?site_gln=#{ctx.site.gln}&cursor=#{past_end}",
                 200
               )

      assert %{"error" => %{"details" => %{"fields" => %{"cursor" => _}}}} =
               get_json(ctx.token, "/partner/v1/stock?site_gln=#{ctx.site.gln}&cursor=bad!", 422)

      assert %{
               "data" => %{
                 "kind" => "unit",
                 "batch" => "666999",
                 "batch_id" => ^batch_id,
                 "expiry_date" => "2033-12-08"
               }
             } =
               ctx.token
               |> post_json(
                 "/partner/v1/stock/resolve",
                 %{"site_gln" => ctx.site.gln, "scan" => "(01)06164005056425(21)000001"},
                 "resolve-unit"
               )
               |> json_response(200)

      assert %{"error" => %{"details" => %{"reason" => "already_received"}}} =
               ctx.token
               |> post_json("/partner/v1/receipts", body, "rcpt-2")
               |> json_response(409)

      for {extra, field} <- [
            {%{"consignment_id" => 1}, "consignment_id"},
            {%{"note" => "x"}, "note"}
          ] do
        assert %{"error" => %{"details" => %{"fields" => %{^field => _}}}} =
                 ctx.token
                 |> post_json("/partner/v1/receipts", Map.merge(body, extra), "rcpt-#{field}")
                 |> json_response(422)
      end

      assert %{"error" => %{"details" => %{"fields" => %{"consignment_id" => _}}}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 %{"ship_to_gln" => ctx.site.gln, "consignment_id" => "7"},
                 "rcpt-string"
               )
               |> json_response(422)
    end

    test "validates SSCCs before touching GS1 and refuses unknown ones", ctx do
      assert %{"error" => %{"code" => "validation_failed", "details" => %{"fields" => f}}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 %{"ship_to_gln" => ctx.site.gln, "ssccs" => ["123"]},
                 "k1"
               )
               |> json_response(422)

      assert Map.has_key?(f, "ssccs.0")

      assert %{"error" => %{"code" => "validation_failed"}} =
               ctx.token
               |> post_json(
                 "/partner/v1/receipts",
                 %{"ship_to_gln" => ctx.site.gln, "ssccs" => [@sscc]},
                 "k2"
               )
               |> json_response(422)

      assert %{"data" => []} =
               get_json(
                 ctx.token,
                 "/partner/v1/receipts/incoming?ship_to_gln=#{ctx.site.gln}",
                 200
               )
    end
  end

  describe "POST /disposals" do
    test "submits an expiry write-off for admin approval", ctx do
      put_case(@sscc, "000002")

      ctx.token
      |> post_json(
        "/partner/v1/receipts",
        %{"ship_to_gln" => ctx.site.gln, "ssccs" => [@sscc], "from_gln" => Gln.generate!()},
        "r"
      )
      |> json_response(201)

      batch = Repo.one!(from b in Batch, where: b.site_id == ^ctx.site.id)
      Repo.update!(Ecto.Changeset.change(batch, expiry_date: Date.add(Date.utc_today(), -1)))

      body = %{
        "site_gln" => ctx.site.gln,
        "kind" => "expiry",
        "reason" => "Expired on shelf",
        "items" => [%{"batch_id" => batch.id, "quantity" => batch.remaining_quantity}]
      }

      response = post_json(ctx.token, "/partner/v1/disposals", body, "d1")

      assert %{"data" => %{"id" => id, "status" => "pending", "kind" => "expiry"}} =
               json_response(response, 201)

      assert %InventoryDisposal{status: :pending} = Repo.get!(InventoryDisposal, id)

      assert %{"data" => %{"id" => ^id}} = get_json(ctx.token, "/partner/v1/disposals/#{id}", 200)

      partial = %{body | "items" => [%{"batch_id" => batch.id, "quantity" => 99}]}

      assert %{"error" => %{"code" => "validation_failed"}} =
               ctx.token
               |> post_json("/partner/v1/disposals", partial, "d2")
               |> json_response(422)

      assert %{
               "error" => %{
                 "code" => "state_conflict",
                 "details" => %{
                   "reason" => "pending_disposal",
                   "item" => "items.0",
                   "disposal_id" => ^id
                 }
               }
             } =
               ctx.token
               |> post_json("/partner/v1/disposals", body, "d3")
               |> json_response(409)

      assert Repo.aggregate(InventoryDisposal, :count) == 1
    end
  end

  describe "POST /shipments/{id}/cancel" do
    test "releases reservations, frees the order and notifies once", ctx do
      {:ok, _endpoint, _secret} =
        Partners.Webhooks.create_endpoint(ctx.integration, %{
          "url" => "https://erp.example.com/hooks",
          "event_types" => ["shipment.cancelled"]
        })

      shipment = partner_shipment!(ctx, "confirmed")

      domain =
        Repo.insert!(%Distributor.Shipment{
          organization_id: ctx.org.id,
          partner_shipment_id: shipment.id,
          reference: "P-" <> shipment.id,
          order_number: "ERP-1",
          origin_gln: ctx.site.gln,
          destination_gln: ctx.site.gln,
          status: "submitted"
        })

      Repo.insert!(%SerialReservation{
        organization_id: ctx.org.id,
        shipment_id: domain.id,
        barcode: "06141410000012",
        serial: "S1"
      })

      cancel = fn key ->
        post_json(ctx.token, "/partner/v1/shipments/#{shipment.id}/cancel", %{}, key)
      end

      assert %{"data" => %{"physical_state" => "cancelled"}} = json_response(cancel.("c1"), 200)
      assert json_response(cancel.("c2"), 200)

      assert Repo.all(SerialReservation) == []
      assert %Distributor.Shipment{status: "rejected"} = Repo.reload!(domain)
      assert [%Delivery{event_type: "shipment.cancelled"}] = Repo.all(Delivery)
    end

    test "is refused while allocation runs or after dispatch", ctx do
      queued = partner_shipment!(ctx, "queued")
      dispatched = partner_shipment!(ctx, "confirmed", "dispatched")

      assert %{"error" => %{"code" => "allocation_in_progress"}} =
               ctx.token
               |> post_json("/partner/v1/shipments/#{queued.id}/cancel", %{}, "q")
               |> json_response(409)

      assert %{"error" => %{"code" => "state_conflict"}} =
               ctx.token
               |> post_json("/partner/v1/shipments/#{dispatched.id}/cancel", %{}, "d")
               |> json_response(409)
    end
  end

  defp partner_shipment!(ctx, allocation_state, physical_state \\ "awaiting_dispatch") do
    order =
      Repo.insert!(%Order{
        integration_id: ctx.integration.id,
        site_id: ctx.site.id,
        external_order_id: "ERP-#{System.unique_integer([:positive])}",
        ship_from_gln: ctx.site.gln,
        destination_gln: ctx.site.gln,
        lines: [%{"gtin" => "06141410000012", "quantity" => 1}]
      })

    Repo.insert!(%Shipment{
      order_id: order.id,
      integration_id: ctx.integration.id,
      site_id: ctx.site.id,
      external_shipment_id: "SHIP-#{System.unique_integer([:positive])}",
      manifest: %{"parcels" => []},
      allocation_state: allocation_state,
      physical_state: physical_state
    })
  end

  defp put_case(sscc, serial) when is_binary(serial), do: put_case(sscc, [serial])

  defp put_case(sscc, serials) do
    MemberApiStub.put_contents(sscc, [
      %{
        "gtin" => "6164005056425",
        "name" => "CerealBox",
        "batches" => [
          %{
            "batch" => "666999",
            "production_date" => "2026-12-02",
            "expiry_date" => "2033-12-08",
            "serials" => Enum.map(serials, &%{"serial" => &1})
          }
        ]
      }
    ])
  end

  defp authorized(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp get_json(token, path, status),
    do: token |> authorized() |> get(path) |> json_response(status)

  defp post_json(token, path, body, key) do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", key)
    |> post(path, Jason.encode!(body))
  end
end
