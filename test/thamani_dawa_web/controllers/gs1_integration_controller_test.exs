defmodule ThamaniDawaWeb.Gs1IntegrationControllerTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.{Repo, Epcis.Client}

  setup %{conn: conn} do
    original_secret = Application.get_env(:thamani_dawa, :gs1_integration_secret)
    original_client = Application.get_env(:thamani_dawa, Client)
    secret = String.duplicate("s", 32)
    Application.put_env(:thamani_dawa, :gs1_integration_secret, secret)
    Application.put_env(:thamani_dawa, Client, client: ThamaniDawa.Gs1ReadinessPpbStub)

    on_exit(fn ->
      Application.put_env(:thamani_dawa, :gs1_integration_secret, original_secret)
      Application.put_env(:thamani_dawa, Client, original_client)
    end)

    %{conn: put_req_header(conn, "authorization", "Bearer " <> secret)}
  end

  defp status(conn, member_id, role \\ "manufacturer") do
    conn |> get("/api/gs1/track-and-trace-status", %{member_id: member_id, site_role: role})
  end

  defp linked_organization(attrs) do
    %{operating_models: [:manufacturer, :distributor]}
    |> organization_fixture()
    |> Ecto.Changeset.change(Map.merge(%{gs1_member_id: "123"}, attrs))
    |> Repo.update!()
  end

  test "rejects unauthenticated requests before looking up accounts", %{conn: conn} do
    assert conn |> delete_req_header("authorization") |> status("123") |> json_response(401)
    Application.delete_env(:thamani_dawa, :gs1_integration_secret)
    assert conn |> status("123") |> json_response(401)
  end

  test "missing, unrelated and inactive accounts cannot activate", %{conn: conn} do
    assert %{"status" => "account_required"} = conn |> status("123") |> json_response(200)
    linked_organization(%{is_active: false, epcis_manufacturer_api_key: "valid-manufacturer"})
    assert %{"status" => "account_required"} = conn |> status("123") |> json_response(200)
    assert %{"status" => "account_required"} = conn |> status("999") |> json_response(200)
  end

  test "saved key must be accepted live by PPB; outages never qualify", %{conn: conn} do
    org = linked_organization(%{})
    assert %{"status" => "key_required"} = conn |> status("123") |> json_response(200)

    for {key, expected} <- [
          {"invalid", "key_invalid"},
          {"forbidden", "key_invalid"},
          {"unavailable", "unavailable"},
          {"valid-manufacturer", "ready"}
        ] do
      org |> Ecto.Changeset.change(epcis_manufacturer_api_key: key) |> Repo.update!()
      body = conn |> status("123") |> json_response(200)
      assert body == %{"member_id" => "123", "site_role" => "manufacturer", "status" => expected}
    end
  end

  test "checks the key for the requested role only", %{conn: conn} do
    org = linked_organization(%{epcis_manufacturer_api_key: "valid-manufacturer"})

    assert %{"status" => "key_required"} =
             conn |> status("123", "distributor") |> json_response(200)

    org |> Ecto.Changeset.change(epcis_distributor_api_key: "valid-distributor") |> Repo.update!()
    assert %{"status" => "ready"} = conn |> status("123", "distributor") |> json_response(200)
  end
end
