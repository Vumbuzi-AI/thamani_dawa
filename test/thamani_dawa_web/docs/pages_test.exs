defmodule ThamaniDawaWeb.Docs.PagesTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.{Nav, Pages}

  test "every page renders with a title, html and a matching nav entry" do
    for id <- Pages.ids() do
      assert {:ok, page} = Pages.fetch(id)
      assert page.title != ""
      assert page.html != ""
      assert Nav.page!(id).built?
    end
  end

  test "unknown pages are an error" do
    assert Pages.fetch(:nope) == :error
  end

  test "pending GS1 and versioning copy stays bracketed, not invented" do
    {:ok, rate} = Pages.fetch(:rate_limits)
    {:ok, versioning} = Pages.fetch(:versioning)
    assert rate.html =~ "["
    assert versioning.html =~ "["
  end
end
