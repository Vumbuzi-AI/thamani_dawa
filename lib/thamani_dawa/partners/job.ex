defmodule ThamaniDawa.Partners.Job do
  use Ecto.Schema

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Integration, Shipment}
  alias ThamaniDawa.Repo

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "partner_jobs" do
    belongs_to :integration, Integration, type: :binary_id
    belongs_to :site, ThamaniDawa.Sites.Site
    belongs_to :shipment, Shipment, type: :binary_id
    field :kind, :string
    field :state, :string
    field :result, :map
    field :external_reference, :string
    field :input, :map
    field :notified_state, :string
    belongs_to :generation_operation, ThamaniDawa.Manufacturing.GenerationOperation
    belongs_to :aggregation_session, ThamaniDawa.Manufacturing.AggregationSession
    timestamps(type: :utc_datetime)
  end

  def fetch(integration, raw_id) do
    with {:ok, id} <- Ecto.UUID.cast(raw_id),
         %__MODULE__{} = job <- Repo.get(Partners.scope(__MODULE__, integration), id) do
      {:ok, job}
    else
      _ -> {:error, :not_found}
    end
  end

  def location(job), do: "/partner/v1/jobs/" <> job.id

  def public(job) do
    %{
      "id" => job.id,
      "kind" => job.kind,
      "state" => job.state,
      "shipment_id" => job.shipment_id
    }
    |> Map.merge(ThamaniDawa.Partners.stamps(job))
  end
end
