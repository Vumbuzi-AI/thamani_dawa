defmodule ThamaniDawaWeb.GlassOrb do
  @moduledoc """
  The seeded radial gradient orb (GlassOrb) that stands in for letter avatars.
  Same seed, same picture: a 31x rolling hash picks one of 6 five-stop palettes
  and the gradient centre (cx 30 + hash % 9, cy 24 + (hash >>> 8) % 9, r 82 on a
  100 viewBox). It matches the GlassOrb component used elsewhere, so a seed gives
  the same orb in both.
  """
  use Phoenix.Component

  @palettes [
    ~w(#E5F3FF #AED7FC #589DE8 #3266BA #243B75),
    ~w(#F2E9FF #D4B8F3 #A079D5 #7050A6 #403266),
    ~w(#E1FAF2 #A0DFD0 #53B8A3 #2A817C #22505A),
    ~w(#FFF2DF #F2D29B #D5A45D #A7753B #654A32),
    ~w(#FFEAF0 #F2B7CB #D978A1 #A44E7C #633855),
    ~w(#E8EDFF #B7C6F7 #7D95E2 #5269B4 #323E73)
  ]
  @stops ~w(0 0.25 0.55 0.82 1)
  @mask 0xFFFFFFFF

  attr :seed, :string, required: true
  attr :id, :string, default: nil, doc: "unique per orb on a page; defaults to a hash of the seed"
  attr :class, :string, default: "orb"
  attr :style, :string, default: nil

  def glass_orb(assigns) do
    hash = hash(assigns.seed)
    colors = Enum.at(@palettes, rem(hash, length(@palettes)))

    assigns =
      assign(assigns,
        gid: "orbGradient" <> (assigns.id || Integer.to_string(hash)),
        cx: 30 + rem(hash, 9),
        cy: 24 + rem(Bitwise.bsr(hash, 8), 9),
        stops: Enum.zip(@stops, colors)
      )

    ~H"""
    <svg
      class={@class}
      viewBox="0 0 100 100"
      aria-hidden="true"
      style={"display:block;flex:none" <> if(@style, do: ";" <> @style, else: "")}
    >
      <defs>
        <radialGradient id={@gid} gradientUnits="userSpaceOnUse" cx={@cx} cy={@cy} r="82">
          <stop :for={{offset, color} <- @stops} offset={offset} stop-color={color} />
        </radialGradient>
      </defs>
      <circle cx="50" cy="50" r="50" fill={"url(##{@gid})"} />
    </svg>
    """
  end

  @doc "The 32-bit hash of a seed, as JavaScript's `Math.imul(hash, 31)` loop computes it."
  def hash(seed) do
    key =
      case seed
           |> to_string()
           |> String.trim()
           |> String.downcase()
           |> String.replace(~r/[^a-z0-9]/, "") do
        "" -> "bread"
        key -> key
      end

    key
    |> String.to_charlist()
    |> Enum.reduce(0, fn c, h -> Bitwise.band(h * 31 + c, @mask) end)
  end
end
