defmodule ThamaniDawa.NumberFormatTest do
  use ExUnit.Case, async: true

  import ThamaniDawa.NumberFormat

  test "groups thousands" do
    assert number(0) == "0"
    assert number(999) == "999"
    assert number(1012) == "1,012"
    assert number(72_150) == "72,150"
    assert number(1_234_567) == "1,234,567"
    assert number(-72_150) == "-72,150"
    assert number(-150) == "-150"
  end

  test "keeps fractions ungrouped" do
    assert number(Decimal.new("12345.6789")) == "12,345.6789"
    assert number(1234.5) == "1,234.5"
  end

  test "passes placeholders through" do
    assert number("—") == "—"
    assert number(nil) == "0"
    assert display(nil) == nil
    assert display(1012) == "1,012"
  end
end
