defmodule ThamaniDawa.RegistryCache do
  @moduledoc """
  Short-lived cache for external lookups (GS1 GRP/GLN, PPB facilities
  register, and manufacturer GS1 reads) — mirrors
  `ThamaniDawa.LoginRateLimiter`'s shape (a plain map in GenServer state, no
  ETS or external dependency).

  This exists to absorb near-duplicate lookups for the same identifier in
  quick succession: a user correcting a typo and re-triggering the debounced
  check, a page refreshed while GS1 is slow, and the background verification
  workers (`Grp.PrefixVerificationWorker`, `Grp.GlnVerificationWorker`,
  `Ppb.VerificationWorker`) re-checking the same identifier moments after
  the live signup check already resolved it. Licences are typically renewed
  annually, so a short TTL here carries negligible risk of ever serving a
  stale answer.

  Only definitive answers are cached — transient failures (`:provider_error`,
  `:timeout`, `:unauthorized`) are never cached, so an outage doesn't get
  "remembered" past its actual duration. Callers can invalidate one key with
  `delete/1` when they know the upstream data changed. Disable entirely via
  `config :thamani_dawa, #{inspect(__MODULE__)}, enabled: false` (set in
  `config/test.exs`, so the test suite's per-test registry stubs are never
  shadowed by a result cached from a different test).
  """

  use GenServer

  @ttl_ms :timer.minutes(10)

  def start_link(_opts), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)

  @doc """
  Returns the cached value for `key` if present and still fresh; otherwise
  calls `fun.()`, caches the result if `cacheable?.(result)` is true, and
  returns it. Pass `ttl_ms: ms` to override the default lifetime for the
  entry. Caching is skipped entirely when disabled via config.
  """
  def fetch(key, fun, cacheable? \\ &default_cacheable?/1, opts \\ [])
      when is_function(fun, 0) and is_function(cacheable?, 1) and is_list(opts) do
    if enabled?() do
      fetch_cached(key, fun, cacheable?, opts)
    else
      fun.()
    end
  end

  defp fetch_cached(key, fun, cacheable?, opts) do
    stale_if_error_ms = Keyword.get(opts, :stale_if_error_ms, 0)

    case get(key, stale_if_error_ms) do
      {:fresh, value} -> value
      {:stale, stale_value} -> refresh_or_stale(key, stale_value, fun, cacheable?, opts)
      :miss -> cache_miss(key, fun, cacheable?, opts)
    end
  end

  defp refresh_or_stale(key, stale_value, fun, cacheable?, opts) do
    value = fun.()

    if cacheable?.(value) do
      put(key, value, Keyword.get(opts, :ttl_ms, @ttl_ms))
      value
    else
      stale_value
    end
  end

  defp cache_miss(key, fun, cacheable?, opts) do
    value = fun.()

    if cacheable?.(value) do
      put(key, value, Keyword.get(opts, :ttl_ms, @ttl_ms))
    end

    value
  end

  @doc "Drops `key` from the cache, so the next `fetch/4` calls `fun` again."
  def delete(key) do
    GenServer.call(__MODULE__, {:delete, key})
  catch
    :exit, _reason -> :ok
  end

  # The cache is a convenience, not a dependency a registry lookup should
  # ever fail because of — if the GenServer is momentarily unavailable
  # (e.g. a deploy rollover), treat it as a cache miss rather than crashing
  # the caller.
  defp get(key, stale_if_error_ms) do
    GenServer.call(__MODULE__, {:get, key, stale_if_error_ms})
  catch
    :exit, _reason -> :miss
  end

  defp put(key, value, ttl_ms) do
    GenServer.cast(__MODULE__, {:put, key, value, ttl_ms})
  catch
    :exit, _reason -> :ok
  end

  @doc false
  def default_cacheable?({:ok, _}), do: true
  def default_cacheable?({:ok, _, _}), do: true
  def default_cacheable?(_result), do: false

  @impl true
  def init(state), do: {:ok, state}

  @impl true
  def handle_call({:get, key, stale_if_error_ms}, _from, state) do
    now = System.monotonic_time(:millisecond)

    case Map.fetch(state, key) do
      {:ok, {value, expires_at}} when expires_at > now ->
        {:reply, {:fresh, value}, prune(state, now)}

      {:ok, {value, expires_at}} when expires_at + stale_if_error_ms > now ->
        {:reply, {:stale, value}, prune(state, now, key)}

      _other ->
        {:reply, :miss, prune(state, now)}
    end
  end

  @impl true
  def handle_call({:delete, key}, _from, state) do
    {:reply, :ok, Map.delete(state, key)}
  end

  @impl true
  def handle_cast({:put, key, value, ttl_ms}, state) do
    expires_at = System.monotonic_time(:millisecond) + ttl_ms
    {:noreply, Map.put(state, key, {value, expires_at})}
  end

  defp prune(state, now, keep_key \\ nil) do
    state
    |> Enum.filter(fn {key, {_value, expires_at}} -> key == keep_key or expires_at > now end)
    |> Map.new()
  end

  defp enabled?, do: Application.get_env(:thamani_dawa, __MODULE__, [])[:enabled] != false
end
