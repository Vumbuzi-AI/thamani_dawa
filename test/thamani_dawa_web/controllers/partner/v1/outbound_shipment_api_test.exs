defmodule ThamaniDawaWeb.Partner.V1.OutboundShipmentApiTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Partners

  setup do
    org = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: org.id})
    warehouse = warehouse_fixture(org.id)
    elsewhere = warehouse_fixture(org.id)

    %{
      org: org,
      user: user,
      warehouse: warehouse,
      elsewhere: elsewhere,
      token: provision(org, [warehouse.id], ~w(shipments:read))
    }
  end

  test "lists and fetches portal shipments leaving the integration's sites", ctx do
    first = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.warehouse})
    second = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.warehouse})
    _other_site = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.elsewhere})

    assert %{"data" => [page_one], "next_cursor" => cursor} =
             ctx.token |> get_json("/partner/v1/outbound-shipments?limit=1") |> json_response(200)

    assert %{"data" => [page_two], "next_cursor" => nil} =
             ctx.token
             |> get_json("/partner/v1/outbound-shipments?limit=1&cursor=#{cursor}")
             |> json_response(200)

    assert Enum.sort([page_one["id"], page_two["id"]]) ==
             Enum.sort(["distributor-#{first.id}", "distributor-#{second.id}"])

    assert %{"data" => %{"id" => id, "source" => "distributor", "status" => "draft"}} =
             ctx.token
             |> get_json("/partner/v1/outbound-shipments/distributor-#{first.id}")
             |> json_response(200)

    assert id == "distributor-#{first.id}"

    assert %{"data" => []} =
             ctx.token
             |> get_json("/partner/v1/outbound-shipments?status=shipped")
             |> json_response(200)
  end

  test "other sites, other sources and malformed ids are not found", ctx do
    other = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.elsewhere})

    for id <- ["distributor-#{other.id}", "manufacturer-#{other.id}", "#{other.id}", "x-1"] do
      assert ctx.token
             |> get_json("/partner/v1/outbound-shipments/#{id}")
             |> json_response(404)
    end
  end

  test "a bad cursor is a validation error", ctx do
    assert %{"error" => %{"code" => "validation_failed"}} =
             ctx.token
             |> get_json("/partner/v1/outbound-shipments?cursor=nope")
             |> json_response(422)
  end

  defp provision(org, site_ids, grants) do
    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "wms",
        site_ids: site_ids,
        grants: grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    token
  end

  defp get_json(token, path) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> get(path)
  end
end
