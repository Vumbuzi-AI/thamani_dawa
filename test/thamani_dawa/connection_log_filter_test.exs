defmodule ThamaniDawa.ConnectionLogFilterTest do
  use ExUnit.Case, async: false

  alias ThamaniDawa.ConnectionLogFilter

  test "filters only the matching HTTP TCP abort report" do
    assert :stop = ConnectionLogFilter.filter(report(), nil)
  end

  test "retains real crashes, websocket failures, other sockets, and application messages" do
    event = report()
    {:report, data} = event.msg

    for changed <- [
          %{data | reason: :unexpected_failure},
          %{data | last_message: {:tcp_error, :another_socket, :econnaborted}},
          %{
            data
            | state:
                {struct(ThousandIsland.Socket, socket: :socket),
                 %{handler_module: Bandit.WebSocket.Handler}}
          },
          %{data | state: {:unrelated, %{handler_module: Bandit.HTTP1.Handler}}},
          %{data | label: {:other, :terminate}}
        ] do
      assert :ignore = ConnectionLogFilter.filter(%{event | msg: {:report, changed}}, nil)
    end

    assert :ignore =
             ConnectionLogFilter.filter(%{level: :error, msg: {:string, "econnaborted"}}, nil)
  end

  defmodule AbortedConnection do
    use GenServer
    def init(state), do: {:ok, state}

    def handle_info({:tcp_error, :socket, :econnaborted}, state),
      do: {:stop, :econnaborted, state}
  end

  test "matches the real OTP termination report shape" do
    owner = self()
    id = :td_abort_report_test

    :ok =
      :logger.add_primary_filter(
        id,
        {fn event, _ ->
           case event do
             %{msg: {:report, %{label: {:gen_server, :terminate}}}} ->
               send(owner, {:report, event})

             _ ->
               :ok
           end

           :ignore
         end, nil}
      )

    on_exit(fn -> :logger.remove_primary_filter(id) end)
    {:report, %{state: state}} = report().msg

    ExUnit.CaptureLog.capture_log(fn ->
      {:ok, pid} = GenServer.start(AbortedConnection, state)
      monitor = Process.monitor(pid)
      # Use the TCP message as the actual last message, just like Thousand Island.
      send(pid, {:tcp_error, :socket, :econnaborted})
      assert_receive {:DOWN, ^monitor, :process, ^pid, :econnaborted}
      assert_receive {:report, event}
      assert :stop = ConnectionLogFilter.filter(event, nil)
    end)
  end

  defp report do
    %{
      level: :error,
      meta: %{},
      msg:
        {:report,
         %{
           label: {:gen_server, :terminate},
           reason: :econnaborted,
           last_message: {:tcp_error, :socket, :econnaborted},
           state:
             {struct(ThousandIsland.Socket, socket: :socket),
              %{handler_module: Bandit.HTTP1.Handler}}
         }}
    }
  end
end
