defmodule ThamaniDawa.Partners.Idempotency do
  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.Partners.Integration
  alias ThamaniDawa.Repo

  schema "partner_idempotency_keys" do
    belongs_to :integration, Integration, type: :binary_id
    belongs_to :site, ThamaniDawa.Sites.Site
    field :operation, :string
    field :key, :string, redact: true
    field :digest, :binary
    field :status, :integer
    field :body, :map
    field :location, :string
    timestamps(type: :utc_datetime)
  end

  @doc "True when this integration already used `key` for `operation`."
  def claimed?(integration, operation, key) do
    Repo.exists?(
      from i in __MODULE__,
        where: i.integration_id == ^integration.id and i.operation == ^operation and i.key == ^key
    )
  end

  def execute(integration, site, operation, key, params, apply_change) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary({site.id, params}, [:deterministic]))

    Repo.transact(fn ->
      # The owner row exists even for a first attempt. Locking it serializes
      # claims and rate-limit updates without relying on a missing key row.
      owner = Repo.one!(from i in Integration, where: i.id == ^integration.id, lock: "FOR UPDATE")

      if owner.active and site.id in owner.site_ids do
        claim(owner, site, operation, key, digest, apply_change)
      else
        {:error, :not_found}
      end
    end)
  end

  def execute_for_integration(integration, operation, key, params, apply_change, stored \\ & &1) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary({nil, params}, [:deterministic]))

    Repo.transact(fn ->
      owner = Repo.one!(from i in Integration, where: i.id == ^integration.id, lock: "FOR UPDATE")

      if owner.active,
        do: claim(owner, nil, operation, key, digest, apply_change, stored),
        else: {:error, :not_found}
    end)
  end

  defp claim(owner, site, operation, key, digest, apply_change, stored \\ & &1) do
    case Repo.get_by(__MODULE__, integration_id: owner.id, operation: operation, key: key) do
      nil ->
        with :ok <- consume_write(owner),
             {:ok, status, body, location} <- apply_change.() do
          Repo.insert!(%__MODULE__{
            integration_id: owner.id,
            site_id: site && site.id,
            operation: operation,
            key: key,
            digest: digest,
            status: status,
            body: stored.(body),
            location: location
          })

          {:ok, {status, body, location}}
        end

      %__MODULE__{digest: ^digest, status: status, body: body, location: location} ->
        {:ok, {status, body, location}}

      %__MODULE__{} ->
        {:error, :idempotency_conflict}
    end
  end

  defp consume_write(owner) do
    now = System.system_time(:second)
    window = div(now, 60)
    count = if owner.write_window == window, do: owner.write_count, else: 0
    limit = Application.fetch_env!(:thamani_dawa, :partner_write_limit)

    if count < limit do
      owner
      |> Ecto.Changeset.change(write_window: window, write_count: count + 1)
      |> Repo.update!()

      :ok
    else
      {:error, {:rate_limited, 60 - rem(now, 60)}}
    end
  end
end
