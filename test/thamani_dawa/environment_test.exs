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

  test "defaults to production and follows config" do
    assert Environment.current() == :production
    assert Environment.production?()

    Application.put_env(:thamani_dawa, :environment, :sandbox)
    on_exit(fn -> Application.put_env(:thamani_dawa, :environment, :production) end)

    assert Environment.sandbox?()
  end
end
