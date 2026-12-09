defmodule ThamaniDawa.UploadsTest do
  use ExUnit.Case, async: false

  alias ThamaniDawa.Uploads

  setup do
    previous = Application.fetch_env(:thamani_dawa, :uploads_dir)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:thamani_dawa, :uploads_dir, value)
        :error -> Application.delete_env(:thamani_dawa, :uploads_dir)
      end
    end)
  end

  test "defaults to priv/static/uploads" do
    Application.delete_env(:thamani_dawa, :uploads_dir)

    assert Uploads.root() == "priv/static/uploads"
    assert Uploads.dir("goods_receipts") == "priv/static/uploads/goods_receipts"
  end

  test "uses the configured directory, such as a mounted volume" do
    Application.put_env(:thamani_dawa, :uploads_dir, "/var/lib/thamani_dawa/uploads")

    assert Uploads.dir("customer_returns") == "/var/lib/thamani_dawa/uploads/customer_returns"
  end
end
