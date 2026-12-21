defmodule ThamaniDawaWeb.Partner.V1.FallbackController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  @methods ~w(GET POST PATCH PUT DELETE)

  def unmatched(conn, _params) do
    case allowed_methods(conn) do
      [] ->
        ErrorJSON.send(conn, :not_found)

      methods ->
        conn
        |> put_resp_header("allow", Enum.join(methods, ", "))
        |> ErrorJSON.send(:method_not_allowed)
    end
  end

  defp allowed_methods(conn) do
    Enum.filter(@methods, fn method ->
      case Phoenix.Router.route_info(ThamaniDawaWeb.Router, method, conn.path_info, conn.host) do
        %{plug: plug} -> plug != __MODULE__
        _ -> false
      end
    end)
  end
end
