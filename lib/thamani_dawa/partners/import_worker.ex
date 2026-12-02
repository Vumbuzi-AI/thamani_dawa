defmodule ThamaniDawa.Partners.ImportWorker do
  use Oban.Worker,
    queue: :partner_intake,
    max_attempts: 20,
    unique: [period: :infinity, keys: [:job_id]]

  import Ecto.Query

  alias ThamaniDawa.Partners

  alias ThamaniDawa.Partners.{
    DistributorFulfilment,
    Import,
    Integration,
    Job,
    Order,
    ParcelAllocation,
    Shipment
  }

  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @terminal ~w(held ready complete)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"job_id" => id}}) do
    job = Repo.get!(Job, id)
    integration = Repo.get!(Integration, job.integration_id)
    site = Repo.get!(Site, job.site_id)

    if integration.active and integration.role == :distributor and
         match?({:ok, _}, Partners.fetch_site(integration, site.gln)) do
      process_rows(job, integration, site)
    else
      update!(job, state: "rejected")
      :ok
    end
  end

  defp process_rows(job, integration, site) do
    rows =
      Repo.all(
        from r in Import,
          where: r.job_id == ^job.id and r.state not in ^@terminal,
          order_by: [
            asc: fragment("CASE WHEN ? = 'queued' THEN 0 ELSE 1 END", r.state),
            asc: r.ordinal
          ],
          limit: 50
      )

    case Enum.reduce_while(rows, :ok, fn row, :ok ->
           case process_row(row, job, integration, site) do
             {:snooze, _seconds} = delay -> {:halt, delay}
             :ok -> {:cont, :ok}
           end
         end) do
      :ok -> finish(job)
      delay -> delay
    end
  end

  defp process_row(row, %{kind: "import_validate"}, integration, site) do
    data = Import.preview_entry(integration, site, row.entry)
    update!(row, state: data["state"], data: data)
    :ok
  end

  defp process_row(%{state: "allocating"} = row, _job, integration, _site) do
    shipment = Repo.get!(Shipment, row.data["shipment_id"])
    parcels = ParcelAllocation.for_shipment(shipment.id)
    public_parcels = %{"parcels" => Enum.map(parcels, &ParcelAllocation.public/1)}

    case shipment.allocation_state do
      "queued" ->
        :ok

      "confirmed" ->
        case maybe_dispatch(row, integration, shipment, parcels) do
          :ok -> save(row, "complete", nil, public_parcels)
          {:error, reason} -> retry_or_hold(row, reason, public_parcels)
        end

      state ->
        save(row, "held", {:allocation, state}, public_parcels)
    end
  end

  defp process_row(row, _job, integration, site) do
    with {:ok, attrs} <- Import.validate_entry(integration, site, row.entry),
         {:ok, {_status, %{"data" => %{"id" => order_id}}, _location}} <-
           Order.create(integration, key("order", attrs.order), attrs.order),
         {:ok, data} <- maybe_create_shipment(integration, order_id, attrs.shipment) do
      case data do
        nil -> save(row, "complete", nil, %{"order_id" => order_id})
        data -> save(row, "allocating", nil, Map.put(data, "order_id", order_id))
      end
    else
      {:error, reason} -> retry_or_hold(row, reason, %{})
    end
  end

  defp maybe_create_shipment(_integration, _order_id, nil), do: {:ok, nil}

  defp maybe_create_shipment(integration, order_id, params) do
    case DistributorFulfilment.create(
           integration,
           key("shipment", {order_id, params}),
           order_id,
           params
         ) do
      {:ok, {202, %{"data" => data}, _location}} ->
        {:ok, %{"shipment_id" => data["id"], "allocation_job_id" => data["job_id"]}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp maybe_dispatch(
         %{entry: %{"dispatch" => %{"event_time" => time}}},
         integration,
         shipment,
         parcels
       ) do
    params = %{"event_time" => time, "ssccs" => Enum.map(parcels, & &1.sscc)}

    if "shipments:dispatch" in integration.grants do
      case DistributorFulfilment.dispatch(
             integration,
             key("dispatch", {shipment.id, params}),
             shipment.id,
             params
           ) do
        {:ok, {200, _body, nil}} -> :ok
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :forbidden}
    end
  end

  defp maybe_dispatch(_row, _integration, _shipment, _parcels), do: :ok

  defp retry_or_hold(_row, {:rate_limited, delay}, _extra), do: {:snooze, delay}
  defp retry_or_hold(row, reason, extra), do: save(row, "held", reason, extra)

  defp save(row, state, reason, extra) do
    data = Import.result_data(row.entry, state, reason, Map.merge(row.data || %{}, extra))
    data = Map.put(data, "state", state)
    data = Map.put(data, "error", Import.result_data(row.entry, state, reason)["error"])
    update!(row, state: state, data: data)
    :ok
  end

  defp finish(job) do
    states =
      Repo.all(from r in Import, where: r.job_id == ^job.id, distinct: true, select: r.state)

    cond do
      "queued" in states ->
        {:snooze, 1}

      "allocating" in states ->
        {:snooze, 5}

      true ->
        state = if "held" in states, do: "complete_with_errors", else: "complete"
        update!(job, state: state)
        :ok
    end
  end

  defp key(kind, payload) do
    digest = :crypto.hash(:sha256, :erlang.term_to_binary(payload, [:deterministic]))
    "bulk-" <> kind <> "-" <> Base.url_encode64(digest, padding: false)
  end

  defp update!(record, params), do: record |> Ecto.Changeset.change(params) |> Repo.update!()
end
