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

  @grant_info %{
    "orders:read" => {"Orders", "Read orders", "Look up orders by id or by your ERP reference."},
    "orders:write" =>
      {"Orders", "Create orders", "Create draft orders with expected quantities."},
    "shipments:read" =>
      {"Shipments", "Read shipments",
       "Read shipments and their state, including ones prepared in the portal or mobile app."},
    "shipments:write" =>
      {"Shipments", "Prepare shipments",
       "Attach a manifest to an order and withdraw a shipment before it leaves."},
    "shipments:dispatch" =>
      {"Shipments", "Dispatch shipments",
       "Record that goods physically left. Moves stock and reports the shipping event to PPB."},
    "jobs:read" =>
      {"General", "Follow background jobs",
       "Check progress of slow work such as serial issuing or stock allocation."},
    "locations:read" =>
      {"General", "Read sites", "List the sites and GLNs this integration may act from."},
    "gs1:read" =>
      {"General", "Use GS1 lookups",
       "Verify GTINs, search GLNs and look up company prefixes through GS1 Kenya."},
    "events:read" =>
      {"General", "Read traceability events",
       "Read the EPCIS events recorded for your sites and their reporting status."},
    "webhooks:manage" =>
      {"General", "Manage webhooks",
       "Register, pause and remove webhook endpoints, send test events and redeliver failed ones."},
    "imports:write" =>
      {"Shipments", "Bulk import", "Upload many orders or shipments at once as CSV or JSON."},
    "receipts:read" =>
      {"Warehouse", "Read deliveries",
       "See incoming deliveries and the goods receipts you have booked."},
    "receipts:write" =>
      {"Warehouse", "Receive deliveries",
       "Book a delivery into stock by its SSCCs. PPB is told automatically."},
    "stock:read" => {"Warehouse", "Read stock", "Read stock on hand by product, batch and SSCC."},
    "disposals:read" =>
      {"Warehouse", "Read write-offs", "See write-off and supplier-return requests."},
    "disposals:write" =>
      {"Warehouse", "Request write-offs",
       "Request a write-off or supplier return. Your team still approves it."},
    "products:read" => {"Production", "Read products", "Read your GTIN master list."},
    "serial_batches:read" =>
      {"Production", "Read serial batches", "Read batches and the serials issued for them."},
    "serial_batches:write" =>
      {"Production", "Issue serials",
       "Ask GS1 Kenya for serials for a batch. Uses GS1 tokens with a live key."},
    "logistic_units:read" =>
      {"Production", "Read shippers and pallets",
       "Read a shipper or pallet SSCC and its contents."},
    "logistic_units:write" =>
      {"Production", "Pack shippers and pallets",
       "Pack serials into shippers, or shippers onto pallets. A new SSCC is issued."},
    "contract_manufacturers:read" =>
      {"Production", "Read contract manufacturers",
       "List your contract manufacturers and their factory sites."},
    "contract_manufacturers:write" =>
      {"Production", "Add contract manufacturers",
       "Add contract manufacturers and factory sites, as under Org settings."}
  }

  @doc "Plain-language `{group, title, description}` for a grant, for the portal."
  def grant_info(grant),
    do: Map.get(@grant_info, grant, {"General", grant, "Access granted by #{grant}."})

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
