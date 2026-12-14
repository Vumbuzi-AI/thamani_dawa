defmodule ThamaniDawa.NumberFormat do
  @moduledoc """
  Thousands separators for every number people read: `72,150`.

  For display only. Form values, exports, API payloads and barcodes keep the
  raw number.
  """

  @doc """
  Formats a number with thousands separators. Nil counts as zero, and text such
  as an em dash placeholder passes through unchanged.
  """
  def number(nil), do: "0"
  def number(value) when is_integer(value), do: value |> Integer.to_string() |> delimit()

  def number(value) when is_float(value),
    do: value |> :erlang.float_to_binary([:compact, decimals: 2]) |> delimit()

  def number(%Decimal{} = value), do: value |> Decimal.to_string(:normal) |> delimit()
  def number(value), do: value

  @doc "Like `number/1`, but leaves nil alone. For components whose value may be any term."
  def display(nil), do: nil
  def display(value), do: number(value)

  defp delimit("-" <> digits), do: "-" <> delimit(digits)

  defp delimit(digits) do
    case String.split(digits, ".", parts: 2) do
      [whole, fraction] -> group(whole) <> "." <> fraction
      [whole] -> group(whole)
    end
  end

  defp group(digits), do: String.replace(digits, ~r/\B(?=(\d{3})+$)/, ",")
end
