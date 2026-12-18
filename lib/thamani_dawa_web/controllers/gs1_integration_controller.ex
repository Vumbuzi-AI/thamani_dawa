defmodule ThamaniDawaWeb.Gs1IntegrationController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Epcis.Client
  alias ThamaniDawa.Organizations

  plug :authenticate_gs1

  def track_and_trace_status(conn, %{"member_id" => member_id, "site_role" => role})
      when role in ["manufacturer", "distributor"] and is_binary(member_id) and member_id != "" do
    status = connection_status(Organizations.get_gs1_member_organization(member_id), role)

    conn
    |> put_resp_header("cache-control", "no-store")
    |> json(%{member_id: member_id, site_role: role, status: status})
  end

  def track_and_trace_status(conn, _params),
    do:
      conn
      |> put_status(422)
      |> json(%{error: "member_id and a manufacturer or distributor site_role are required"})

  defp connection_status(nil, _role), do: "account_required"
  defp connection_status(%{is_active: false}, _role), do: "account_required"

  defp connection_status(organization, role) do
    {model, key} =
      case role do
        "manufacturer" -> {:manufacturer, organization.epcis_manufacturer_api_key}
        "distributor" -> {:distributor, organization.epcis_distributor_api_key}
      end

    if model in (organization.operating_models || []) and is_binary(key) and byte_size(key) > 0 do
      case Client.verify_key(role, key) do
        :ok -> "ready"
        {:error, reason} when reason in [:unauthorized, :forbidden] -> "key_invalid"
        _ -> "unavailable"
      end
    else
      "key_required"
    end
  end

  defp authenticate_gs1(conn, _opts) do
    secret = Application.get_env(:thamani_dawa, :gs1_integration_secret)

    supplied =
      case get_req_header(conn, "authorization") do
        ["Bearer " <> token] -> token
        _ -> ""
      end

    if is_binary(secret) and byte_size(secret) >= 32 and
         Plug.Crypto.secure_compare(secret, supplied) do
      conn
    else
      conn |> put_status(401) |> json(%{error: "Unauthorized"}) |> halt()
    end
  end
end
