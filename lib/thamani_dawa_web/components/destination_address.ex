defmodule ThamaniDawaWeb.DestinationAddress do
  @moduledoc """
  The address form used when a destination has no GLN, plus the link that
  switches between GLN search and address entry. GS1 accepts the address in
  place of `to.gln` when issuing shippers.

  `fields` maps each address part to the form field it lives in, so the same
  component serves `to_*` (batches, packing) and `destination_*` (shipments).
  """

  use Phoenix.Component

  import ThamaniDawaWeb.TDComponents, only: [td_input: 1, td_select: 1]

  @to_fields %{
    company: :to_company_name,
    address: :to_address,
    city: :to_city,
    country: :to_country,
    contact_name: :to_contact_name,
    contact_phone: :to_contact_phone
  }

  @doc "The `to_*` field names used by batches and shippers."
  def to_fields, do: @to_fields

  attr :id, :string, required: true
  attr :address_mode, :boolean, required: true
  attr :event, :string, default: "toggle_address_destination"
  attr :target, :any, default: nil

  def address_toggle(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      class="td-link text-sm"
      phx-click={@event}
      phx-target={@target}
    >
      {if @address_mode, do: "Search by GLN instead", else: "No GLN? Enter address"}
    </button>
    """
  end

  attr :id, :string, required: true
  attr :form, Phoenix.HTML.Form, required: true
  attr :fields, :map, default: @to_fields

  def address_fields(assigns) do
    ~H"""
    <div id={@id} class="td-stack">
      <p class="td-note">
        GS1 records this address on the shipper label in place of a GLN.
      </p>
      <.td_input
        field={@form[@fields.company]}
        id={"#{@id}-company"}
        label="Company name"
        maxlength="150"
        autocomplete="organization"
      />
      <.td_input
        field={@form[@fields.address]}
        id={"#{@id}-address"}
        label="Street or physical address"
        maxlength="120"
        autocomplete="street-address"
      />
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <.td_input
          field={@form[@fields.city]}
          id={"#{@id}-city"}
          label="Town or city"
          maxlength="60"
        />
        <.td_select
          field={@form[@fields.country]}
          id={"#{@id}-country"}
          label="Country"
          options={ThamaniDawa.Countries.options()}
        />
        <.td_input
          field={@form[@fields.contact_name]}
          id={"#{@id}-contact-name"}
          label="Receiving contact (optional)"
          maxlength="100"
        />
        <.td_input
          field={@form[@fields.contact_phone]}
          id={"#{@id}-contact-phone"}
          label="Contact phone (optional)"
          type="tel"
        />
      </div>
    </div>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :name, :string, required: true
  attr :fields, :map, default: @to_fields

  def address_hidden(assigns) do
    ~H"""
    <input
      :for={field <- Map.values(@fields)}
      type="hidden"
      name={"#{@name}[#{field}]"}
      value={@form[field].value}
    />
    """
  end
end
