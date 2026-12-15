defmodule ThamaniDawa.Distributor.Xlsx do
  @moduledoc false

  require Record

  Record.defrecordp(
    :xml_element,
    :xmlElement,
    Record.extract(:xmlElement, from_lib: "xmerl/include/xmerl.hrl")
  )

  Record.defrecordp(
    :xml_text,
    :xmlText,
    Record.extract(:xmlText, from_lib: "xmerl/include/xmerl.hrl")
  )

  Record.defrecordp(
    :xml_attribute,
    :xmlAttribute,
    Record.extract(:xmlAttribute, from_lib: "xmerl/include/xmerl.hrl")
  )

  @doc "Reads the first worksheet of an XLSX binary into a rectangular list of rows."
  def rows(content) when is_binary(content) do
    with :ok <- validate_archive(content),
         {:ok, files} <- :zip.extract(content, [:memory]),
         files = Map.new(files, fn {name, body} -> {List.to_string(name), body} end),
         {:ok, worksheet} <- first_worksheet(files),
         {:ok, shared_strings} <- shared_strings(files),
         {:ok, document} <- parse_xml(worksheet) do
      {:ok, worksheet_rows(document, shared_strings)}
    else
      _ -> {:error, :malformed_xlsx}
    end
  rescue
    _ -> {:error, :malformed_xlsx}
  catch
    :exit, _ -> {:error, :malformed_xlsx}
  end

  defp validate_archive(content) do
    with {:ok, entries} <- :zip.table(content) do
      size =
        Enum.reduce(entries, 0, fn
          {:zip_file, _name, file_info, _comment, _offset, _compressed_size}, total ->
            total + elem(file_info, 1)

          _entry, total ->
            total
        end)

      if size <= 20_000_000, do: :ok, else: {:error, :xlsx_too_large}
    end
  end

  defp first_worksheet(files) do
    files
    |> Enum.filter(fn {name, _body} ->
      String.starts_with?(name, "xl/worksheets/") and String.ends_with?(name, ".xml")
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> List.first()
    |> case do
      nil -> {:error, :missing_worksheet}
      {_name, body} -> {:ok, body}
    end
  end

  defp shared_strings(files) do
    case Map.get(files, "xl/sharedStrings.xml") do
      nil ->
        {:ok, []}

      body ->
        with {:ok, document} <- parse_xml(body) do
          strings =
            document
            |> descendants(:si)
            |> Enum.map(&text_content/1)

          {:ok, strings}
        end
    end
  end

  defp parse_xml(body) do
    if String.match?(body, ~r/<!DOCTYPE|<!ENTITY/i) do
      {:error, :unsafe_xml}
    else
      {document, []} = :xmerl_scan.string(String.to_charlist(body), quiet: true)
      {:ok, document}
    end
  rescue
    _ -> {:error, :malformed_xml}
  end

  defp worksheet_rows(document, shared_strings) do
    document
    |> descendants(:row)
    |> Enum.map(&worksheet_row(&1, shared_strings))
  end

  defp worksheet_row(row, shared_strings) do
    cells =
      row
      |> children(:c)
      |> Enum.map(fn cell ->
        reference = attribute(cell, :r) || "A1"
        {column_index(reference), cell_value(cell, shared_strings)}
      end)

    width = cells |> Enum.map(&elem(&1, 0)) |> Enum.max(fn -> -1 end)
    values = Map.new(cells)

    if width < 0 do
      []
    else
      for index <- 0..width, do: Map.get(values, index, "")
    end
  end

  defp cell_value(cell, shared_strings) do
    type = attribute(cell, :t)

    value =
      case type do
        "inlineStr" -> cell |> descendants(:t) |> Enum.map_join(&text_content/1)
        _ -> cell |> descendants(:v) |> List.first() |> text_content()
      end

    if type == "s" do
      case Integer.parse(value) do
        {index, ""} -> Enum.at(shared_strings, index, "")
        _ -> ""
      end
    else
      value
    end
  end

  defp column_index(reference) do
    reference
    |> String.replace(~r/[^A-Za-z].*$/, "")
    |> String.upcase()
    |> String.to_charlist()
    |> Enum.reduce(0, fn letter, acc -> acc * 26 + letter - ?A + 1 end)
    |> Kernel.-(1)
  end

  defp descendants(node, name) do
    own = if element_named?(node, name), do: [node], else: []

    nested =
      node
      |> element_content()
      |> Enum.flat_map(&descendants(&1, name))

    own ++ nested
  end

  defp children(node, name) do
    node
    |> element_content()
    |> Enum.filter(&element_named?(&1, name))
  end

  defp element_named?(node, name)
       when is_tuple(node) and elem(node, 0) == :xmlElement,
       do: xml_element(node, :name) == name

  defp element_named?(_node, _name), do: false

  defp element_content(node) when is_tuple(node) and elem(node, 0) == :xmlElement,
    do: xml_element(node, :content)

  defp element_content(_node), do: []

  defp attribute(node, name) do
    node
    |> xml_element(:attributes)
    |> Enum.find_value(fn attribute ->
      if xml_attribute(attribute, :name) == name,
        do: attribute |> xml_attribute(:value) |> List.to_string()
    end)
  end

  defp text_content(nil), do: ""

  defp text_content(node) do
    node
    |> element_content()
    |> Enum.map_join(&node_text/1)
  end

  defp node_text(child) when is_tuple(child) and elem(child, 0) == :xmlText,
    do: child |> xml_text(:value) |> List.to_string()

  defp node_text(child), do: text_content(child)
end
