defmodule ThamaniDawa.GS1.GlnLocation do
  @moduledoc """
  One physical location from a GS1 member-directory row.

  Matched by GLN digits. The directory row is that GLN's own address,
  building, locality, region, and coordinates. A GRP licence address is the
  company's registered office and is the same for every GLN under the
  company, so it must not be copied onto a location.
  """

  defstruct [:gln, :name, :address, :lat, :long]

  @building_keys [
    "building",
    "building_floor_street",
    "building_floor",
    "street",
    "street_address"
  ]
  @ward_keys ["ward", "ward_sub_county", "sub_county", "county"]

  def from_row(%{} = row) do
    %__MODULE__{
      gln: digits(row["gln"]),
      name: name(row),
      address: address(row),
      lat: coord(row, ["latitude", "lat"]),
      long: coord(row, ["longitude", "long", "lng"])
    }
  end

  def from_row(_row), do: nil

  def same_gln?(left, right) do
    left = digits(left)
    right = digits(right)
    is_binary(left) and left != "" and left == right
  end

  def address(row) when is_map(row) do
    parts =
      [
        first_text(row, @building_keys),
        text(row["address"]),
        text(row["location"]),
        first_text(row, @ward_keys),
        text(row["region"]),
        text(row["country"])
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce([], fn part, acc ->
        if covered?(part, acc), do: acc, else: acc ++ [part]
      end)

    case parts do
      [] -> nil
      lines -> Enum.join(lines, ", ")
    end
  end

  def address(_row), do: nil

  @doc "The description GS1 holds for this GLN, or nil when blank or a placeholder."
  def description(%{} = row), do: text(row["description"])

  defp name(row) do
    first_text(row, ["description", "company", "company_name"]) || digits(row["gln"])
  end

  defp first_text(row, keys) do
    Enum.find_value(keys, fn key -> text(Map.get(row, key)) end)
  end

  defp text(value) when is_binary(value) do
    value = String.trim(value)

    if value == "" or placeholder?(value), do: nil, else: value
  end

  defp text(_value), do: nil

  defp placeholder?(value) do
    normalized = value |> String.downcase() |> String.trim()
    normalized in ["none", "n/a", "na", "null", "not provided", ".", "-"]
  end

  defp covered?(_part, []), do: false

  defp covered?(part, acc) do
    haystack = acc |> Enum.join(" ") |> String.downcase()

    part
    |> String.downcase()
    |> String.split(~r/[^[:alnum:]]+/u, trim: true)
    |> case do
      [] -> true
      tokens -> Enum.all?(tokens, &String.contains?(haystack, &1))
    end
  end

  defp coord(row, keys) do
    Enum.find_value(keys, fn key -> parse_coord(Map.get(row, key)) end)
  end

  defp parse_coord(number) when is_float(number), do: number
  defp parse_coord(number) when is_integer(number), do: number * 1.0

  defp parse_coord(value) when is_binary(value) do
    case Float.parse(String.trim(value)) do
      {number, ""} -> number
      _ -> nil
    end
  end

  defp parse_coord(_value), do: nil

  defp digits(number) when is_integer(number), do: Integer.to_string(number)

  defp digits(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp digits(_value), do: nil
end
