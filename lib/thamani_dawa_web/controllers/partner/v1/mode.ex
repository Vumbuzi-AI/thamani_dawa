defmodule ThamaniDawaWeb.Partner.V1.Mode do
  @moduledoc """
  Live and test keys share one base URL. `use` this in every Partner API
  controller, after `use ThamaniDawaWeb, :controller`.

  - A **live** key runs the action as normal.
  - A **test** key (`td_test_`) runs reads as normal, against real data. A
    write runs the real action, so validation and error responses are the
    real ones, but inside a database transaction that is always rolled back,
    with GS1 Kenya replaced by `ThamaniDawa.GS1.MemberApiSimulator`. Nothing
    is stored, no job, webhook or GS1 call happens, and nothing is billed.

  Every call is logged against its key (`Partners.log_request/4`), and the
  response carries `thamani-mode: live | test`.
  """

  alias ThamaniDawa.{Partners, Repo}
  alias ThamaniDawa.GS1.MemberApi

  defmacro __using__(_opts) do
    quote do
      @before_compile ThamaniDawaWeb.Partner.V1.Mode
    end
  end

  defmacro __before_compile__(_env) do
    quote do
      defoverridable action: 2

      def action(conn, opts) do
        ThamaniDawaWeb.Partner.V1.Mode.run(conn, fn conn -> super(conn, opts) end)
      end
    end
  end

  @doc false
  def run(%Plug.Conn{assigns: %{partner_integration: integration}} = conn, action) do
    conn = Plug.Conn.put_resp_header(conn, "thamani-mode", Atom.to_string(integration.mode))

    conn =
      if integration.mode == :test and conn.method not in ["GET", "HEAD", "OPTIONS"],
        do: simulate(conn, action),
        else: action.(conn)

    Partners.log_request(integration, conn.method, conn.request_path, conn.status || 200)
    conn
  end

  def run(conn, action), do: action.(conn)

  defp simulate(conn, action) do
    MemberApi.with_simulator(fn ->
      {:error, {:test_mode, conn}} =
        Repo.transaction(fn -> Repo.rollback({:test_mode, action.(conn)}) end)

      conn
    end)
  end
end
