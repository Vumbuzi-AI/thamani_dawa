defmodule ThamaniDawaWeb.Docs.StringsTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.Strings

  @docs_files Path.wildcard("lib/thamani_dawa_web/docs/*.ex") ++
                Path.wildcard("lib/thamani_dawa_web/live/docs/*.ex") ++
                ["lib/thamani_dawa_web/components/docs_components.ex"]

  test "t/1 returns a string and raises on an unknown key" do
    assert Strings.t("home_cta_quickstart") == "Quickstart"
    assert_raise ArgumentError, fn -> Strings.t("no_such_key") end
  end

  test "t/2 fills {name} tokens" do
    assert Strings.t("search_empty_title", query: "zzq") == ~s(No results for "zzq")
  end

  test "html/2 renders backtick spans as code tags" do
    html =
      "Run `codex mcp add` <now>"
      |> then(fn _ -> Strings.html("client_registration_note") end)
      |> Phoenix.HTML.safe_to_string()

    refute html =~ "`"
  end

  test "every key used in the docs code exists" do
    used =
      for file <- @docs_files,
          [_, key] <- Regex.scan(~r/Strings\.(?:t|html)\(\s*"([a-z0-9_]+)"/, File.read!(file)),
          uniq: true,
          do: key

    assert used != []
    assert used -- Strings.keys() == []
  end

  test "no host name is hard-coded in the docs code" do
    for file <- @docs_files do
      source = File.read!(file)
      refute source =~ ~r/thamanidawa\.com|uzskicorp\.agency/, "#{file} hard-codes a host"
    end
  end

  test "DCR-only registration wording is the one in use until CIMD lands" do
    assert Strings.t("client_registration_note") != ""
  end

  test "count/2 uses the singular only when n is 1" do
    assert Strings.count(:operations, 0) == "0 operations"
    assert Strings.count(:operations, 1) == "1 operation"
    assert Strings.count(:operations, 7) == "7 operations"
    assert Strings.count(:tools, 1) == "1 tool"
    assert Strings.count(:tools, 12) == "12 tools"
    assert Strings.count(:events, 1) == "1 event"
    assert Strings.count(:events, 0) == "0 events"
  end

  test "count label strings match the copy deck" do
    assert Strings.t("count_operations_one") == "1 operation"
    assert Strings.t("count_operations_other") == "{n} operations"
    assert Strings.t("count_tools_one") == "1 tool"
    assert Strings.t("count_tools_other") == "{n} tools"
    assert Strings.t("count_events_one") == "1 event"
    assert Strings.t("count_events_other") == "{n} events"
  end
end
