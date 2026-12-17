defmodule ThamaniDawa.Organizations.ContractManufacturer do
  use Ecto.Schema
  import Ecto.Changeset

  schema "contract_manufacturers" do
    field :name, :string
    field :gln, :string
    # Legacy: partners added before GLN registration were keyed by GCP.
    field :gcp, :string
    field :verified_at, :utc_datetime

    field :verification_status, Ecto.Enum,
      values: [:verified, :inactive, :not_found],
      default: :verified

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    has_many :sites, ThamaniDawa.Sites.Site
    timestamps(type: :utc_datetime)
  end

  def changeset(manufacturer, attrs) do
    manufacturer
    |> cast(attrs, [:name, :gln])
    |> update_change(:name, &String.trim/1)
    |> update_change(:gln, &String.trim/1)
    |> validate_required([:name, :gln])
    |> validate_length(:name, max: 200)
    |> validate_gln()
    |> unique_constraint(:gln,
      name: :contract_manufacturers_organization_id_gln_index,
      message: "is already a contract manufacturer"
    )
  end

  @doc "Validates the GLN before the company is looked up with GS1."
  def registration_changeset(manufacturer, attrs) do
    manufacturer
    |> cast(attrs, [:gln])
    |> update_change(:gln, &String.trim/1)
    |> validate_required([:gln])
    |> validate_gln()
  end

  @doc "Renames a partner. The GLN is fixed once sites may hang off it."
  def rename_changeset(manufacturer, attrs) do
    manufacturer
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 200)
  end

  defp validate_gln(changeset) do
    changeset
    |> validate_format(:gln, ~r/\A[0-9]{13}\z/, message: "must be 13 digits")
    |> validate_change(:gln, fn :gln, gln ->
      if String.match?(gln, ~r/\A[0-9]{13}\z/) and not check_digit_valid?(gln),
        do: [gln: "has an invalid check digit"],
        else: []
    end)
  end

  defp check_digit_valid?(gln) do
    digits = gln |> String.graphemes() |> Enum.map(&String.to_integer/1)
    {body, [check]} = Enum.split(digits, 12)

    sum =
      body
      |> Enum.reverse()
      |> Enum.with_index()
      |> Enum.reduce(0, fn {d, i}, acc -> acc + if(rem(i, 2) == 0, do: d * 3, else: d) end)

    rem(10 - rem(sum, 10), 10) == check
  end
end
