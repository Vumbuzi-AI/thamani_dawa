defmodule ThamaniDawaWeb.MCP.RateLimit do
  @moduledoc """
  A fixed-window request counter per key, kept in ETS.

  Counting is a single atomic `:ets.update_counter/4`, so concurrent requests
  never race. A supervised process owns the table and drops expired windows.
  State lives in memory on one node, so with several nodes the effective limit
  per client is the limit times the number of nodes.
  """

  use GenServer

  @table __MODULE__
  @sweep_ms :timer.minutes(1)

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Counts one request for `key`. Returns `:ok`, or `{:error, retry_after_seconds}`
  once more than `limit` requests arrive within `window_ms`.
  """
  @spec hit(term(), pos_integer(), pos_integer()) :: :ok | {:error, pos_integer()}
  def hit(key, limit, window_ms) do
    now = System.system_time(:millisecond)
    window = div(now, window_ms)

    count = :ets.update_counter(@table, {key, window}, 1, {{key, window}, 0})

    if count <= limit do
      :ok
    else
      retry_ms = (window + 1) * window_ms - now
      {:error, max(1, ceil(retry_ms / 1000))}
    end
  end

  @doc "Removes every counter. For tests."
  def reset, do: :ets.delete_all_objects(@table)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule_sweep()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:sweep, state) do
    window_ms = ThamaniDawaWeb.MCP.Config.get(:rate_window_ms)
    current = div(System.system_time(:millisecond), window_ms)
    :ets.select_delete(@table, [{{{:_, :"$1"}, :_}, [{:<, :"$1", current}], [true]}])
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_ms)
end
