defmodule ThamaniDawa.ContractManufacturersTest do
  use ThamaniDawa.DataCase, async: true
  use Oban.Testing, repo: ThamaniDawa.Repo

  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.ContractManufacturers
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Sites

  defp gln(prefix) do
    body = String.pad_trailing(prefix, 12, "0")
    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  setup do
    organization = organization_with_prefix_fixture()

    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{gln: gln("8901234")})

    %{organization: organization, manufacturer: manufacturer}
  end

  defp contract_site_attrs(manufacturer, name \\ "Mumbai plant") do
    %{
      name: name,
      address: "Mumbai, India",
      gln: manufacturer.gln,
      activities: [:manufacturing],
      contract_manufacturer_id: manufacturer.id
    }
  end

  test "registers by GLN with the GS1 licensee name and no GCP", %{manufacturer: manufacturer} do
    assert manufacturer.gln == gln("8901234")
    assert manufacturer.name == "Test Licensee"
    assert manufacturer.gcp == nil
    assert manufacturer.verification_status == :verified
    assert manufacturer.verified_at
  end

  test "rejects unknown and malformed GLNs but adds inactive ones", %{organization: organization} do
    assert {:error, :not_found} =
             ContractManufacturers.register(organization.id, %{gln: gln("0001234")})

    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{gln: "8901234"})

    assert "must be 13 digits" in errors_on(changeset).gln

    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{gln: "8901234000001"})

    assert "has an invalid check digit" in errors_on(changeset).gln

    assert {:ok, manufacturer} =
             ContractManufacturers.register(organization.id, %{gln: gln("9991234")})

    assert manufacturer.verification_status == :inactive
  end

  test "rejects a duplicate GLN and a GLN under the organization's own prefix", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{gln: manufacturer.gln})

    assert "is already a contract manufacturer" in errors_on(changeset).gln

    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{gln: gln("0614141")})

    assert [message] = errors_on(changeset).gln
    assert message =~ "your own GS1 prefix"
  end

  test "a contract site uses the manufacturer's GLN inside the owner's account", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    attrs = contract_site_attrs(manufacturer)

    assert {:ok, site} = Sites.create_site(organization.id, attrs)
    assert site.gln == manufacturer.gln
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.gln_verified_at

    assert {:ok, %{site_id: id}} = GlnLookup.resolve_origin(organization.id, site.gln)
    assert id == site.id

    other = organization_fixture()
    assert {:error, changeset} = Sites.create_site(other.id, attrs)
    assert errors_on(changeset).contract_manufacturer_id
  end

  test "contract sites reject another GLN and non-manufacturing activities", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    attrs = %{
      contract_site_attrs(manufacturer)
      | gln: gln("8901234123"),
        activities: [:distribution]
    }

    assert {:error, changeset} = Sites.create_site(organization.id, attrs)
    assert "must be the contract manufacturer's GLN" in errors_on(changeset).gln
    assert errors_on(changeset).activities
  end

  test "two brand owners can each add the same contract plant", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    other = organization_fixture()

    {:ok, other_manufacturer} =
      ContractManufacturers.register(other.id, %{gln: manufacturer.gln})

    assert {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))

    assert {:ok, other_site} =
             Sites.create_site(other.id, contract_site_attrs(other_manufacturer))

    assert site.gln == other_site.gln
    refute Sites.gln_taken?(site.gln)
    assert Sites.gln_taken?(site.gln, organization.id, true)

    assert {:error, changeset} =
             Sites.create_site(organization.id, contract_site_attrs(manufacturer, "Again"))

    assert errors_on(changeset).gln
    assert {:ok, %{site_id: nil}} = GlnLookup.resolve_party(site.gln)
  end

  test "rename keeps the GLN; delete is refused while sites remain", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    assert {:ok, renamed} =
             ContractManufacturers.rename(manufacturer, %{name: "Mumbai Pharma", gln: gln("1111")})

    assert renamed.name == "Mumbai Pharma"
    assert renamed.gln == manufacturer.gln

    {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))
    assert {:error, :has_sites} = ContractManufacturers.delete(manufacturer)

    ThamaniDawa.Repo.delete!(site)
    assert {:ok, _} = ContractManufacturers.delete(manufacturer)
    assert ContractManufacturers.get(organization.id, manufacturer.id) == nil
  end

  test "reverify re-checks the GLN with GS1", %{manufacturer: manufacturer} do
    assert {:ok, updated} = ContractManufacturers.reverify(manufacturer)
    assert updated.verification_status == :verified
  end

  describe "GS1 ship-from registration" do
    setup %{organization: organization} do
      {:ok, _organization} = ThamaniDawa.Organizations.set_gs1_api_key(organization, "gs1-secret")
      :ok
    end

    test "saving a contract site registers its GLN under the owner's GS1 account", %{
      organization: organization,
      manufacturer: manufacturer
    } do
      assert {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))

      assert site.gs1_registered_at

      assert %{"gln" => gln} =
               ThamaniDawa.GS1.MemberApiStub.registered_contract_locations()[site.gln]

      assert gln == manufacturer.gln
    end

    test "a site GS1 could not register still saves and is caught up later", %{
      organization: organization,
      manufacturer: manufacturer
    } do
      # Fails only the next call in this process (fail_next/1 also arms a
      # cross-process failure, which would fail the worker's retry too).
      Process.put({ThamaniDawa.GS1.MemberApiStub, :fail}, :unavailable)

      assert {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))
      assert is_nil(site.gs1_registered_at)
      assert ContractManufacturers.unregistered_contract_gln?(organization.id, site.gln)

      assert :ok = perform_job(ThamaniDawa.ContractManufacturers.RegistrationWorker, %{})

      assert Repo.get!(ThamaniDawa.Sites.Site, site.id).gs1_registered_at
      refute ContractManufacturers.unregistered_contract_gln?(organization.id, site.gln)
    end

    test "an own site is never registered as a contract location" do
      assert {:error, :not_contract_site} =
               ContractManufacturers.register_site(%ThamaniDawa.Sites.Site{
                 contract_manufacturer_id: nil
               })
    end
  end

  test "GS1's unregistered ship-from refusal reads as an action to take" do
    assert {:error, {:invalid, message}} =
             ThamaniDawa.GS1.MemberApi.decode_create_response(
               {:ok, 404, %{"result" => "from.gln not found or does not belong to your account."}}
             )

    assert message =~ "Register with GS1"
  end
end
