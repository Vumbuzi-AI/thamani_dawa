defmodule ThamaniDawa.GS1Decoder do
  @moduledoc """
  Decodes a GS1 element string — the payload of a scanned GS1 DataMatrix or
  GS1-128 barcode — into the Application Identifiers this system acts on
  (§3 of project.md):

    * `01`  GTIN (fixed, 14 digits)
    * `00`  SSCC — pallet/case label serial shipping container code (fixed, 18 digits)
    * `02`  GTIN of the trade items inside a logistics unit (fixed, 14 digits).
      Accepted so a shipper label still yields its SSCC. Not returned.
    * `10`  Batch/lot number (variable, up to 20 characters)
    * `11`  Production date, `YYMMDD` (fixed, 6 digits)
    * `17`  Expiry date, `YYMMDD` (fixed, 6 digits)
    * `21`  Serial number (variable, up to 20 characters)
    * `37`  Count of trade items on a logistics unit (variable, up to 8 digits).
      Accepted so a shipper label still yields its SSCC. Not returned.
    * `400` Customer purchase order number (variable, up to 30 characters).
      Accepted so a logistics label still yields its SSCC. Not returned.
    * `414` GLN (fixed, 13 digits) — resolves a site, see `ThamaniDawa.Sites.get_site_by_gln/2`

  Per the GS1 General Specifications, a variable-length AI's value runs up
  to the FNC1/group-separator character (ASCII 29) when another AI
  follows, or to the end of the string when it's the last element.
  """

  @gs <<29>>

  @fixed_length_ais %{"00" => 18, "01" => 14, "02" => 14, "11" => 6, "17" => 6, "414" => 13}
  @variable_length_ais ~w(10 21 37 400)
  @known_ais Map.keys(@fixed_length_ais) ++ @variable_length_ais
  @max_variable_length %{"10" => 20, "21" => 20, "37" => 8, "400" => 30}

  @field_by_ai %{
    "00" => :sscc,
    "01" => :gtin,
    "10" => :batch_no,
    "11" => :production_date,
    "17" => :expiry_date,
    "21" => :serial,
    "414" => :gln
  }

  @identifier_lengths %{gtin: 14, gln: 13, sscc: 18}

  @empty_result %{
    sscc: nil,
    gtin: nil,
    batch_no: nil,
    production_date: nil,
    expiry_date: nil,
    serial: nil,
    gln: nil
  }

  @doc """
  Parses a raw GS1 element string into `%{gtin:, batch_no:, production_date:,
  expiry_date:, serial:, gln:}`. Fields absent from the scanned data are
  `nil`; `production_date`/`expiry_date` come back as `Date` structs.

  Returns `{:error, reason}` if the string contains an AI this system
  doesn't handle, or a value that doesn't parse (wrong length, non-numeric
  digits, invalid date).
  """
  def parse(data, opts \\ []) when is_binary(data) do
    data = normalize_input(data)
    check? = Keyword.get(opts, :check_identifiers, true)

    with {:ok, ais} <- parse_elements(data) do
      build_result(ais, check?)
    end
  end

  @doc """
  Splits scanner input that may hold several codes run together into one
  string per code. A new code starts when an AI repeats, at a line break, or
  at a symbology identifier. Input that isn't a GS1 element string is split
  at separators, so typed serials come back one per entry.
  """
  def split(data) when is_binary(data) do
    data
    |> String.replace(["]d2", "]C1", "]Q3"], "\n")
    |> String.split(["\r\n", "\n", "\r"], trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> join_parenthesized_lines()
    |> Enum.flat_map(&split_chunk/1)
  end

  defp join_parenthesized_lines(lines) do
    lines
    |> Enum.chunk_while(
      [],
      fn
        "(" <> _ = line, ["(" <> _ | _] = acc -> {:cont, [line | acc]}
        line, [] -> {:cont, [line]}
        line, acc -> {:cont, acc |> Enum.reverse() |> Enum.join(), [line]}
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, acc |> Enum.reverse() |> Enum.join(), []}
      end
    )
  end

  defp split_chunk("(" <> _ = chunk) do
    case Regex.scan(~r/\((\d{2,3})\)([^()]*)/, chunk) do
      [] ->
        [chunk]

      matches ->
        matches
        |> Enum.map(fn [_, ai, v] -> {ai, v} end)
        |> group_codes(&"(#{&1})#{&2}", "")
        |> keep_single(chunk)
    end
  end

  defp split_chunk(chunk) do
    gs_chunk = chunk |> String.replace(["\t", "~"], @gs) |> String.trim_leading(@gs)

    case walk_elements(strip_gs(gs_chunk), []) do
      {:ok, [_ | _] = elements} ->
        elements |> group_codes(&(&1 <> &2), @gs) |> keep_single(chunk)

      _ ->
        gs_chunk
        |> String.split(@gs, trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
    end
  end

  defp keep_single([_one], chunk), do: [chunk]
  defp keep_single(codes, _chunk), do: codes

  defp walk_elements(<<>>, acc), do: {:ok, Enum.reverse(acc)}

  defp walk_elements(rest, acc) do
    with {:ok, ai, rest} <- take_ai(rest),
         {:ok, value, rest} <- take_value(ai, rest) do
      walk_elements(strip_gs(rest), [{ai, value} | acc])
    end
  end

  defp group_codes(elements, render, joiner) do
    elements
    |> Enum.reduce([], fn {ai, _} = element, groups ->
      case groups do
        [current | done] ->
          if List.keymember?(current, ai, 0),
            do: [[element], current | done],
            else: [[element | current] | done]

        [] ->
          [[element]]
      end
    end)
    |> Enum.reverse()
    |> Enum.map(fn group ->
      group |> Enum.reverse() |> Enum.map_join(joiner, fn {ai, v} -> render.(ai, v) end)
    end)
  end

  @doc """
  Returns the 18-digit SSCC from a logistics label when AI `00` is present.

  Unlike `parse/1`, unknown AIs such as `402` do not cause an error — shipper
  labels often carry partner-specific AIs alongside the SSCC.
  """
  def extract_sscc(data, opts \\ []) when is_binary(data) do
    check? = Keyword.get(opts, :check_identifiers, true)

    case find_sscc(String.trim(data)) do
      {:ok, sscc} -> if not check? or valid_check_digit?(sscc), do: {:ok, sscc}, else: :error
      :error -> :error
    end
  end

  defp find_sscc(trimmed) do

    cond do
      Regex.match?(~r/^\d{18}$/, trimmed) ->
        {:ok, trimmed}

      match = Regex.run(~r/\(00\)(\d{18})/, trimmed) ->
        {:ok, Enum.at(match, 1)}

      true ->
        normalized = normalize_input(trimmed)

        case Regex.run(~r/(?:^|\x1d)00(\d{18})/, normalized) do
          [_, sscc] ->
            {:ok, sscc}

          _ ->
            case Regex.run(~r/^00(\d{18})/, strip_gs(normalized)) do
              [_, sscc] -> {:ok, sscc}
              _ -> :error
            end
        end
    end
  end

  defp parse_elements("(" <> _ = data), do: parse_parenthesized(data, %{})
  defp parse_elements(data), do: do_parse(strip_gs(data), %{})

  # GS1 scanners commonly prepend an AIM symbology identifier to DataMatrix
  # output. It describes the symbol and is not part of the element string.
  defp normalize_input(data) do
    data
    |> String.trim()
    |> strip_symbology_identifier()
    |> String.replace(["\t", "~"], @gs)
    |> String.trim_leading(@gs)
  end

  defp strip_symbology_identifier("]d2" <> rest), do: rest
  defp strip_symbology_identifier("]C1" <> rest), do: rest
  defp strip_symbology_identifier("]Q3" <> rest), do: rest
  defp strip_symbology_identifier(data), do: data

  # Parenthesized AI notation is human-readable, not the raw scanner payload,
  # but accepting it makes printed labels and scanner profiles that emit it
  # usable without weakening the strict raw GS1 parser below.
  defp parse_parenthesized("", acc) when map_size(acc) > 0, do: {:ok, acc}

  defp parse_parenthesized(data, acc) do
    case Regex.run(~r/^\((\d{2,3})\)([^()]*)/, data) do
      [matched, ai, value] when ai in @known_ais ->
        remaining = binary_part(data, byte_size(matched), byte_size(data) - byte_size(matched))

        if Map.has_key?(acc, ai) do
          {:error, {:duplicate_ai, ai}}
        else
          parse_parenthesized(remaining, Map.put(acc, ai, String.trim(value)))
        end

      [_matched, ai, _value] ->
        {:error, {:unrecognized_ai, ai}}

      _ ->
        {:error, {:invalid_parenthesized_gs1, data}}
    end
  end

  defp do_parse(<<>>, acc), do: {:ok, acc}

  defp do_parse(rest, acc) do
    with {:ok, ai, rest} <- take_ai(rest),
         {:ok, value, rest} <- take_value(ai, rest) do
      do_parse(strip_gs(rest), Map.put(acc, ai, value))
    end
  end

  defp take_ai("400" <> rest), do: {:ok, "400", rest}
  defp take_ai("414" <> rest), do: {:ok, "414", rest}
  defp take_ai(<<ai::binary-size(2), rest::binary>>) when ai in @known_ais, do: {:ok, ai, rest}
  defp take_ai(rest), do: {:error, {:unrecognized_ai, rest}}

  defp take_value(ai, rest) do
    case Map.fetch(@fixed_length_ais, ai) do
      {:ok, length} -> take_fixed_value(ai, rest, length)
      :error -> take_variable_value(ai, rest)
    end
  end

  defp take_fixed_value(_ai, rest, length) when byte_size(rest) >= length do
    <<value::binary-size(^length), remainder::binary>> = rest
    {:ok, value, remainder}
  end

  defp take_fixed_value(ai, _rest, _length), do: {:error, {:invalid_length, ai}}

  defp take_variable_value(ai, rest) do
    case String.split(rest, @gs, parts: 2) do
      [value, remainder] -> {:ok, value, remainder}
      [value] -> take_unseparated_value(value, Map.fetch!(@max_variable_length, ai))
    end
  end

  defp take_unseparated_value(value, max) when byte_size(value) <= max, do: {:ok, value, ""}

  defp take_unseparated_value(value, max) do
    split_at_text_gs(value, max) || split_at_valid_tail(value, max) || {:ok, value, ""}
  end

  defp split_at_text_gs(value, max) do
    ~r/029/
    |> Regex.scan(value, return: :index)
    |> Enum.find_value(fn [{at, 3}] ->
      <<head::binary-size(^at), "029", tail::binary>> = value
      if at in 1..max and valid_tail?(tail), do: {:ok, head, tail}
    end)
  end

  defp split_at_valid_tail(value, max) do
    Enum.find_value(1..min(max, byte_size(value) - 1), fn length ->
      <<head::binary-size(^length), tail::binary>> = value
      if valid_tail?(tail), do: {:ok, head, tail}
    end)
  end

  defp valid_tail?(tail) do
    with {:ok, ais} <- do_parse(tail, %{}),
         {:ok, _} <- build_result(ais, false) do
      true
    else
      _ -> false
    end
  end

  defp strip_gs(@gs <> rest), do: strip_gs(rest)
  defp strip_gs(rest), do: rest

  defp build_result(ais, check?) do
    Enum.reduce_while(@field_by_ai, {:ok, @empty_result}, &put_cast_field(ais, check?, &1, &2))
  end

  defp put_cast_field(ais, check?, {ai, field}, {:ok, acc}) do
    case Map.fetch(ais, ai) do
      :error -> {:cont, {:ok, acc}}
      {:ok, raw} -> cast_and_put_field(acc, field, raw, check?)
    end
  end

  defp cast_and_put_field(acc, field, raw, check?) do
    case cast_field(field, raw, check?) do
      {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  defp cast_field(field, raw, false) when field in [:gtin, :gln, :sscc], do: validate_digits(raw)

  defp cast_field(field, raw, true) when field in [:gtin, :gln, :sscc] do
    with {:ok, raw} <- validate_digits(raw),
         :ok <- validate_length(field, raw) do
      validate_check_digit(raw)
    end
  end

  defp cast_field(field, raw, _check?), do: cast_field(field, raw)
  defp cast_field(field, raw) when field in [:production_date, :expiry_date], do: parse_date(raw)
  defp cast_field(_field, raw), do: {:ok, raw}

  defp validate_digits(raw) do
    if String.match?(raw, ~r/^\d+$/) do
      {:ok, raw}
    else
      {:error, {:invalid_digits, raw}}
    end
  end

  defp validate_length(field, raw) do
    if byte_size(raw) == Map.fetch!(@identifier_lengths, field),
      do: :ok,
      else: {:error, {:invalid_length, field}}
  end

  @doc "True when the last digit of a GS1 identifier is its mod-10 check digit."
  def valid_check_digit?(digits) when is_binary(digits) and byte_size(digits) > 1 do
    if String.match?(digits, ~r/^\d+$/) do
      {body, check} = String.split_at(digits, -1)
      check_digit(body) == String.to_integer(check)
    else
      false
    end
  end

  def valid_check_digit?(_digits), do: false

  defp check_digit(body) do
    sum =
      body
      |> String.graphemes()
      |> Enum.reverse()
      |> Enum.with_index()
      |> Enum.reduce(0, fn {digit, index}, acc ->
        acc + String.to_integer(digit) * if(rem(index, 2) == 0, do: 3, else: 1)
      end)

    rem(10 - rem(sum, 10), 10)
  end

  defp validate_check_digit(raw) do
    if valid_check_digit?(raw), do: {:ok, raw}, else: {:error, {:invalid_check_digit, raw}}
  end

  defp parse_date(<<yy::binary-size(2), mm::binary-size(2), dd::binary-size(2)>> = raw) do
    with {yy, ""} <- Integer.parse(yy),
         {mm, ""} <- Integer.parse(mm),
         {dd, ""} <- Integer.parse(dd) do
      build_date(century(yy) + yy, mm, dd)
    else
      _ -> {:error, {:invalid_date, raw}}
    end
  end

  defp parse_date(raw), do: {:error, {:invalid_date, raw}}

  defp century(yy) when yy <= 49, do: 2000
  defp century(_yy), do: 1900

  # GS1 rule: day `00` means the last day of the given month.
  defp build_date(year, month, 0) do
    case Date.new(year, month, 1) do
      {:ok, date} -> build_date(year, month, Date.days_in_month(date))
      {:error, reason} -> {:error, {:invalid_date, reason}}
    end
  end

  defp build_date(year, month, day) do
    case Date.new(year, month, day) do
      {:ok, date} -> {:ok, date}
      {:error, reason} -> {:error, {:invalid_date, reason}}
    end
  end
end
