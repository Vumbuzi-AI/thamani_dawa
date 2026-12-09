defmodule ThamaniDawaWeb.Gs1Hri do
  @moduledoc """
  Human-readable text for a GS1 DataMatrix: every element the code carries,
  each on its own line with its label (GTIN, MFD, EXP, BN, SN, …).

  Takes the same bracketed element string the DataMatrix is drawn from,
  e.g. `(01)06164001000020(11)260101(17)271231(10)LOT1(21)ABC123`.
  """
  use Phoenix.Component

  @labels %{
    "00" => "SSCC",
    "01" => "GTIN",
    "02" => "CONTENT",
    "10" => "BN",
    "11" => "MFD",
    "17" => "EXP",
    "21" => "SN",
    "37" => "QTY",
    "400" => "ORDER",
    "8018" => "GSRN"
  }

  # Product → dates → batch → serial, the order printed on pharma packs.
  @order ["00", "01", "02", "11", "17", "10", "21", "37", "400", "8018"]

  @date_ais ["11", "17"]

  attr :id, :string, default: nil
  attr :text, :string, required: true
  attr :class, :any, default: nil

  def gs1_hri(assigns) do
    assigns = assign(assigns, :elements, elements(assigns.text))

    ~H"""
    <dl :if={@elements != []} id={@id} class={["td-gs1-hri", @class]}>
      <div :for={{ai, label, value} <- @elements} class="td-gs1-hri-row" data-ai={ai}>
        <dt>{label}</dt>
        <dd>{value}</dd>
      </div>
    </dl>
    """
  end

  @doc "Parses a bracketed GS1 element string into `{ai, label, display_value}`."
  def elements(text) when is_binary(text) do
    ~r/\((\d{2,4})\)([^(]*)/
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [ai, value] -> {ai, String.trim(value)} end)
    |> Enum.reject(fn {_ai, value} -> value == "" end)
    |> Enum.sort_by(fn {ai, _value} -> Enum.find_index(@order, &(&1 == ai)) || 99 end)
    |> Enum.map(fn {ai, value} -> {ai, Map.get(@labels, ai, "(#{ai})"), display(ai, value)} end)
  end

  def elements(_text), do: []

  defp display(ai, <<yy::binary-size(2), mm::binary-size(2), dd::binary-size(2)>> = value)
       when ai in @date_ais do
    cond do
      not String.match?(value, ~r/^\d{6}$/) -> value
      dd == "00" -> "#{mm}.20#{yy}"
      true -> "#{dd}.#{mm}.20#{yy}"
    end
  end

  defp display(_ai, value), do: value
end
