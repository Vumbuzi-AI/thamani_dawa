defmodule ThamaniDawa.Partners.IdempotencyPrunerTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Idempotency, IdempotencyPruner}

  test "keys older than the retention window are deleted, newer ones kept" do
    org = organization_fixture(%{operating_models: [:distributor]})
    site = site_fixture(%{organization_id: org.id, activities: [:distribution]})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "erp",
        site_ids: [site.id],
        grants: ["orders:read"]
      })

    now = DateTime.utc_now(:second)

    insert = fn key, age_days ->
      Repo.insert!(%Idempotency{
        integration_id: integration.id,
        operation: "webhook.create",
        key: key,
        digest: <<0>>,
        status: 201,
        body: %{},
        inserted_at: DateTime.add(now, -age_days * 86_400),
        updated_at: now
      })
    end

    insert.("old", IdempotencyPruner.retention_days() + 1)
    insert.("recent", IdempotencyPruner.retention_days() - 1)

    assert IdempotencyPruner.prune(now) == 1
    assert Repo.all(from k in Idempotency, select: k.key) == ["recent"]
  end
end
