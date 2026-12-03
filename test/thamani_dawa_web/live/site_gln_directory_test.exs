defmodule ThamaniDawaWeb.SiteGlnDirectoryTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @company "Test GS1 company Ltd"
  @migori "6164005056890"
  @abc "6164005056876"
  @licence "NextGen, ., Nairobi, Nextgenmall, 00100, Kenya"

  test "two GLNs with the same company name keep their own directory addresses", %{conn: conn} do
    organization = organization_fixture(%{operating_models: [:distributor]})
    {:ok, _} = ThamaniDawa.Organizations.set_gs1_api_key(organization, "gs1-secret")
    admin = user_fixture(%{organization_id: organization.id})
    MemberApiStub.put_glns(directory_rows())

    conn = log_in_user(conn, admin)
    create_from_directory(conn, @migori)
    create_from_directory(conn, @abc)

    migori = Repo.get_by!(Site, gln: @migori)
    abc = Repo.get_by!(Site, gln: @abc)

    assert migori.name == @company
    assert migori.address =~ "Baba Kubwa House, Migori St"
    assert migori.address =~ "Migori, Kenya"
    refute migori.address =~ "Waiyaki"
    refute migori.address =~ "Abc Place"
    refute migori.address =~ "NextGen"
    assert_in_delta migori.lat, -1.6786976, 0.0000001
    assert_in_delta migori.long, 34.4752715, 0.0000001

    assert abc.address =~ "ABC Place, Waiyaki Way"
    assert abc.address =~ "Abc Place Nairobi"
    refute abc.address =~ "Baba Kubwa"
    refute abc.address =~ "Migori St"
    assert_in_delta abc.lat, -1.2596849, 0.0000001
    assert_in_delta abc.long, 36.777006, 0.0000001

    migori
    |> Ecto.Changeset.change(
      address: @licence,
      lat: nil,
      long: nil,
      gln_verified_at: DateTime.utc_now() |> DateTime.truncate(:second),
      gln_verification_source: "GS1 GRP"
    )
    |> Repo.update!()

    {:ok, lv, _} = live(conn, ~p"/org/sites/#{migori.id}/edit")
    render_async(lv)

    form_html = lv |> element("#site-form") |> render()
    assert has_element?(lv, "#site-canonical-location", "Baba Kubwa House, Migori St")
    assert form_html =~ "Migori, Kenya"
    refute has_element?(lv, "#site-address")
    refute form_html =~ "NextGen"
    refute form_html =~ "Waiyaki"
    refute form_html =~ "Abc Place"

    lv |> form("#site-form", site: %{activity_choice: "distribution"}) |> render_submit()

    migori = Repo.get!(Site, migori.id)
    abc = Repo.reload!(abc)

    assert migori.address =~ "Baba Kubwa House, Migori St"
    assert migori.address =~ "Migori, Kenya"
    refute migori.address =~ @licence
    assert_in_delta migori.lat, -1.6786976, 0.0000001
    assert_in_delta migori.long, 34.4752715, 0.0000001
    assert abc.address =~ "Waiyaki"
    refute abc.address =~ "Baba Kubwa"
  end

  defp create_from_directory(conn, gln) do
    {:ok, lv, _} = live(conn, ~p"/org/sites/new")
    lv |> element("#gln-option-#{gln} button") |> render_click()
    render_async(lv, 5_000)

    lv
    |> form("#site-form", site: %{activity_choice: "distribution"})
    |> render_submit()

    assert_patch(lv, ~p"/org/sites")
  end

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
        "status" => "active"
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
        "status" => "active"
      }
    ]
  end
end
