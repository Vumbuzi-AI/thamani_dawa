defmodule ThamaniDawa.Partners.Shipment do
  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Integration, Order}
  alias ThamaniDawa.Repo

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_shipments" do
    belongs_to :order, Order, type: :binary_id
    belongs_to :integration, Integration, type: :binary_id
    belongs_to :site, ThamaniDawa.Sites.Site
    field :external_shipment_id, :string
    field :manifest, :map
    field :allocation_state, :string
    field :physical_state, :string
    field :event_time, :utc_datetime_usec
    timestamps(type: :utc_datetime)
  end

  def fetch(integration, raw_id) do
    with {:ok, id} <- Ecto.UUID.cast(raw_id),
         %__MODULE__{} = shipment <- Repo.get(Partners.scope(__MODULE__, integration), id) do
      {:ok, shipment}
    else
      _ -> {:error, :not_found}
    end
  end

  def fetch_external(integration, reference, gln) do
    with {:ok, site} <- Partners.fetch_site(integration, gln),
         true <-
           is_binary(reference) and byte_size(reference) in 1..128 and
             not String.contains?(reference, <<0>>),
         %__MODULE__{} = shipment <-
           Repo.get_by(__MODULE__,
             integration_id: integration.id,
             site_id: site.id,
             external_shipment_id: reference
           ) do
      {:ok, shipment}
    else
      _ -> {:error, :not_found}
    end
  end

  def lock!(id) do
    Repo.one!(from s in __MODULE__, where: s.id == ^id, lock: "FOR UPDATE")
  end
end
