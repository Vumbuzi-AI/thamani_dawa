defmodule ThamaniDawa.WorkersCoverageTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Grp
  alias ThamaniDawa.Grp.GlnVerificationWorker
  alias ThamaniDawa.Grp.PrefixVerificationWorker
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Kmlttb
  alias ThamaniDawa.Kmlttb.VerificationWorker, as: KmlttbVerificationWorker
  alias ThamaniDawa.Manufacturing.IdentifierAllocationWorker
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Ppb
  alias ThamaniDawa.Ppb.VerificationWorker, as: PpbVerificationWorker
  alias ThamaniDawa.Repo

  describe "Grp.GlnVerificationWorker" do
    test "marks an active site GLN as verified" do
      site = site_fixture()
      assert is_nil(site.gln_verified_at)

      assert {:ok, _} = GlnVerificationWorker.perform(gln_job(site.id))

      updated = Repo.reload!(site)
      assert updated.gln_verified_at
      assert updated.gln_verification_source == "GS1 GRP"
    end

    test "leaves an inactive site GLN untouched" do
      site = site_fixture() |> set_gln("9996141000454")

      assert :ok = GlnVerificationWorker.perform(gln_job(site.id))

      updated = Repo.reload!(site)
      assert is_nil(updated.gln_verified_at)
      assert is_nil(updated.gln_verification_source)
    end

    test "leaves an unregistered site GLN untouched" do
      site = site_fixture() |> set_gln("0000000000000")

      assert :ok = GlnVerificationWorker.perform(gln_job(site.id))

      assert is_nil(Repo.reload!(site).gln_verified_at)
    end

    test "skips a site without a GLN" do
      site = site_fixture() |> set_gln(nil)

      assert :ok = GlnVerificationWorker.perform(gln_job(site.id))

      assert is_nil(Repo.reload!(site).gln_verified_at)
    end

    test "skips an organization record without a GLN" do
      organization = organization_fixture()

      assert :ok =
               GlnVerificationWorker.perform(gln_job(organization.id, "organization"))

      assert is_nil(Repo.reload!(organization).gln_verified_at)
    end

    test "leaves an inactive organization GLN untouched" do
      organization = organization_fixture() |> set_gln("9996141000454")

      assert :ok =
               GlnVerificationWorker.perform(gln_job(organization.id, "organization"))

      assert is_nil(Repo.reload!(organization).gln_verified_at)
    end

    test "returns an error when the registry is unavailable" do
      site = site_fixture()

      with_unavailable_registry(Grp, fn ->
        assert {:error, :grp_unavailable} = GlnVerificationWorker.perform(gln_job(site.id))
      end)

      assert is_nil(Repo.reload!(site).gln_verified_at)
    end

    test "raises when the referenced site does not exist" do
      assert_raise Ecto.NoResultsError, fn ->
        GlnVerificationWorker.perform(gln_job(-1))
      end
    end
  end

  describe "Grp.PrefixVerificationWorker" do
    test "marks an active prefix as verified" do
      prefix = prefix_fixture("0614141")

      assert {:ok, _} = PrefixVerificationWorker.perform(prefix_job(prefix.id))

      updated = Repo.reload!(prefix)
      assert updated.verification_status == :verified
      assert updated.verified_at
    end

    test "marks an inactive prefix as failed" do
      prefix = prefix_fixture("9996141")

      assert {:ok, _} = PrefixVerificationWorker.perform(prefix_job(prefix.id))

      updated = Repo.reload!(prefix)
      assert updated.verification_status == :failed
      assert is_nil(updated.verified_at)
    end

    test "marks an unregistered prefix as failed" do
      prefix = prefix_fixture("0000000")

      assert {:ok, _} = PrefixVerificationWorker.perform(prefix_job(prefix.id))

      updated = Repo.reload!(prefix)
      assert updated.verification_status == :failed
      assert is_nil(updated.verified_at)
    end

    test "ignores a prefix row that no longer exists" do
      assert :ok = PrefixVerificationWorker.perform(prefix_job(-1))
    end

    test "returns an error when the registry is unavailable" do
      prefix = prefix_fixture("0614141")

      with_unavailable_registry(Grp, fn ->
        assert {:error, :grp_unavailable} =
                 PrefixVerificationWorker.perform(prefix_job(prefix.id))
      end)

      updated = Repo.reload!(prefix)
      assert updated.verification_status == :pending
      assert is_nil(updated.verified_at)
    end
  end

  describe "Kmlttb.VerificationWorker" do
    test "marks a uniquely matched lab licence as verified" do
      site = kmlttb_site()

      assert {:ok, _} = KmlttbVerificationWorker.perform(site_job(site))

      updated = Repo.reload!(site)
      assert updated.kmlttb_verification_status == :verified
      assert updated.kmlttb_verified_at
      assert updated.kmlttb_license_valid_till == ~D[2026-12-31]
      assert updated.kmlttb_verification_source == "KMLTTB Registry"
    end

    test "skips a site that does not need a KMLTTB licence" do
      site = kmlttb_site(%{activities: [:pharmacy]})

      assert :ok = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :pending
    end

    test "skips a lab site with no facility name" do
      site = kmlttb_site(%{kmlttb_facility_name: nil})

      assert :ok = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :pending
    end

    test "skips a lab site with an empty facility name" do
      site = kmlttb_site() |> change(kmlttb_facility_name: "") |> Repo.update!()

      assert :ok = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :pending
    end

    test "skips a lab site with no licence number" do
      site = kmlttb_site(%{kmlttb_license_number: ""})

      assert :ok = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :pending
    end

    test "marks an inactive lab licence as failed" do
      site =
        kmlttb_site(%{
          kmlttb_facility_name: "Inactive Lab",
          kmlttb_license_number: "L 03000/26"
        })

      assert {:ok, _} = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :failed
    end

    test "marks an ambiguous lab licence as failed" do
      site =
        kmlttb_site(%{
          kmlttb_facility_name: "Ambiguous Lab",
          kmlttb_license_number: "L 02000/26"
        })

      assert {:ok, _} = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :failed
    end

    test "marks an unknown lab facility as failed" do
      site = kmlttb_site(%{kmlttb_facility_name: "Nonexistent Lab"})

      assert {:ok, _} = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :failed
    end

    test "marks a mismatched lab licence as failed" do
      site = kmlttb_site(%{kmlttb_license_number: "L 99999/26"})

      assert {:ok, _} = KmlttbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).kmlttb_verification_status == :failed
    end

    test "returns an error when the lab registry is unavailable" do
      site = kmlttb_site()

      with_unavailable_registry(Kmlttb, fn ->
        assert {:error, :kmlttb_unavailable} =
                 KmlttbVerificationWorker.perform(site_job(site))
      end)

      assert Repo.reload!(site).kmlttb_verification_status == :pending
    end
  end

  describe "Ppb.VerificationWorker" do
    test "marks a uniquely matched pharmacy licence as verified" do
      site = ppb_site()

      assert {:ok, _} = PpbVerificationWorker.perform(site_job(site))

      updated = Repo.reload!(site)
      assert updated.ppb_verification_status == :verified
      assert updated.ppb_verified_at
      assert updated.ppb_license_valid_till == ~D[2026-12-31]
      assert updated.ppb_verification_source == "PPB Registry"
    end

    test "skips a site with no PPB-licensable activity" do
      site = ppb_site(%{activities: [:laboratory]})

      assert :ok = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :pending
    end

    test "skips a pharmacy site with no facility name" do
      site = ppb_site(%{ppb_facility_name: nil})

      assert :ok = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :pending
    end

    test "skips a pharmacy site with an empty licence number" do
      site = ppb_site() |> change(license_number: "") |> Repo.update!()

      assert :ok = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :pending
    end

    test "skips a pharmacy site with no licence number" do
      site = ppb_site(%{license_number: ""})

      assert :ok = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :pending
    end

    test "marks an inactive pharmacy licence as failed" do
      site =
        ppb_site(%{
          ppb_facility_name: "Inactive Pharmacy",
          license_number: "GH4XXXX3333"
        })

      assert {:ok, _} = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :failed
    end

    test "marks an ambiguous pharmacy licence as failed" do
      site =
        ppb_site(%{
          ppb_facility_name: "Ambiguous Pharmacy",
          license_number: "CD2XXXX1111"
        })

      assert {:ok, _} = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :failed
    end

    test "marks an unknown pharmacy facility as failed" do
      site = ppb_site(%{ppb_facility_name: "Nonexistent Facility"})

      assert {:ok, _} = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :failed
    end

    test "marks a mismatched pharmacy licence as failed" do
      site = ppb_site(%{license_number: "ZZ9XXXX0000"})

      assert {:ok, _} = PpbVerificationWorker.perform(site_job(site))

      assert Repo.reload!(site).ppb_verification_status == :failed
    end

    test "returns an error when the pharmacy registry is unavailable" do
      site = ppb_site()

      with_unavailable_registry(Ppb, fn ->
        assert {:error, :ppb_unavailable} = PpbVerificationWorker.perform(site_job(site))
      end)

      assert Repo.reload!(site).ppb_verification_status == :pending
    end
  end

  describe "Manufacturing.IdentifierAllocationWorker" do
    test "allocates a prepared generation operation" do
      {operation, _batch} = operation_fixture()

      assert :ok = IdentifierAllocationWorker.perform(operation_job(operation.id))

      assert Repo.reload!(operation).status == "completed"
    end

    test "treats a non-actionable operation as a successful no-op" do
      {operation, _batch} = operation_fixture()

      operation = Repo.update!(change(operation, status: "reconciliation_required"))

      assert :ok = IdentifierAllocationWorker.perform(operation_job(operation.id))

      assert Repo.reload!(operation).status == "reconciliation_required"
    end

    test "propagates a failed allocation claim" do
      {operation, batch} = operation_fixture()

      batch
      |> change(manufacturing_completed_at: DateTime.utc_now() |> DateTime.truncate(:second))
      |> Repo.update!()

      assert {:cancel, :batch_completed} =
               IdentifierAllocationWorker.perform(operation_job(operation.id))
    end

    test "leaves an operation awaiting reconciliation when GS1 is unavailable" do
      {operation, _batch} = operation_fixture()
      MemberApiStub.fail_next(:unavailable)

      assert :ok = IdentifierAllocationWorker.perform(operation_job(operation.id))

      assert Repo.reload!(operation).status == "needs_attention"
    end
  end

  defp gln_job(id, record \\ "site") do
    %Oban.Job{args: %{"record" => record, "id" => id}}
  end

  defp prefix_job(id), do: %Oban.Job{args: %{"organization_gs1_prefix_id" => id}}
  defp site_job(site), do: %Oban.Job{args: %{"site_id" => site.id}}
  defp operation_job(id), do: %Oban.Job{args: %{"operation_id" => id}}

  defp set_gln(record, gln) do
    record |> change(gln: gln) |> Repo.update!()
  end

  defp prefix_fixture(prefix) do
    organization = organization_fixture()
    {:ok, prefix} = Organizations.add_gs1_prefix(organization, %{prefix: prefix})
    prefix
  end

  defp kmlttb_site(overrides \\ %{}) do
    site_fixture(
      Map.merge(
        %{
          activities: [:laboratory],
          kmlttb_facility_name: "Unique Lab",
          kmlttb_license_number: "L 01000/26"
        },
        overrides
      )
    )
  end

  defp ppb_site(overrides \\ %{}) do
    site_fixture(
      Map.merge(
        %{
          activities: [:pharmacy],
          ppb_facility_name: "Unique Pharmacy",
          license_number: "AB1XXXX9999"
        },
        overrides
      )
    )
  end

  defp operation_fixture do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    product = manufacturer_product_fixture(organization.id)

    attrs = %{
      "batch_no" => "WORKERS-#{System.unique_integer([:positive])}",
      "production_date" => "2026-01-05",
      "expiry_date" => "2027-01-05",
      "pack_quantity" => "4",
      "packs_per_shipper" => "2",
      "from_gln" => site.gln,
      "from_company_name" => "Test Origin Company",
      "from_address" => "Test Origin Address"
    }

    assert {:ok, %{batch: batch, operation: operation}} =
             Operations.prepare_generation(organization.id, product.id, attrs)

    {operation, batch}
  end

  defp with_unavailable_registry(module, fun) do
    original = Application.get_env(:thamani_dawa, module, [])
    stub_name = {__MODULE__, module}

    Req.Test.stub(stub_name, fn conn -> Plug.Conn.send_resp(conn, 503, "unavailable") end)

    modified =
      original
      |> Keyword.put(:plug, {Req.Test, stub_name})
      |> Keyword.put(:retry, false)

    Application.put_env(:thamani_dawa, module, modified)
    on_exit(fn -> restore_env(module, original) end)

    try do
      fun.()
    after
      restore_env(module, original)
    end
  end

  defp restore_env(module, original), do: Application.put_env(:thamani_dawa, module, original)
end
