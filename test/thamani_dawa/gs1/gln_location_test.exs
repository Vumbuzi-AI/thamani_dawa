defmodule ThamaniDawa.GS1.GlnLocationTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.GS1.GlnLocation
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.OrganizationsFixtures

  @migori "6164005056890"
  @abc "6164005056876"
  @nextgen "6164005056753"
  @company "Test GS1 company Ltd"

  setup do
    MemberApiStub.put_glns(directory_rows())
    :ok
  end

  test "two directory rows with the same company keep their own addresses" do
    migori = GlnLocation.from_row(row(@migori))
    abc = GlnLocation.from_row(row(@abc))
    nextgen = GlnLocation.from_row(row(@nextgen))

    assert migori.name == @company
    assert migori.address == "Baba Kubwa House, Migori St, Migori, Kenya"
    assert migori.lat == -1.6786976
    assert migori.long == 34.4752715
    refute migori.address =~ "Nextgen"
    refute migori.address =~ "Abc Place"

    assert abc.address =~ "ABC Place, Waiyaki Way"
    assert abc.address =~ "Abc Place Nairobi"
    assert abc.address =~ "Kangemi"
    refute abc.address =~ "Migori"
    refute abc.address =~ "Nextgen mall"

    assert nextgen.address == "Nextgen mall, Nairobi, Kenya"
    refute nextgen.address =~ "Baba Kubwa"

    assert GlnLocation.same_gln?(@migori, @migori)
    refute GlnLocation.same_gln?(@migori, @nextgen)
    refute GlnLocation.same_gln?(@company, @migori)
  end

  test "searching the directory by company name does not collapse locations" do
    assert {:ok, results} = GlnLookup.search_destination("token", @company)

    by_gln = Map.new(results, &{&1.gln, &1.address})
    assert by_gln[@migori] == "Baba Kubwa House, Migori St, Migori, Kenya"
    assert by_gln[@abc] =~ "Abc Place Nairobi"
    assert by_gln[@nextgen] =~ "Nextgen mall"
    assert map_size(by_gln) == 3

    assert {:ok, %{gln: @migori, address: address}} =
             GlnLookup.resolve_destination("token", @migori)

    assert address =~ "Migori"
    refute address =~ "Nextgen"
  end

  test "the GS1 description is kept beside the company and shown when it differs" do
    @abc
    |> row()
    |> Map.put("description", "Test Distributor Site")
    |> then(&MemberApiStub.put_glns([&1, row(@migori)]))

    assert {:ok, results} = GlnLookup.search_destination("description-token", @company)
    by_gln = Map.new(results, &{&1.gln, &1})

    assert by_gln[@abc].company == @company
    assert by_gln[@abc].description == "Test Distributor Site"
    assert GlnLookup.party_label(by_gln[@abc]) == "#{@company} · Test Distributor Site"
    assert GlnLookup.party_label(by_gln[@migori]) == @company
  end

  test "a building search returns only the GLN that owns that building" do
    assert {:ok, [hit]} = GlnLookup.search_destination("token", "Baba Kubwa")
    assert hit.gln == @migori
    assert hit.company == @company
    refute hit.address =~ "Nextgen"
  end

  test "fetching one GLN does not return a sibling, and a failed lookup is unavailable" do
    organization = organization_with_key()

    assert {:ok, location} = Organizations.fetch_member_gln_location(organization, @migori)
    assert location.gln == @migori
    assert location.address =~ "Baba Kubwa"
    refute location.address =~ "Nextgen"

    MemberApiStub.fail_glns(:unavailable)
    assert Organizations.fetch_member_gln_location(organization, @migori) == :unavailable
  end

  defp organization_with_key do
    organization = OrganizationsFixtures.organization_fixture()
    {:ok, organization} = Organizations.set_gs1_api_key(organization, "gs1-secret")
    organization
  end

  defp row(gln), do: Enum.find(directory_rows(), &(&1["gln"] == gln))

  defp directory_rows do
    [
      %{
        "gln" => @migori,
        "description" => @company,
        "company" => @company,
        "company_name" => @company,
        "address" => "Migori, Kenya",
        "building" => "Baba Kubwa House, Migori St",
        "ward" => "Migori, Migori, Migori, Kenya",
        "region" => "Migori",
        "country" => "Kenya",
        "latitude" => "-1.6786976",
        "longitude" => "34.4752715",
        "status" => true
      },
      %{
        "gln" => @abc,
        "description" => @company,
        "company" => @company,
        "company_name" => @company,
        "address" => "Abc Place Nairobi",
        "building" => "ABC Place, Waiyaki Way",
        "ward" => "Kangemi, Westlands, Nairobi, Kenya",
        "region" => "Nairobi",
        "country" => "Kenya",
        "latitude" => "-1.2596849",
        "longitude" => "36.777006",
        "status" => true
      },
      %{
        "gln" => @nextgen,
        "description" => @company,
        "company" => @company,
        "company_name" => @company,
        "address" => "Nextgen mall",
        "building" => "Not provided",
        "region" => "Nairobi",
        "country" => "Kenya",
        "latitude" => "-1.3237798",
        "longitude" => "36.8440402",
        "status" => true
      }
    ]
  end
end
