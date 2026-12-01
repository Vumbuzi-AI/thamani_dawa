defmodule ThamaniDawa.Manufacturing.Destination do
  @moduledoc """
  A shipper destination is either a GLN or, when the GLN is not known, a
  postal address. GS1 Activate accepts either form in `to`; this module
  validates the address form and builds the `to` object for GS1 requests.

  Records carry the destination in `to_*` fields: `to_gln`,
  `to_company_name`, `to_address`, `to_city`, `to_country`,
  `to_contact_name` and `to_contact_phone`.
  """

  import Ecto.Changeset

  @address_fields [
    :to_company_name,
    :to_address,
    :to_city,
    :to_country,
    :to_contact_name,
    :to_contact_phone
  ]

  @doc "The record's destination fields, including `to_gln`."
  def fields, do: [:to_gln | @address_fields]

  @doc "The address fields only."
  def address_fields, do: @address_fields

  @doc "True when the record has no GLN but carries an address with a city."
  def address?(record) do
    blank?(value(record, :to_gln)) and not blank?(value(record, :to_address)) and
      not blank?(value(record, :to_city))
  end

  @doc "True when the record has either a GLN or a complete address."
  def present?(record), do: not blank?(value(record, :to_gln)) or address?(record)

  @doc """
  The GS1 `to` object: `%{"gln" => gln}` when a GLN is set, otherwise the
  address form. Returns nil when neither is present.
  """
  def gs1_to(record) do
    cond do
      not blank?(value(record, :to_gln)) ->
        %{"gln" => value(record, :to_gln)}

      address?(record) ->
        %{
          "company_name" => value(record, :to_company_name),
          "address" => value(record, :to_address),
          "city" => value(record, :to_city),
          "country" => value(record, :to_country) || "KE",
          "contact_name" => value(record, :to_contact_name),
          "contact_phone" => gs1_phone(value(record, :to_contact_phone))
        }
        |> Enum.reject(fn {_key, v} -> blank?(v) end)
        |> Map.new()

      true ->
        nil
    end
  end

  @doc """
  Identifies a destination for grouping: `"gln:<gln>"`, or for an address
  destination the normalised company, address, city and country. Nil when
  the record has no destination.
  """
  def key(record) do
    cond do
      not blank?(value(record, :to_gln)) ->
        "gln:" <> value(record, :to_gln)

      address?(record) ->
        parts =
          [:to_company_name, :to_address, :to_city]
          |> Enum.map(&normalize_key_part(value(record, &1)))

        country = normalize_key_part(value(record, :to_country) || "KE")
        "address:" <> Enum.join(parts ++ [country], "|")

      true ->
        nil
    end
  end

  defp normalize_key_part(nil), do: ""

  defp normalize_key_part(value),
    do: value |> String.downcase() |> String.replace(~r/\s+/, " ") |> String.trim()

  @doc """
  The postal line GS1 prints for an address destination: address, town and
  postal code, then the country when it is not Kenya. Nil for GLN-only
  records without an address.
  """
  def address_line(record) do
    country = value(record, :to_country)

    [
      value(record, :to_address),
      value(record, :to_city),
      if(not blank?(country) and country != "KE", do: ThamaniDawa.Countries.name(country))
    ]
    |> Enum.reject(&blank?/1)
    |> case do
      [] -> nil
      parts -> Enum.join(parts, ", ")
    end
  end

  @doc "The receiving contact as one line, or nil."
  def contact_line(record) do
    [value(record, :to_contact_name), value(record, :to_contact_phone)]
    |> Enum.reject(&blank?/1)
    |> case do
      [] -> nil
      parts -> Enum.join(parts, " · ")
    end
  end

  @doc "Maps shipment `destination_*` fields onto the `to_*` names used here."
  def from_shipment(shipment) do
    %{
      to_gln: Map.get(shipment, :destination_gln),
      to_company_name: Map.get(shipment, :destination_company),
      to_address: Map.get(shipment, :destination_address),
      to_city: Map.get(shipment, :destination_city),
      to_country: Map.get(shipment, :destination_country),
      to_contact_name: Map.get(shipment, :destination_contact_name),
      to_contact_phone: Map.get(shipment, :destination_contact_phone)
    }
  end

  @doc "A one-line label for the destination, for pages and labels."
  def label(record) do
    company = value(record, :to_company_name)

    cond do
      not blank?(value(record, :to_gln)) and not blank?(company) ->
        "#{company} · #{value(record, :to_gln)}"

      not blank?(value(record, :to_gln)) ->
        value(record, :to_gln)

      address?(record) ->
        [company, value(record, :to_address), value(record, :to_city)]
        |> Enum.reject(&blank?/1)
        |> Enum.join(", ")

      true ->
        nil
    end
  end

  @doc """
  Validates the address form when `to_gln` is blank: company name, address
  and city are required; country is a two-letter code (default `KE`);
  phone numbers need a `+` and country code.
  """
  def validate_address(changeset) do
    if blank?(get_field(changeset, :to_gln)) and address_given?(changeset) do
      changeset
      |> update_change(:to_country, &normalize_country/1)
      |> update_change(:to_contact_phone, &trim_value/1)
      |> put_default_country()
      |> validate_required([:to_company_name, :to_address, :to_city],
        message: "is required for an address destination"
      )
      |> validate_length(:to_company_name, max: 150)
      |> validate_length(:to_address, max: 120)
      |> validate_length(:to_city, max: 60)
      |> validate_length(:to_contact_name, max: 100)
      |> validate_length(:to_contact_phone, max: 40)
      |> validate_inclusion(:to_country, ThamaniDawa.Countries.codes(),
        message: "is not a recognised country"
      )
    else
      changeset
    end
  end

  @doc """
  Validates an address destination given as a params map (string or atom
  keys, `to_*` names). Returns a keyword list of `{field, {message, []}}`,
  empty when the address is valid.
  """
  def errors(params) when is_map(params) do
    types = Map.new(fields(), &{&1, :string})

    given =
      Map.new(fields(), fn field ->
        {field, Map.get(params, field) || Map.get(params, Atom.to_string(field))}
      end)

    values = Map.put(given, :to_gln, nil)

    changeset =
      {%{}, types}
      |> cast(values, Map.keys(types))
      |> force_address_check()
      |> validate_address()

    changeset.errors
  end

  defp force_address_check(changeset) do
    if address_given?(changeset),
      do: changeset,
      else: add_error(changeset, :to_address, "is required for an address destination")
  end

  @doc "A readable label for an address field, for error messages."
  def field_label(:to_company_name), do: "Company name"
  def field_label(:to_address), do: "Address"
  def field_label(:to_city), do: "City"
  def field_label(:to_country), do: "Country"
  def field_label(:to_contact_name), do: "Contact name"
  def field_label(:to_contact_phone), do: "Contact phone"
  def field_label(field), do: to_string(field)

  @doc "Clears the address fields when a GLN is chosen instead."
  def clear_address_when_gln(changeset) do
    if blank?(get_field(changeset, :to_gln)) do
      changeset
    else
      Enum.reduce([:to_city, :to_country, :to_contact_name, :to_contact_phone], changeset, fn
        field, acc -> put_change(acc, field, nil)
      end)
    end
  end

  defp address_given?(changeset) do
    Enum.any?([:to_address, :to_city], &(not blank?(get_field(changeset, &1))))
  end

  defp put_default_country(changeset) do
    if blank?(get_field(changeset, :to_country)),
      do: put_change(changeset, :to_country, "KE"),
      else: changeset
  end

  defp normalize_country(nil), do: nil
  defp normalize_country(value), do: value |> String.trim() |> String.upcase()

  defp trim_value(nil), do: nil
  defp trim_value(value), do: String.trim(value)

  defp gs1_phone(nil), do: nil

  defp gs1_phone(value) do
    digits = String.replace(value, ~r/[\s\-\.\(\)]/, "")
    if Regex.match?(~r/\A\+[1-9]\d{6,14}\z/, digits), do: digits
  end

  defp value(%{} = record, key) do
    case Map.get(record, key) || Map.get(record, Atom.to_string(key)) do
      v when is_binary(v) -> String.trim(v)
      v -> v
    end
  end

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false
end
