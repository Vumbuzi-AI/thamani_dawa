defmodule ThamaniDawa.Partners.IdempotencyTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias ThamaniDawa.{Partners, Repo}
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.{Idempotency, Integration, Order}

  setup do
    {org, site, destination, integration} =
      Sandbox.unboxed_run(Repo, fn ->
        org = distributor_organization_fixture()
        site = warehouse_fixture(org.id)
        destination = warehouse_fixture(org.id)

        {:ok, integration} =
          Partners.create_integration(org.id, %{
            namespace: "race-test",
            role: :distributor,
            site_ids: [site.id],
            grants: ["orders:write"]
          })

        {org, site, destination, integration}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.delete_all(from key in Idempotency, where: key.integration_id == ^integration.id)
        Repo.delete_all(from order in Order, where: order.integration_id == ^integration.id)
        Repo.delete_all(from owner in Integration, where: owner.id == ^integration.id)
        Repo.delete!(Repo.get!(Organization, org.id))
      end)
    end)

    %{integration: integration, site: site, destination: destination}
  end

  test "independent connections replay equal requests and reject a conflicting first-use race",
       ctx do
    supervisor = start_supervised!(Task.Supervisor)
    same = params(ctx, "EQUAL")
    [first, second] = race(supervisor, ctx.integration, "same", [same, same])
    assert {:ok, {201, %{"data" => %{"id" => _id}}, _location}} = first
    assert first == second

    results =
      race(supervisor, ctx.integration, "different", [params(ctx, "LEFT"), params(ctx, "RIGHT")])

    assert Enum.count(results, &match?({:ok, {201, _, _}}, &1)) == 1
    assert {:error, :idempotency_conflict} in results

    Sandbox.unboxed_run(Repo, fn ->
      assert Repo.aggregate(
               from(o in Order, where: o.integration_id == ^ctx.integration.id),
               :count
             ) == 2

      assert Repo.aggregate(
               from(k in Idempotency, where: k.integration_id == ^ctx.integration.id),
               :count
             ) == 2
    end)
  end

  defp race(supervisor, integration, key, payloads) do
    tasks =
      Enum.map(payloads, fn payload ->
        Task.Supervisor.async_nolink(supervisor, fn ->
          Sandbox.unboxed_run(Repo, fn ->
            receive do
              :submit -> Order.create(integration, key, payload)
            end
          end)
        end)
      end)

    Enum.each(tasks, &send(&1.pid, :submit))
    Task.await_many(tasks, 15_000)
  end

  defp params(ctx, reference) do
    %{
      "external_order_id" => reference,
      "ship_from_gln" => ctx.site.gln,
      "destination_gln" => ctx.destination.gln,
      "lines" => [%{"gtin" => "00012345600012", "quantity" => 1}]
    }
  end
end
