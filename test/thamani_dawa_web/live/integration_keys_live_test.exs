defmodule ThamaniDawaWeb.IntegrationKeysLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Organizations

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})

    conn =
      conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)

    %{conn: conn, distributor: distributor}
  end

  test "holds the TNT key card and a GS1 key", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations")

    assert has_element?(view, "#gs1-api-key-settings", "GS1 member API key")
    assert has_element?(view, "#settings-tab-web-team[href='/org/team']")
    assert has_element?(view, "#settings-tab-roles[href='/org/roles']")
    assert has_element?(view, "#gs1-api-key-row", "No key saved")

    view |> element("#integrations-section-tnt") |> render_click()

    assert has_element?(view, "#epcis-api-key-settings", "Add your TNT API key")
    assert has_element?(view, "#tnt-api-key-distributor", "No key saved")
    assert has_element?(view, "span[id='nav-label-/distributor/settings']", "Org settings")
    refute has_element?(view, "[data-confirm]")
    refute has_element?(view, ".is-ghost, [variant=ghost]")
  end

  test "saves the GS1 key used to create and fetch SSCCs", %{conn: conn, distributor: distributor} do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations")

    view |> element("#edit-gs1-key") |> render_click()

    view
    |> form("#gs1-api-key-form", %{key: "gs1-secret-key-9876"})
    |> render_submit()

    render_async(view, 1_000)

    assert has_element?(view, "#flash-info", "GS1 key verified and saved.")
    assert has_element?(view, "#gs1-api-key-row code", "9876")
    assert has_element?(view, "#gs1-api-key-row", "Key ending")

    organization = Organizations.get_organization!(distributor.organization_id)
    assert organization.gs1_api_key == "gs1-secret-key-9876"
    assert organization.gs1_api_key_last4 == "9876"
  end

  for {reason, message} <- [
        unauthorized: "GS1 didn't accept this key.",
        forbidden: "GS1 refused access for this key."
      ] do
    test "keeps the old GS1 key when GS1 answers #{reason}", %{
      conn: conn,
      distributor: distributor
    } do
      set_old_gs1_key(distributor)
      ThamaniDawa.GS1.MemberApiStub.fail_prefixes(unquote(reason))
      view = submit_gs1_key(conn, "gs1-new-key-2222")

      assert has_element?(view, "#gs1-api-key-form .td-field-error", unquote(message))

      assert Organizations.get_organization!(distributor.organization_id).gs1_api_key ==
               "gs1-old-key-1111"
    end
  end

  test "saves the GS1 key with a warning when GS1 can't be reached", %{
    conn: conn,
    distributor: distributor
  } do
    ThamaniDawa.GS1.MemberApiStub.fail_prefixes(:unavailable)
    view = submit_gs1_key(conn, "gs1-new-key-2222")

    assert has_element?(view, "#flash-warning", "couldn't reach GS1")
    assert has_element?(view, "#gs1-api-key-row code", "2222")

    assert Organizations.get_organization!(distributor.organization_id).gs1_api_key ==
             "gs1-new-key-2222"
  end

  test "rejects a blank GS1 key and keeps the saved one", %{
    conn: conn,
    distributor: distributor
  } do
    set_old_gs1_key(distributor)
    view = submit_gs1_key(conn, "   ")

    assert has_element?(view, "#gs1-api-key-form .td-field-error", "Paste your GS1")

    assert Organizations.get_organization!(distributor.organization_id).gs1_api_key ==
             "gs1-old-key-1111"
  end

  for {status, message} <- [
        {401, "PPB didn't accept this key."},
        {403, "PPB refused access for this key."}
      ] do
    test "keeps the old TNT key when PPB answers #{status}", %{
      conn: conn,
      distributor: distributor
    } do
      set_old_tnt_key(distributor)
      ThamaniDawa.EpcisClientStub.respond_to_verification({:ok, unquote(status), %{}})
      view = submit_tnt_key(conn, "tnt-new-key-2222")

      assert has_element?(
               view,
               "#tnt-api-key-form-distributor .td-field-error",
               unquote(message)
             )

      assert saved_tnt_key(distributor) == "tnt-old-key-1111"
    end
  end

  test "saves a TNT key PPB lets through to body validation", %{
    conn: conn,
    distributor: distributor
  } do
    view = submit_tnt_key(conn, "tnt-new-key-2222")

    assert has_element?(view, "#flash-info", "Distributor key verified and saved.")
    assert saved_tnt_key(distributor) == "tnt-new-key-2222"
  end

  test "saves the TNT key with a warning when PPB can't be reached", %{
    conn: conn,
    distributor: distributor
  } do
    ThamaniDawa.EpcisClientStub.respond_to_verification({:error, :timeout})
    view = submit_tnt_key(conn, "tnt-new-key-2222")

    assert has_element?(view, "#flash-warning", "couldn't reach PPB")
    assert saved_tnt_key(distributor) == "tnt-new-key-2222"
  end

  test "rejects a blank TNT key and keeps the saved one", %{
    conn: conn,
    distributor: distributor
  } do
    set_old_tnt_key(distributor)
    view = submit_tnt_key(conn, "   ")

    assert has_element?(view, "#tnt-api-key-form-distributor .td-field-error", "Paste your TNT")
    assert saved_tnt_key(distributor) == "tnt-old-key-1111"
  end

  defp set_old_tnt_key(distributor) do
    {:ok, _organization} =
      distributor.organization_id
      |> Organizations.get_organization!()
      |> Organizations.set_epcis_api_key("distributor", "tnt-old-key-1111")
  end

  defp saved_tnt_key(distributor),
    do: Organizations.get_organization!(distributor.organization_id).epcis_distributor_api_key

  defp submit_tnt_key(conn, key) do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations&section=tnt")
    view |> element("#edit-tnt-key-distributor") |> render_click()
    view |> form("#tnt-api-key-form-distributor", %{key: key}) |> render_submit()
    render_async(view, 1_000)
    view
  end

  defp set_old_gs1_key(distributor) do
    {:ok, _organization} =
      distributor.organization_id
      |> Organizations.get_organization!()
      |> Organizations.set_gs1_api_key("gs1-old-key-1111")
  end

  defp submit_gs1_key(conn, key) do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations")
    view |> element("#edit-gs1-key") |> render_click()
    view |> form("#gs1-api-key-form", %{key: key}) |> render_submit()
    render_async(view, 1_000)
    view
  end

  test "clears a saved key behind a TD confirm instead of the browser dialog", %{
    conn: conn,
    distributor: distributor
  } do
    {:ok, _} =
      Organizations.set_gs1_api_key(
        Organizations.get_organization!(distributor.organization_id),
        "gs1-secret-key-9876"
      )

    {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations")

    refute has_element?(view, "#clear-key-confirm")
    view |> element("#clear-gs1-key") |> render_click()

    assert has_element?(view, "#clear-key-confirm", "Clear this key?")
    assert has_element?(view, "#clear-key-confirm", "GS1 key ending 9876")

    view |> element("#confirm-clear-key") |> render_click()

    refute has_element?(view, "#clear-key-confirm")
    assert has_element?(view, "#gs1-api-key-row", "No key saved")

    organization = Organizations.get_organization!(distributor.organization_id)
    assert organization.gs1_api_key_last4 in [nil, ""]
  end

  test "the organization admin page is the same set of keys", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/org/settings?tab=integrations")

    assert has_element?(view, "#gs1-api-key-settings", "GS1 member API key")

    assert has_element?(view, "a[href$='/settings']", "Org settings")

    {:ok, view, _html} = live(conn, ~p"/org/settings?tab=integrations&section=tnt")

    assert has_element?(view, "#epcis-api-key-settings", "TNT API key")
  end

  test "the manufacturer page stores the same keys", %{conn: conn} do
    manufacturer = manufacturer_user_fixture(%{roles: [:admin, :manufacturer]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(manufacturer)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/settings?tab=integrations")

    assert has_element?(view, "#gs1-api-key-settings", "GS1 member API key")

    view |> element("#integrations-section-tnt") |> render_click()

    assert has_element?(view, "#epcis-api-key-settings", "Add your TNT API key")
    assert has_element?(view, "#tnt-api-key-manufacturer", "No key saved")
    assert has_element?(view, "span[id='nav-label-/manufacturer/settings']", "Org settings")
  end

  test "keeps unsaved general settings while switching tabs", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings")
    refute has_element?(view, "#gs1-api-key-settings")

    view
    |> form("#distributor-gs1-settings-form", %{organization: %{license_number: "DRAFT-1"}})
    |> render_change()

    view |> element("#settings-tab-integrations") |> render_click()
    assert has_element?(view, "#gs1-api-key-settings")
    refute has_element?(view, "#save-organization-settings")

    view |> element("#settings-tab-general") |> render_click()
    assert has_element?(view, "input[value='DRAFT-1']")
  end

  test "renders inside the onboarding shell when return_to=onboarding", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding/api-keys")

    assert has_element?(view, "#keys-onboarding-continue")
    assert has_element?(view, "#keys-onboarding-back")
    assert has_element?(view, "#keys-onboarding-skip")
  end

  test "continue navigates back to onboarding on completion", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding/api-keys")

    {:error, {:live_redirect, %{to: to}}} =
      view |> element("#keys-onboarding-continue") |> render_click()

    assert to == ~p"/onboarding?complete=1"
  end
end
