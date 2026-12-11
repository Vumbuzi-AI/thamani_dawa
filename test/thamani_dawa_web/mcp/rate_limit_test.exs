defmodule ThamaniDawaWeb.MCP.RateLimitTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.MCP.RateLimit

  defp key, do: {:test, System.unique_integer([:positive])}

  test "allows up to the limit in a window, then reports seconds until the next window" do
    key = key()
    window = 60_000

    for _ <- 1..3, do: assert(RateLimit.hit(key, 3, window) == :ok)
    assert {:error, retry_after} = RateLimit.hit(key, 3, window)
    assert retry_after in 1..60
  end

  test "keys are independent" do
    a = key()
    b = key()
    assert RateLimit.hit(a, 1, 60_000) == :ok
    assert {:error, _} = RateLimit.hit(a, 1, 60_000)
    assert RateLimit.hit(b, 1, 60_000) == :ok
  end

  test "a new window starts a fresh count" do
    key = key()
    assert RateLimit.hit(key, 1, 20) == :ok
    Process.sleep(25)
    assert RateLimit.hit(key, 1, 20) == :ok
  end

  test "concurrent requests never exceed the limit" do
    key = key()

    results =
      1..200
      |> Task.async_stream(fn _ -> RateLimit.hit(key, 50, 60_000) end, max_concurrency: 32)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.count(results, &(&1 == :ok)) == 50
  end

  test "the supervisor tree starts the limiter" do
    assert Process.whereis(RateLimit)
  end
end
