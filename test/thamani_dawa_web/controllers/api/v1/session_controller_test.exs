defmodule ThamaniDawaWeb.Api.V1.SessionControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.UserToken
  alias ThamaniDawa.Repo

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.SitesFixtures

  test "login returns a bearer pair and no password", %{conn: conn} do
    user = user_fixture()

    conn = post(conn, ~p"/api/v1/login", %{email: user.email, password: valid_user_password()})
    body = json_response(conn, 200)

    assert body["token_type"] == "Bearer"
    assert is_binary(body["access_token"])
    assert is_binary(body["refresh_token"])
    assert body["user"]["id"] == user.id
    assert body["user"]["email"] == user.email
    refute Map.has_key?(body["user"], "hashed_password")
    refute body["user"]["password"]
  end

  test "a bad password is invalid credentials", %{conn: conn} do
    user = user_fixture()

    conn = post(conn, ~p"/api/v1/login", %{email: user.email, password: "not the password"})

    assert json_response(conn, 401)["error"]["code"] == "invalid_credentials"
  end

  test "me requires a bearer token", %{conn: conn} do
    conn = get(conn, ~p"/api/v1/me")

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
  end

  test "me returns the signed-in user", %{conn: conn} do
    user = user_fixture()
    token = access_token(user)

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> get(~p"/api/v1/me")

    assert json_response(conn, 200)["data"]["email"] == user.email
  end

  test "logout revokes the access token", %{conn: conn} do
    user = user_fixture()
    token = access_token(user)

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> post(~p"/api/v1/logout")

    assert response(conn, 204)

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> get(~p"/api/v1/me")

    assert json_response(conn, 401)["error"]["code"] == "unauthorized"
  end

  test "PATCH /me updates the signed-in user's name and email, not their roles", %{conn: conn} do
    user = user_fixture()
    token = access_token(user)
    email = "renamed#{System.unique_integer([:positive])}@example.com"

    body =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> patch(~p"/api/v1/me", %{name: "Wanjiru Kamau", email: email, roles: ["superadmin"]})
      |> json_response(200)

    assert body["data"]["name"] == "Wanjiru Kamau"
    assert body["data"]["email"] == email
    assert body["data"]["roles"] == Enum.map(user.roles, &Atom.to_string/1)

    invalid =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> patch(~p"/api/v1/me", %{name: ""})
      |> json_response(422)

    assert invalid["error"]["fields"]["name"]
  end

  test "refresh rotates the refresh token and returns a usable access token", %{conn: conn} do
    user = user_fixture()
    session = login(user)

    conn = post(conn, ~p"/api/v1/token/refresh", %{refresh_token: session["refresh_token"]})
    rotated = json_response(conn, 200)

    assert is_binary(rotated["access_token"])
    assert is_binary(rotated["refresh_token"])
    refute rotated["refresh_token"] == session["refresh_token"]
    assert rotated["user"]["id"] == user.id

    me_conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> rotated["access_token"])
      |> get(~p"/api/v1/me")

    assert json_response(me_conn, 200)["data"]["id"] == user.id

    stale_conn =
      post(build_conn(), ~p"/api/v1/token/refresh", %{refresh_token: session["refresh_token"]})

    assert json_response(stale_conn, 401)["error"]["code"] == "invalid_token"
  end

  test "refresh rejects an invalid token", %{conn: conn} do
    conn = post(conn, ~p"/api/v1/token/refresh", %{refresh_token: "not-a-token"})

    assert json_response(conn, 401)["error"]["code"] == "invalid_token"
  end

  test "signup creates an organization with an explicit site and opens a session", %{conn: conn} do
    unique = System.unique_integer([:positive])

    params = %{
      "organization" => %{
        "name" => "API Signup #{unique}",
        "license_number" => "LIC-API-#{unique}",
        "operating_models" => ["pharmacy"]
      },
      "site" => %{
        "name" => "Main Pharmacy #{unique}",
        "activities" => ["pharmacy"],
        "address" => "#{unique} Test Street"
      },
      "user" => %{
        "name" => "API Admin #{unique}",
        "email" => "api-admin-#{unique}@example.com",
        "password" => valid_user_password(),
        "accepted_legal_terms" => "true"
      }
    }

    conn = post(conn, ~p"/api/v1/signup", params)
    body = json_response(conn, 201)

    assert body["user"]["email"] == params["user"]["email"]
    assert is_binary(body["access_token"])

    created = Repo.preload(Accounts.get_user_by_email(params["user"]["email"]), :organization)
    assert created.organization.name == params["organization"]["name"]
    assert created.roles == [:admin, :pharmacist]
  end

  test "signup returns validation errors without creating a user", %{conn: conn} do
    unique = System.unique_integer([:positive])

    params = %{
      "organization" => %{
        "name" => "Invalid Signup #{unique}",
        "license_number" => "LIC-INVALID-#{unique}"
      },
      "user" => %{
        "name" => "Invalid Admin",
        "email" => "",
        "password" => valid_user_password(),
        "accepted_legal_terms" => true
      }
    }

    conn = post(conn, ~p"/api/v1/signup", params)
    body = json_response(conn, 422)

    assert body["error"]["code"] == "validation_failed"
    assert is_map(body["error"]["fields"])
    assert is_nil(Accounts.get_user_by_email(""))
  end

  test "accept_invite sets the password, confirms the user, and invalidates the token", %{
    conn: conn
  } do
    user = user_fixture(%{confirmed: false})
    token = invite_token(user)
    password = "new password!"

    conn = post(conn, ~p"/api/v1/invites/#{token}", %{password: password})
    body = json_response(conn, 200)

    assert body["user"]["id"] == user.id
    assert Accounts.get_user!(user.organization_id, user.id).confirmed_at

    session = login(Accounts.get_user!(user.organization_id, user.id), password)
    assert is_binary(session["access_token"])

    reused_conn = post(build_conn(), ~p"/api/v1/invites/#{token}", %{password: password})
    assert json_response(reused_conn, 401)["error"]["code"] == "invalid_token"
  end

  test "accept_invite rejects an invalid token", %{conn: conn} do
    conn = post(conn, ~p"/api/v1/invites/invalid-token", %{password: "new password!"})

    assert json_response(conn, 401)["error"]["code"] == "invalid_token"
  end

  test "sites lists the signed-in user's sites", %{conn: conn} do
    user = user_fixture()
    site = site_fixture(%{organization_id: user.organization_id})

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> access_token(user))
      |> get(~p"/api/v1/session/sites")

    data = json_response(conn, 200)["data"]
    assert Enum.map(data, & &1["id"]) == [site.id]
  end

  test "switch_site updates the current site", %{conn: conn} do
    user = user_fixture()
    site = site_fixture(%{organization_id: user.organization_id})
    token = access_token(user)

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> token)
      |> patch(~p"/api/v1/session/site", %{site_id: site.id})

    assert json_response(conn, 200)["data"]["current_site"]["id"] == site.id
    assert Accounts.get_user!(user.organization_id, user.id).current_site_id == site.id
  end

  test "switch_site can clear the current site", %{conn: _conn} do
    user = user_fixture()
    site = site_fixture(%{organization_id: user.organization_id})
    token = access_token(user)

    conn =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> token)
      |> patch(~p"/api/v1/session/site", %{site_id: site.id})

    assert json_response(conn, 200)["data"]["current_site"]["id"] == site.id

    conn =
      conn
      |> patch(~p"/api/v1/session/site", %{site_id: ""})

    assert is_nil(json_response(conn, 200)["data"]["current_site"])
    assert is_nil(Accounts.get_user!(user.organization_id, user.id).current_site_id)
  end

  test "switch_site rejects a malformed site id", %{conn: conn} do
    user = user_fixture()

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> access_token(user))
      |> patch(~p"/api/v1/session/site", %{site_id: "abc"})

    assert json_response(conn, 400)["error"]["code"] == "bad_request"
  end

  test "switch_site rejects a site in another organization", %{conn: conn} do
    user = user_fixture()
    other_site = site_fixture()

    conn =
      conn
      |> put_req_header("authorization", "Bearer " <> access_token(user))
      |> patch(~p"/api/v1/session/site", %{site_id: other_site.id})

    assert json_response(conn, 403)["error"]["code"] == "not_assigned"
  end

  defp login(user, password \\ valid_user_password()) do
    conn = post(build_conn(), ~p"/api/v1/login", %{email: user.email, password: password})
    json_response(conn, 200)
  end

  defp access_token(user) do
    login(user)["access_token"]
  end

  defp invite_token(user) do
    {encoded_token, token} = UserToken.build_email_token(user, "invite")
    Repo.insert!(token)
    encoded_token
  end
end
