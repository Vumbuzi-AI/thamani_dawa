defmodule ThamaniDawa.EnvironmentTest do
  use ExUnit.Case, async: false

  alias ThamaniDawa.Environment

  test "parses TD_ENVIRONMENT values" do
    assert Environment.parse(nil) == {:ok, :production}
    assert Environment.parse("") == {:ok, :production}
    assert Environment.parse("Sandbox ") == {:ok, :sandbox}
    assert Environment.parse("production") == {:ok, :production}
    assert Environment.parse("staging") == :error
  end

  test "a release needs TD_ENVIRONMENT set, and local development defaults to sandbox" do
    assert Environment.resolve(nil, :prod) == {:error, :missing}
    assert Environment.resolve("", :prod) == {:error, :missing}
    assert Environment.resolve("production", :prod) == {:ok, :production}
    assert Environment.resolve(nil, :dev) == {:ok, :sandbox}
    assert Environment.resolve("production", :dev) == {:ok, :production}
    assert Environment.resolve(nil, :test) == {:ok, :production}
    assert Environment.resolve("staging", :dev) == {:error, :invalid}
  end

  test "defaults to production and follows config" do
    assert Environment.current() == :production
    assert Environment.production?()

    Application.put_env(:thamani_dawa, :environment, :sandbox)
    on_exit(fn -> Application.put_env(:thamani_dawa, :environment, :production) end)

    assert Environment.sandbox?()
  end
end
