defmodule ThamaniDawa.Organizations.ContractManufacturer do
  use Ecto.Schema
  import Ecto.Changeset

  schema "contract_manufacturers" do
    field :name, :string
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
    |> cast(attrs, [:name, :gcp])
    |> update_change(:name, &String.trim/1)
    |> update_change(:gcp, &String.trim/1)
    |> validate_required([:name, :gcp])
    |> validate_length(:name, max: 200)
    |> validate_format(:gcp, ~r/\A[0-9]{4,12}\z/, message: "must be 4 to 12 digits")
    |> unique_constraint(:gcp,
      name: :contract_manufacturers_organization_id_gcp_index,
      message: "is already a contract manufacturer"
    )
  end

  @doc "Validates the prefix before the company name is retrieved from GS1."
  def registration_changeset(manufacturer, attrs) do
    manufacturer
    |> cast(attrs, [:gcp])
    |> update_change(:gcp, &String.trim/1)
    |> validate_required([:gcp])
    |> validate_format(:gcp, ~r/\A[0-9]{4,12}\z/, message: "must be 4 to 12 digits")
  end

  @doc "Renames a partner. The GCP is fixed once sites may hang off it."
  def rename_changeset(manufacturer, attrs) do
    manufacturer
    |> cast(attrs, [:name])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 200)
  end
end
