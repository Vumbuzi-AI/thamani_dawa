defmodule ThamaniDawa.ConnectionLogFilter do
  @moduledoc """
  Filters the expected development HTTP connection abort reported by OTP.

  Thousand Island 1.6 returns a bare :econnaborted for asynchronous TCP errors,
  so OTP emits a crash report even when an HTTP client has simply gone away.
  Match the original structured report, never a substring in application logs.
  """

  def install do
    :logger.remove_primary_filter(:td_expected_http_abort)
    :logger.add_primary_filter(:td_expected_http_abort, {&__MODULE__.filter/2, nil})
  end

  def filter(
        %{
          msg:
            {:report,
             %{
               label: {:gen_server, :terminate},
               reason: :econnaborted,
               last_message: {:tcp_error, raw_socket, :econnaborted},
               state:
                 {%ThousandIsland.Socket{socket: raw_socket},
                  %{handler_module: Bandit.HTTP1.Handler}}
             }}
        },
        _extra
      ),
      do: :stop

  def filter(_event, _extra), do: :ignore
end
