defmodule ThamaniDawaWeb.Partner.V1.ErrorJSONTest do
  use ThamaniDawaWeb.ConnCase, async: true

  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  defp send_error(reason) do
    build_conn()
    |> Plug.Conn.put_resp_header("x-request-id", "req-1")
    |> ErrorJSON.send(reason)
  end

  test "a pallet build already running is a 409 that says when to retry" do
    conn = send_error({:state_conflict, :active_session_exists})

    assert conn.status == 409
    assert Plug.Conn.get_resp_header(conn, "retry-after") == ["5"]

    assert %{"error" => %{"details" => %{"reason" => "active_session_exists"}}} =
             Jason.decode!(conn.resp_body)
  end

  test "other conflicts carry no retry hint" do
    assert Plug.Conn.get_resp_header(send_error({:state_conflict, :lot_exists}), "retry-after") ==
             []
  end
end
