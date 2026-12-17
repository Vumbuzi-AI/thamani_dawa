defmodule ThamaniDawaWeb.Partner.V1.OpenapiContractTest do
  @moduledoc """
  Holds the published `docs/partner-api/openapi.yaml` to the real router,
  controllers and hand-written docs, so the spec cannot drift from the API.
  """

  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation
  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.Integration
  alias ThamaniDawaWeb.PartnerApiDocs

  @uuid "7c9e6679-7425-40de-944b-e07fc1f90ae7"
  @router ThamaniDawaWeb.Router

  setup do
    org = organization_fixture(%{operating_models: [:distributor, :manufacturer]})
    distributor_site = site_fixture(%{organization_id: org.id, activities: [:distribution]})
    manufacturer_site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})
    {:ok, org: org, sites: %{distributor: distributor_site, manufacturer: manufacturer_site}}
  end

  test "every live operation has a router route under /partner/v1" do
    routes = Phoenix.Router.routes(@router)

    for op <- Spec.live_operations() do
      template = Regex.replace(~r/\{(\w+)\}/, op.path, ":\\1")
      verb = op.method

      assert Enum.any?(routes, &(&1.verb == verb and &1.path == "/partner/v1" <> template)),
             "#{op.id}: no #{verb} /partner/v1#{template} route"
    end
  end

  test "every planned operation has no route yet" do
    routes = Phoenix.Router.routes(@router)

    for op <- Spec.planned_operations() do
      template = Regex.replace(~r/\{(\w+)\}/, op.path, ":\\1")
      pattern = Regex.replace(~r/:\w+/, "/partner/v1" <> template, ":_")

      refute Enum.any?(
               routes,
               &(&1.verb == op.method and Regex.replace(~r/:\w+/, &1.path, ":_") == pattern)
             ),
             "#{op.id} is marked planned but #{op.method} #{pattern} is routed: mark it live"
    end
  end

  test "every /partner/v1 route is documented as a live operation" do
    documented =
      MapSet.new(Spec.live_operations(), fn op ->
        {op.method, Regex.replace(~r/\{\w+\}/, "/partner/v1" <> op.path, ":_")}
      end)

    for route <- Phoenix.Router.routes(@router),
        String.starts_with?(route.path, "/partner/v1/"),
        route.plug != ThamaniDawaWeb.Partner.V1.FallbackController do
      key = {route.verb, Regex.replace(~r/:\w+/, route.path, ":_")}
      assert MapSet.member?(documented, key), "#{route.verb} #{route.path} is not in openapi.yaml"
    end
  end

  test "path parameter names match the router so samples and MCP calls stay valid" do
    for op <- Spec.live_operations() do
      template = Regex.replace(~r/\{(\w+)\}/, op.path, ":\\1")

      route =
        Enum.find(
          Phoenix.Router.routes(@router),
          &(&1.verb == op.method and &1.path == "/partner/v1" <> template)
        )

      assert route, "#{op.id}: route missing"

      declared =
        for %{"in" => "path", "name" => name} <- op.parameters, do: name

      in_path = Enum.map(Regex.scan(~r/\{(\w+)\}/, op.path), &List.last/1)
      assert Enum.sort(declared) == Enum.sort(in_path), "#{op.id}: undeclared path params"
    end
  end

  test "a credential missing any required grant gets 403, and with them all it gets past the gate",
       ctx do
    for op <- Spec.live_operations(), role <- op.roles do
      held = Integration.allowed_grants(role)

      assert Enum.all?(op.grants, &(&1 in held)),
             "#{op.id}: #{role} cannot hold #{inspect(op.grants)}"

      for missing <- op.grants do
        token =
          provision(
            ctx,
            role,
            "#{op.id}-no-#{String.replace(missing, ":", "-")}",
            held -- [missing]
          )

        assert error_code(call(op, token), 403) == "forbidden",
               "#{op.id} (#{role}) must need #{missing}"
      end

      token = provision(ctx, role, "#{op.id}-full", held)
      response = call(op, token)

      refute response.status in [401, 403],
             "#{op.id} (#{role}) with every required grant was refused: #{response.status}"
    end
  end

  test "holding exactly the declared grants is enough, so none is under-declared", ctx do
    for op <- Spec.live_operations(), role <- op.roles do
      token = provision(ctx, role, "#{op.id}-exact", exact_grants(op, role))
      response = call(op, token)

      refute response.status in [401, 403],
             "#{op.id} (#{role}) is refused with only #{inspect(op.grants)}: the spec under-declares its grants"
    end
  end

  test "every operation that declares an Idempotency-Key rejects a request without one", ctx do
    for op <- Spec.live_operations(), op.idempotent? do
      role = hd(op.roles)
      token = provision(ctx, role, "#{op.id}-key", Integration.allowed_grants(role))

      response =
        token
        |> authorized()
        |> put_req_header("content-type", "application/json")
        |> post(request_path(op), "{}")

      assert error_code(response, 400) == "idempotency_key_required", op.id
    end
  end

  test "an unauthenticated call to every live operation is a 401 envelope" do
    for op <- Spec.live_operations() do
      response = call_without_auth(op)
      assert error_code(response, 401) == "unauthorized", op.id
    end
  end

  test "the hand-written docs agree with the spec on grants and roles" do
    documented =
      [:distributor, :manufacturer]
      |> PartnerApiDocs.sections()
      |> Enum.flat_map(& &1.endpoints)
      |> Map.new(&{{String.downcase(&1.method), normalise(&1.path)}, &1})

    # The portal page lists nearly every live operation; each one it lists must agree.
    for op <- Spec.live_operations(),
        endpoint = Map.get(documented, {Atom.to_string(op.method), normalise(op.path)}) do
      assert endpoint.grant == op.grant,
             "#{op.id}: docs say #{endpoint.grant}, spec says #{op.grant}"

      assert Enum.sort(endpoint.roles) == Enum.sort(op.roles),
             "#{op.id}: docs roles #{inspect(endpoint.roles)} differ from spec #{inspect(op.roles)}"
    end
  end

  defp normalise(path), do: Regex.replace(~r/\{[^}]+\}/, path, "{}")

  defp provision(ctx, role, namespace, grants) do
    {:ok, integration} =
      Partners.create_integration(ctx.org.id, %{
        role: role,
        namespace: String.slice(String.downcase(namespace), 0, 60),
        site_ids: [Map.fetch!(ctx.sites, role).id],
        grants: grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    token
  end

  # A credential needs at least one grant, so an operation with none (getMe)
  # is checked with an unrelated one.
  defp exact_grants(%Operation{grants: []}, _role), do: ["jobs:read"]
  defp exact_grants(%Operation{grants: grants}, _role), do: grants

  defp request_path(op) do
    values =
      for %{"in" => "path", "name" => name} <- op.parameters, into: %{}, do: {name, @uuid}

    "/partner/v1" <> Operation.path_with(op, values)
  end

  defp call(%Operation{method: :get} = op, token),
    do: token |> authorized() |> get(request_path(op))

  defp call(%Operation{method: :post} = op, token) do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", "contract-#{op.id}")
    |> post(request_path(op), "{}")
  end

  defp call(%Operation{method: method} = op, token) when method in [:patch, :delete] do
    token
    |> authorized()
    |> put_req_header("content-type", "application/json")
    |> dispatch(@endpoint, method, request_path(op), "{}")
  end

  defp call_without_auth(%Operation{method: :get} = op), do: get(build_conn(), request_path(op))

  defp call_without_auth(%Operation{method: method} = op) when method in [:patch, :delete] do
    build_conn()
    |> put_req_header("content-type", "application/json")
    |> dispatch(@endpoint, method, request_path(op), "{}")
  end

  defp call_without_auth(%Operation{method: :post} = op) do
    build_conn()
    |> put_req_header("content-type", "application/json")
    |> post(request_path(op), "{}")
  end

  defp authorized(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)

  defp error_code(response, status),
    do: response |> json_response(status) |> get_in(["error", "code"])
end
