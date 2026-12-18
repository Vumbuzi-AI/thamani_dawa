defmodule ThamaniDawaWeb.DistributorProductLive.Form do
  @moduledoc """
  The product fields shared by the distributor Add product and Edit product
  modals, and the param defaults both apply before saving.
  """
  use ThamaniDawaWeb, :html

  @doc """
  Fills the defaults distributors don't have to type: the stock unit is
  always pieces, and a blank price is stored as 0 (not priced yet).
  """
  def normalize_attrs(attrs) do
    attrs
    |> default_blank("uom", "C62")
    |> default_blank("price", "0")
  end

  defp default_blank(attrs, key, default) do
    case attrs[key] do
      value when value in [nil, ""] -> Map.put(attrs, key, default)
      _value -> attrs
    end
  end

  attr :form, Phoenix.HTML.Form, required: true

  def fields(assigns) do
    ~H"""
    <div class="grid gap-x-4 sm:grid-cols-2">
      <input type="hidden" name="product[uom]" value="C62" />
      <.input field={@form[:generic_name]} label="Generic name" />
      <.input field={@form[:brand_name]} label="Brand name" />
      <.input field={@form[:gtin]} label="GTIN" required />
      <.input
        field={@form[:net_content_quantity]}
        type="number"
        label="Each pack contains (optional)"
        placeholder="e.g. 20"
        min="1"
      />
      <.input
        field={@form[:net_content_uom]}
        type="select"
        label="What's inside"
        prompt="Tablets, capsules, ml"
        options={[
          {"Tablets", "U2"},
          {"Capsules", "AV"},
          {"Millilitres", "MLT"},
          {"Pieces", "H87"}
        ]}
      />
      <.input field={@form[:category]} label="Category" />
      <.input field={@form[:manufacturer]} label="Manufacturer" />
      <.input
        field={@form[:price]}
        type="number"
        label="Price (KSh, optional)"
        min="0"
      />
      <.input field={@form[:reorder_level]} type="number" label="Reorder level" min="0" />
    </div>
    """
  end
end
