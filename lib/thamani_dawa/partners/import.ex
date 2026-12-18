defmodule ThamaniDawa.Partners.Import do
  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.Partners

  alias ThamaniDawa.Partners.{
    DistributorFulfilment,
    EventTime,
    Idempotency,
    ImportWorker,
    Integration,
    Job,
    ManifestCSV,
    Order
  }

  alias ThamaniDawa.Repo

  @max_entries 2_000
  @grants ~w(imports:write orders:write shipments:write)

  schema "partner_import_results" do
    belongs_to :job, Job, type: :binary_id
    field :ordinal, :integer
    field :entry, :map
    field :state, :string
    field :data, :map
    timestamps(type: :utc_datetime)
  end

  def create(integration, key, params) do
    with :ok <- authorize(integration),
         {:ok, mode} <- mode(params),
         {:ok, gln} <- required(params, "ship_from_gln"),
         {:ok, site} <- Partners.fetch_site(integration, gln),
         {:ok, entries} <- entries(params) do
      Idempotency.execute(integration, site, "import.create", key, params, fn ->
        {:ok, job} = persist(integration, site, mode, entries)
        {:ok, 202, %{"data" => Job.public(job)}, Job.location(job)}
      end)
    end
  end

  def preview(integration, site, entries) do
    with :ok <- authorize(integration) do
      {:ok, Enum.map(entries, &preview_entry(integration, site, &1))}
    end
  end

  def preview_entry(integration, site, entry) do
    case validate_entry(integration, site, entry) do
      {:ok, _validated} -> result_data(entry, "ready", nil)
      {:error, reason} -> result_data(entry, "held", reason)
    end
  end

  def validate_entry(integration, site, entry) do
    with :ok <- entry_errors(entry),
         order_params = with_ship_from(entry["order"], site),
         {:ok, order} <- Order.validate(order_params),
         true <- order.ship_from_gln == site.gln || {:error, :not_found},
         {:ok, dispatch} <- dispatch_request(integration, entry["dispatch"]),
         :ok <- check_shipment(integration, site, entry, order) do
      {:ok, %{order: order_params, shipment: entry["shipment"], dispatch: dispatch}}
    end
  end

  defp with_ship_from(%{} = order, site), do: Map.put_new(order, "ship_from_gln", site.gln)
  defp with_ship_from(order, _site), do: order

  def results(job_id, after_id \\ 0, limit \\ @max_entries) do
    Repo.all(
      from r in __MODULE__,
        where: r.job_id == ^job_id and r.ordinal > ^after_id,
        order_by: r.ordinal,
        limit: ^limit
    )
  end

  def result_data(entry, state, reason, extra \\ %{}) do
    %{
      "row" => entry["row"],
      "external_order_id" => field(entry["order"], "external_order_id"),
      "external_shipment_id" => field(entry["shipment"], "external_shipment_id"),
      "state" => state,
      "error" => error_data(reason)
    }
    |> Map.merge(extra)
  end

  def browser_integration(organization_id, site_id) do
    Repo.one(
      from i in Integration,
        where: i.organization_id == ^organization_id and i.role == :distributor and i.active,
        where: i.namespace == "browser-import" and ^site_id in i.site_ids
    )
  end

  def entries(%{"csv" => csv} = params) when is_binary(csv) and map_size(params) == 3 do
    with {:ok, entries} <- ManifestCSV.decode(csv), do: bound_entries(entries)
  end

  def entries(%{"entries" => entries} = params) when is_list(entries) and map_size(params) == 3 do
    with {:ok, entries} <- bound_entries(entries) do
      {:ok,
       entries
       |> Enum.with_index(1)
       |> Enum.map(fn {entry, ordinal} ->
         if is_map(entry) and Map.keys(entry) -- ~w(order shipment dispatch) == [] do
           Map.put(entry, "row", ordinal)
         else
           %{
             "row" => ordinal,
             "errors" => [
               %{
                 "row" => ordinal,
                 "message" => "Provide an order and optional shipment and dispatch."
               }
             ]
           }
         end
       end)}
    end
  end

  def entries(_params), do: invalid("entries", "Provide CSV or bulk JSON entries.")

  defp authorize(%{active: true, role: :distributor, grants: grants}) do
    if Enum.all?(@grants, &(&1 in grants)), do: :ok, else: {:error, :forbidden}
  end

  defp authorize(_integration), do: {:error, :forbidden}

  defp required(params, field) do
    case params[field] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> invalid(field, "Required.")
    end
  end

  defp mode(%{"mode" => mode}) when mode in ["validate", "submit"], do: {:ok, mode}
  defp mode(_params), do: invalid("mode", "Use validate or submit.")

  defp bound_entries([]), do: invalid("entries", "Provide at least one entry.")
  defp bound_entries(entries) when length(entries) > @max_entries, do: {:error, :too_large}
  defp bound_entries(entries), do: {:ok, entries}

  defp entry_errors(%{"errors" => [_ | _] = errors}), do: {:error, {:rows, errors}}
  defp entry_errors(_entry), do: :ok

  defp dispatch_request(_integration, nil), do: {:ok, nil}

  defp dispatch_request(integration, %{"event_time" => raw} = params)
       when map_size(params) == 1 and is_binary(raw) do
    with true <- "shipments:dispatch" in integration.grants || {:error, :forbidden},
         {:ok, time, _offset} <- DateTime.from_iso8601(raw),
         :ok <- EventTime.check(time, nil, "dispatch.event_time") do
      {:ok, params}
    else
      {:error, :forbidden} = error -> error
      {:error, {:validation, _field, _message}} = error -> error
      _ -> invalid("dispatch.event_time", "Use an event time with an offset.")
    end
  end

  defp dispatch_request(_integration, _params),
    do: invalid("dispatch", "Provide an explicit event_time.")

  defp check_shipment(_integration, _site, entry, _order)
       when not is_map_key(entry, "shipment") and not is_map_key(entry, "dispatch"),
       do: :ok

  defp check_shipment(integration, site, entry, order) do
    with {:ok, reference, parcels} <- DistributorFulfilment.validate(entry["shipment"]),
         :ok <- check_quantities(order, parcels) do
      DistributorFulfilment.preview(integration, site, reference, parcels)
    end
  end

  defp check_quantities(order, parcels) do
    planned = Map.new(order.lines, &{&1["gtin"], &1["quantity"]})
    actual = parcels |> Enum.flat_map(& &1["items"]) |> Enum.frequencies_by(& &1["gtin"])

    if Enum.all?(actual, fn {gtin, quantity} -> quantity <= Map.get(planned, gtin, 0) end),
      do: :ok,
      else: invalid("parcels", "Shipment contents exceed the order's GTIN quantities.")
  end

  defp persist(integration, site, mode, entries) do
    job =
      Repo.insert!(%Job{
        integration_id: integration.id,
        site_id: site.id,
        kind: "import_" <> mode,
        state: "queued"
      })

    now = DateTime.utc_now(:second)

    entries
    |> Enum.with_index(1)
    |> Enum.map(fn {entry, ordinal} ->
      %{
        job_id: job.id,
        ordinal: ordinal,
        entry: entry,
        state: "queued",
        inserted_at: now,
        updated_at: now
      }
    end)
    |> Enum.chunk_every(200)
    |> Enum.each(&Repo.insert_all(__MODULE__, &1))

    %{job_id: job.id} |> ImportWorker.new() |> Oban.insert!()
    {:ok, job}
  end

  defp field(map, key) when is_map(map), do: Map.get(map, key)
  defp field(_value, _key), do: nil

  defp error_data(nil), do: nil
  defp error_data({:rows, rows}), do: %{"rows" => rows}
  defp error_data({:validation, field, message}), do: %{"fields" => %{field => message}}
  defp error_data({:invalid, _reasons}), do: %{"code" => "stock_conflict"}
  defp error_data(reason) when is_atom(reason), do: %{"code" => Atom.to_string(reason)}
  defp error_data(_reason), do: %{"code" => "conflict"}

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
