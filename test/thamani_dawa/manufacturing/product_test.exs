defmodule ThamaniDawa.Manufacturing.ProductTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Manufacturing.Product

  test "accepts GTIN-8, 12, 13 and 14 only with a valid check digit" do
    for gtin <- ~w(96385074 614141000036 6164005056647 06164005056647) do
      assert Product.changeset(%Product{}, %{gtin: gtin, name: "P"}).valid?, gtin
    end

    for gtin <- ~w(6164005056648 0306406152 123 616400505664A) do
      changeset = Product.changeset(%Product{}, %{gtin: gtin, name: "P"})
      refute changeset.valid?, gtin

      assert {"must be a GTIN-8, 12, 13 or 14 with a valid check digit", _} =
               changeset.errors[:gtin]
    end
  end
end
