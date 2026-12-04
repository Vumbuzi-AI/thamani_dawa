defmodule ThamaniDawa.Distributor.MobileInboundResolve do
  @moduledoc """
  Short-lived cache of GS1 SSCC lookups between mobile resolve and record.

  The verify step already read GS1; record should post that snapshot, not call
  `get_sscc_contents` again (the web receive flow keeps resolved deliveries in
  socket state the same way).
  """

  @table :distributor_mobile_inbound_resolve
  @ttl_ms 10 * 60 * 1000

  def put(mobile_user_id, sscc, shipper) when is_integer(mobile_user_id) and is_binary(sscc) do
    ensure_table!()
    expires = System.monotonic_time(:millisecond) + @ttl_ms
    true = :ets.insert(@table, {{mobile_user_id, sscc}, shipper, expires})
    :ok
  end

  def get(mobile_user_id, sscc) when is_integer(mobile_user_id) and is_binary(sscc) do
    ensure_table!()

    case :ets.lookup(@table, {mobile_user_id, sscc}) do
      [{{_, _}, shipper, expires}] ->
        if System.monotonic_time(:millisecond) <= expires do
          {:ok, shipper}
        else
          :ets.delete(@table, {mobile_user_id, sscc})
          :miss
        end

      [] ->
        :miss
    end
  end

  def forget(mobile_user_id, sscc) when is_integer(mobile_user_id) and is_binary(sscc) do
    ensure_table!()
    :ets.delete(@table, {mobile_user_id, sscc})
    :ok
  end

  defp ensure_table! do
    case :ets.info(@table) do
      :undefined ->
        :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])

      _ ->
        :ok
    end
  end
end
