defmodule ThamaniDawa.ContractManufacturersTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.ContractManufacturers
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites

  defp gln(prefix) do
    body = String.pad_trailing(prefix, 12, "0")
    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  setup do
    organization = organization_with_prefix_fixture()
    {:ok, organization} = Organizations.set_gs1_api_key(organization, "owner-token")

    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

    %{organization: organization, manufacturer: manufacturer}
  end

  test "contract GCPs survive syncing the owner's prefixes without becoming primary", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    primary = Organizations.primary_gs1_prefix(organization.id)
    assert primary.prefix == "0614141"
    assert manufacturer.verified_at
    assert {:ok, _count} = Organizations.sync_gs1_prefixes(organization)
    assert ContractManufacturers.get(organization.id, manufacturer.id).gcp == "8901234"
    refute Enum.any?(Organizations.list_gs1_prefixes(organization.id), &(&1.prefix == "8901234"))
  end

  test "rejects unregistered GCPs but adds inactive manufacturers", %{organization: organization} do
    assert {:error, :not_found} =
             ContractManufacturers.register(organization.id, %{name: "Unknown", gcp: "0001234"})

    assert {:ok, manufacturer} =
             ContractManufacturers.register(organization.id, %{name: "Inactive", gcp: "9991234"})

    assert manufacturer.verification_status == :inactive
    assert manufacturer.name == "GS1 registered manufacturer"
    assert manufacturer.verified_at
  end

  test "registers the official GS1 company name from only a GCP", %{organization: organization} do
    assert {:ok, manufacturer} =
             ContractManufacturers.register(organization.id, %{
               gcp: "6164005409",
               name: "Wrong name"
             })

    assert manufacturer.name == "UCL BRANDS LIMITED"
    assert manufacturer.gcp == "6164005409"
  end

  test "discovers the GLN-only manufacturer's generated location", %{organization: organization} do
    MemberApiStub.put_glns([
      %{"gln" => "6164005409009", "description" => "UCL BRANDS LIMITED", "address" => "Club Road"}
    ])

    assert {:ok, manufacturer} =
             ContractManufacturers.register(organization.id, %{gcp: "6164005409"})

    assert {:ok,
            %{
              "source" => "local",
              "glns_complete" => true,
              "glns" => [%{"gln" => "6164005409009"}]
            }} =
             ContractManufacturers.fetch_directory(organization.id, manufacturer.id)
  end

  test "directory filters out substring matches in addresses or another GLN", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    expected = gln(manufacturer.gcp)

    MemberApiStub.put_glns([
      %{"gln" => expected, "description" => "Mumbai plant"},
      %{"gln" => gln("1234567"), "address" => manufacturer.gcp}
    ])

    assert {:ok, [%{"gln" => ^expected}]} =
             ContractManufacturers.fetch_glns(organization.id, manufacturer.id)

    other = organization_fixture()
    assert ContractManufacturers.get(other.id, manufacturer.id) == nil
    assert {:error, :unconfigured} = ContractManufacturers.fetch_glns(other.id, manufacturer.id)
  end

  test "verified overseas site is an origin inside the owner's account", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    attrs = %{
      name: "Mumbai plant",
      address: "Mumbai, India",
      gln: gln(manufacturer.gcp),
      activities: [:manufacturing],
      contract_manufacturer_id: manufacturer.id
    }

    assert {:ok, site} = Sites.create_site(organization.id, attrs)
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.gln_verified_at
    assert MemberApiStub.registered_contract_locations()[site.gln]["gcp"] == manufacturer.gcp

    assert {:ok, %{site_id: id, address: "Mumbai, India"}} =
             GlnLookup.resolve_origin(organization.id, site.gln)

    assert id == site.id
    assert {:ok, updated} = Sites.update_site(site, %{name: "Mumbai contract plant"})
    assert updated.contract_manufacturer_id == manufacturer.id
    other = organization_fixture()
    assert {:error, :not_found} = GlnLookup.resolve_origin(other.id, site.gln)
    assert {:error, changeset} = Sites.create_site(other.id, attrs)
    assert errors_on(changeset).contract_manufacturer_id
  end

  test "manually entered GLNs absent from the API still require registry verification" do
    MemberApiStub.put_glns([])
    # 0614141 is another brand owner's GCP here, so it is a valid contract partner.
    organization = organization_fixture()
    {:ok, organization} = Organizations.set_gs1_api_key(organization, "owner-token")

    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "Inactive location", gcp: "0614141"})

    assert {:error, changeset} =
             Sites.create_site(organization.id, %{
               name: "Plant",
               address: "India",
               gln: "0614141000456",
               activities: [:manufacturing],
               contract_manufacturer_id: manufacturer.id
             })

    assert "must be verified as active with GS1" in errors_on(changeset).gln

    {:ok, existing} =
      Sites.create_site(organization.id, %{
        name: "Existing plant",
        address: "India",
        gln: "0614141000456",
        activities: [:manufacturing]
      })

    assert {:error, relink_changeset} =
             Sites.update_site(existing, %{contract_manufacturer_id: manufacturer.id})

    assert "must be verified as active with GS1" in errors_on(relink_changeset).gln
  end

  test "registering a partner requires the organization's GS1 connection" do
    organization = organization_fixture()

    assert {:error, :unconfigured} =
             ContractManufacturers.register(organization.id, %{name: "Partner", gcp: "8901234"})
  end

  test "contract sites reject mismatched GLNs and non-manufacturing activities", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    attrs = %{
      name: "Plant",
      address: "India",
      gln: gln("1234567"),
      activities: [:distribution],
      contract_manufacturer_id: manufacturer.id
    }

    assert {:error, changeset} = Sites.create_site(organization.id, attrs)
    assert errors_on(changeset).gln
    assert errors_on(changeset).activities
  end

  defp contract_site_attrs(manufacturer, name \\ "Mumbai plant") do
    %{
      name: name,
      address: "Mumbai, India",
      gln: gln(manufacturer.gcp),
      activities: [:manufacturing],
      contract_manufacturer_id: manufacturer.id
    }
  end

  test "rejects a duplicate GCP and the organization's own GS1 prefix", %{
    organization: organization
  } do
    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{name: "Again", gcp: "8901234"})

    assert "is already a contract manufacturer" in errors_on(changeset).gcp

    assert {:error, changeset} =
             ContractManufacturers.register(organization.id, %{name: "Us", gcp: "0614141"})

    assert [message] = errors_on(changeset).gcp
    assert message =~ "your own GS1 prefix"
  end

  test "two brand owners can each add the same contract plant", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    other = organization_fixture()
    {:ok, other} = Organizations.set_gs1_api_key(other, "second-owner-token")

    {:ok, other_manufacturer} =
      ContractManufacturers.register(other.id, %{name: "India Pharma", gcp: manufacturer.gcp})

    assert {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))

    assert {:ok, other_site} =
             Sites.create_site(other.id, contract_site_attrs(other_manufacturer))

    assert site.gln == other_site.gln
    refute Sites.gln_taken?(site.gln)
    refute Sites.gln_taken?(site.gln, organization_fixture().id, true)
    assert Sites.gln_taken?(site.gln, organization.id, true)

    # The same plant twice in one account is still a duplicate.
    assert {:error, changeset} =
             Sites.create_site(organization.id, contract_site_attrs(manufacturer, "Again"))

    assert errors_on(changeset).gln

    # Shared contract GLNs never resolve as a platform party.
    assert {:ok, %{site_id: nil}} = GlnLookup.resolve_party(site.gln)
  end

  test "a contract plant does not block the manufacturer's own site", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))
    refute Sites.gln_taken?(site.gln, organization_fixture().id, false)
  end

  test "rename keeps the GCP; delete is refused while sites remain", %{
    organization: organization,
    manufacturer: manufacturer
  } do
    assert {:ok, renamed} =
             ContractManufacturers.rename(manufacturer, %{name: "Mumbai Pharma", gcp: "1111111"})

    assert renamed.name == "Mumbai Pharma"
    assert renamed.gcp == "8901234"

    {:ok, site} = Sites.create_site(organization.id, contract_site_attrs(manufacturer))
    assert {:error, :has_sites} = ContractManufacturers.delete(manufacturer)

    ThamaniDawa.Repo.delete!(site)
    assert {:ok, _} = ContractManufacturers.delete(manufacturer)
    assert ContractManufacturers.get(organization.id, manufacturer.id) == nil
  end

  test "inactive manufacturer and API-listed inactive GLN can be added as a site", %{
    organization: organization
  } do
    {:ok, manufacturer} = ContractManufacturers.register(organization.id, %{gcp: "9995555"})
    attrs = contract_site_attrs(manufacturer)

    MemberApiStub.put_glns([
      %{
        "gln" => attrs.gln,
        "description" => "Factory",
        "address" => "Factory address",
        "active" => false
      }
    ])

    assert {:ok, site} = Sites.create_site(organization.id, attrs)
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.gln_verification_source == "gs1_api"
    assert site.gln_verified_at
  end
end
