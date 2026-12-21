defmodule ThamaniDawa.Partners.Integration do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @roles [:distributor, :manufacturer]
  @common_grants ~w(orders:read orders:write shipments:read shipments:write shipments:dispatch jobs:read
                    locations:read gs1:read events:read webhooks:manage)

  schema "partner_integrations" do
    belongs_to :organization, ThamaniDawa.Organizations.Organization
    has_many :credentials, ThamaniDawa.Partners.Credential
    field :namespace, :string
    field :role, Ecto.Enum, values: @roles
    field :site_ids, {:array, :integer}
    field :grants, {:array, :string}
    field :active, :boolean, default: true
    # Whether the API MCP offers this integration write tools. Set only through
    # Partners.set_mcp_writes/2, never from partner input.
    field :mcp_writes_enabled, :boolean, default: false
    field :write_window, :integer
    field :write_count, :integer, default: 0
    # Set by Partners.authenticate/1 from the key used on this request.
    field :credential_id, :binary_id, virtual: true
    field :mode, Ecto.Enum, values: [:live, :test], virtual: true, default: :live
    timestamps(type: :utc_datetime)
  end

  def roles, do: @roles

  def allowed_grants(:distributor),
    do:
      @common_grants ++
        ~w(imports:write receipts:read receipts:write stock:read disposals:read disposals:write)

  def allowed_grants(:manufacturer),
    do:
      @common_grants ++
        ~w(serial_batches:read serial_batches:write logistic_units:read logistic_units:write
           products:read contract_manufacturers:read contract_manufacturers:write)

  def changeset(integration, attrs) do
    integration
    |> cast(attrs, [:namespace, :role, :site_ids, :grants])
    |> validate_required([:namespace, :role, :site_ids, :grants])
    |> validate_format(:namespace, ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/)
    |> validate_length(:site_ids, min: 1)
    |> validate_length(:grants, min: 1)
    |> validate_grants()
    |> unique_constraint([:organization_id, :role, :namespace])
  end

  defp validate_grants(changeset) do
    case get_field(changeset, :role) do
      nil -> changeset
      role -> validate_subset(changeset, :grants, allowed_grants(role))
    end
  end
end
