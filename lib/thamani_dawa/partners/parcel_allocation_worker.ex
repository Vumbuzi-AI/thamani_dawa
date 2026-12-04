defmodule ThamaniDawa.Partners.ParcelAllocationWorker do
  use Oban.Worker,
    queue: :partner_allocation,
    max_attempts: 20,
    unique: [period: :infinity, keys: [:job_id]]

  import Ecto.Query

  alias ThamaniDawa.{Distributor, Organizations, Repo}
  alias ThamaniDawa.Distributor.{Shipment, Shipper}
  alias ThamaniDawa.GS1.{MemberApi, Sscc}
  alias ThamaniDawa.Partners.{Job, ParcelAllocation}

  @retry_seconds 60
  @claim_seconds 120

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"job_id" => id}}) do
    job = Repo.get!(Job, id)
    domain = Repo.get_by!(Shipment, partner_shipment_id: job.shipment_id)
    opts = [api_token: Organizations.gs1_api_key(domain.organization_id), retry: false]

    job.shipment_id
    |> ParcelAllocation.for_shipment()
    |> Enum.reduce_while(:ok, fn parcel, :ok ->
      case allocate(parcel.id, domain, opts) do
        :ok -> {:cont, :ok}
        {:snooze, seconds} -> {:halt, {:snooze, seconds}}
      end
    end)
    |> finish(job)
  end

  defp allocate(id, domain, opts) do
    case Repo.transact(fn -> claim(id) end) do
      {:ok, {:work, parcel}} ->
        shipper = Shipper |> Repo.get!(parcel.shipper_id) |> Repo.preload(:items)
        parcel |> request(domain, shipper, opts) |> persist(parcel, shipper)

      {:ok, :done} ->
        :ok

      {:ok, {:wait, seconds}} ->
        {:snooze, seconds}
    end
  end

  defp claim(id) do
    parcel = lock!(id)

    case parcel.state do
      "queued" ->
        case parcel.requested_sscc do
          nil -> {:ok, {:work, update!(parcel, state: "issuing")}}
          _sscc -> {:ok, {:work, parcel}}
        end

      "issuing" ->
        elapsed = DateTime.diff(DateTime.utc_now(), parcel.updated_at)

        if elapsed < @claim_seconds do
          {:ok, {:wait, @claim_seconds - elapsed}}
        else
          update!(parcel, state: "needs_review", reason: "unknown_issue_outcome")
          {:ok, :done}
        end

      _terminal ->
        {:ok, :done}
    end
  end

  defp request(%{requested_sscc: nil}, domain, shipper, opts) do
    result =
      domain
      |> Distributor.partner_sscc_request(shipper)
      |> MemberApi.create_sscc(Keyword.put(opts, :partner_allocation, true))

    if match?({:ok, _sscc}, result) do
      Organizations.invalidate_serialisation_balance(domain.organization_id)
    end

    result
  end

  defp request(%{requested_sscc: sscc}, _domain, shipper, opts) do
    case Distributor.lookup_shipper_by_sscc(sscc, opts) do
      {:ok, %{items: items}} ->
        if contents(items) == contents(shipper.items),
          do: {:ok, sscc},
          else: {:reject, "contents_mismatch"}

      {:error, :not_found} ->
        {:reject, "sscc_not_found"}

      {:error, :unavailable} ->
        {:retry, @retry_seconds}
    end
  end

  defp contents(items) do
    items
    |> Enum.map(fn item ->
      gtin =
        case ThamaniDawa.Gtin.normalize(item.gtin) do
          {:ok, value} -> value
          {:error, _reason} -> item.gtin
        end

      {gtin, item.serial}
    end)
    |> Enum.sort()
  end

  defp persist({:ok, sscc}, parcel, shipper) do
    if Sscc.valid?(sscc) do
      {:ok, :ok} = Repo.transact(fn -> confirm(parcel.id, shipper, sscc) end)
      :ok
    else
      mark(parcel, "needs_review", "invalid_upstream_sscc")
    end
  end

  defp persist({:error, {:throttled, seconds}}, parcel, _shipper) do
    mark(parcel, "queued", "upstream_throttled")
    {:snooze, seconds}
  end

  defp persist({:retry, seconds}, _parcel, _shipper), do: {:snooze, seconds}
  defp persist({:reject, reason}, parcel, _shipper), do: mark(parcel, "rejected", reason)

  defp persist({:error, reason}, parcel, _shipper)
       when reason in [:unconfigured, :unauthorized, :forbidden],
       do: mark(parcel, "rejected", "upstream_unavailable")

  defp persist({:error, {:rejected, _status}}, parcel, _shipper),
    do: mark(parcel, "rejected", "upstream_rejected")

  defp persist({:error, _reason}, parcel, _shipper) do
    # The generic create endpoint exposes neither a request-reference lookup nor
    # a known SSCC after a lost response. Reissuing could mint a second label.
    mark(parcel, "needs_review", "unknown_issue_outcome")
  end

  defp confirm(id, shipper, sscc) do
    parcel = lock!(id)

    if parcel.state in ["queued", "issuing", "needs_review"] do
      attrs =
        Map.merge(Distributor.shipper_contents(shipper), %{
          sscc: sscc,
          sscc_assigned_at: DateTime.utc_now(:second)
        })

      case shipper
           |> Ecto.Changeset.change(attrs)
           |> Ecto.Changeset.unique_constraint(:sscc)
           |> Repo.update(mode: :savepoint) do
        {:ok, _shipper} ->
          update!(parcel, state: "confirmed", sscc: sscc, reason: nil)

        {:error, _changeset} ->
          update!(parcel, state: "needs_review", reason: "sscc_already_linked")
      end
    end

    {:ok, :ok}
  end

  defp mark(parcel, state, reason) do
    {:ok, :ok} =
      Repo.transact(fn ->
        locked = lock!(parcel.id)

        if locked.state in ["queued", "issuing"],
          do: update!(locked, state: state, reason: reason)

        {:ok, :ok}
      end)

    :ok
  end

  defp lock!(id),
    do: Repo.one!(from p in ParcelAllocation, where: p.id == ^id, lock: "FOR UPDATE")

  defp finish(result, job) do
    {:ok, :ok} =
      Repo.transact(fn ->
        shipment = ThamaniDawa.Partners.Shipment.lock!(job.shipment_id)
        parcels = ParcelAllocation.for_shipment(shipment.id)
        states = Enum.map(parcels, & &1.state)

        state =
          cond do
            Enum.any?(states, &(&1 in ["queued", "issuing"])) -> "queued"
            "needs_review" in states -> "needs_review"
            "rejected" in states -> "rejected"
            true -> "confirmed"
          end

        update!(shipment, allocation_state: state)

        update!(job,
          state: state,
          result: %{"parcels" => Enum.map(parcels, &ParcelAllocation.public/1)}
        )

        {:ok, :ok}
      end)

    result
  end

  defp update!(record, attrs), do: record |> Ecto.Changeset.change(attrs) |> Repo.update!()
end
