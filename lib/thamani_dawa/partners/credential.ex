defmodule ThamaniDawa.Partners.Credential do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}

  # `:live` keys act for real. `:test` keys read real data, but every write is
  # validated and then rolled back, with GS1 simulated: nothing is stored,
  # sent to GS1 or billed. See ThamaniDawaWeb.Partner.V1.Mode.
  @modes [:live, :test]

  schema "partner_credentials" do
    belongs_to :integration, ThamaniDawa.Partners.Integration, type: :binary_id
    field :secret_hash, :binary, redact: true
    field :mode, Ecto.Enum, values: @modes, default: :live
    field :last_used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def modes, do: @modes

  @doc "The token prefix for a mode. Legacy `tdp_` keys are live."
  def prefix(:live), do: "td_live_"
  def prefix(:test), do: "td_test_"
end
