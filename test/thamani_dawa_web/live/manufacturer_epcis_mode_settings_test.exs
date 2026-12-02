defmodule ThamaniDawaWeb.ManufacturerEpcisModeSettingsTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    admin =
      staff_fixture(%{organization_id: organization.id, role: :admin, site_id: site.id})

    %{conn: log_in_user(conn, admin), organization: organization}
  end

  test "manufacturers default to manual and can switch to automatic", %{
    conn: conn,
    organization: organization
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/settings?tab=integrations&section=tnt")

    assert has_element?(view, "#manufacturer-epcis-mode-settings")
    refute has_element?(view, "#epcis-submission-settings")

    assert has_element?(
             view,
             ~s(#settings-manufacturer-epcis-mode-manual[aria-pressed="true"])
           )

    view |> element("#settings-manufacturer-epcis-mode-automatic") |> render_click()

    assert has_element?(
             view,
             ~s(#settings-manufacturer-epcis-mode-automatic[aria-pressed="true"])
           )

    assert Repo.reload!(organization).manufacturer_epcis_mode == :automatic
    assert Organizations.manufacturer_epcis_automatic?(organization.id)
  end
end
