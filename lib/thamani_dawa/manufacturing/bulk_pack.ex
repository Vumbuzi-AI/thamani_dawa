defmodule ThamaniDawa.Manufacturing.BulkPack do
  @moduledoc """
  "Pack in groups of N" for an aggregation-later batch: packs every unpacked
  serial, in serial order, into shippers of N serials, with the balance in
  the last one. Each shipper is a separate GS1 `create_shipper_sscc` call,
  made by `BulkPackWorker` one group per job, so a 20,000-serial batch keeps
  going after the page is closed and a failure costs one group, not the run.

  Serials held by an open scan or mobile shipper are left alone. While a run
  is going, other shipper creation on the batch is refused
  (`:bulk_pack_running`), so two GS1 requests never race for the same serials.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.BulkPackRun
  alias ThamaniDawa.Manufacturing.BulkPackWorker
  alias ThamaniDawa.Manufacturing.Mobile
  alias ThamaniDawa.Repo

  # GS1 or the network being briefly down; the worker retries these.
  @transient [:unavailable, :sscc_unavailable, :serial_claimed]

  @doc """
  Starts packing `batch` in groups of `group_size`. `attrs` are the shipper
  parties, as for `Manufacturing.pack_serials_into_shipper/6`; `opts[:site_gln]`
  is the EPCIS business location.
  """
  def start(%Scope{} = scope, %Batch{} = batch, group_size, attrs, opts \\ []) do
    organization_id = scope.organization_id

    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper),
         :ok <- validate_group_size(group_size),
         :ok <- ensure_open(batch),
         total when total > 0 <- packable_count(organization_id, batch) do
      %BulkPackRun{
        organization_id: organization_id,
        manufacturer_batch_id: batch.id,
        requested_by_id: scope.user && scope.user.id,
        group_size: group_size,
        total_serials: total,
        shipper_attrs: attrs,
        site_gln: Keyword.get(opts, :site_gln) || Map.get(attrs, "from_gln")
      }
      |> insert_and_enqueue()
    else
      0 -> {:error, :nothing_to_pack}
      {:error, _reason} = error -> error
    end
  end

  defp insert_and_enqueue(%BulkPackRun{} = run) do
    changeset =
      run
      |> Ecto.Changeset.change()
      |> Ecto.Changeset.unique_constraint(:manufacturer_batch_id,
        name: :manufacturer_bulk_pack_runs_one_running_per_batch
      )

    Repo.transaction(fn ->
      case Repo.insert(changeset) do
        {:ok, run} ->
          {:ok, _job} = enqueue(run.id)
          run

        {:error, _changeset} ->
          Repo.rollback(:bulk_pack_running)
      end
    end)
  end

  @doc "Stops a running run after the group in flight. Shippers already made stay."
  def cancel(%Scope{} = scope, run_id) do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      {count, _} =
        from(r in BulkPackRun,
          where:
            r.id == ^run_id and r.organization_id == ^scope.organization_id and
              r.status == "running"
        )
        |> Repo.update_all(set: [status: "cancelled", finished_at: now(), updated_at: now()])

      if count == 1, do: :ok, else: {:error, :not_found}
    end
  end

  @doc "The batch's most recent run, or nil."
  def latest_run(organization_id, batch_id) do
    Repo.one(
      from r in BulkPackRun,
        where: r.organization_id == ^organization_id and r.manufacturer_batch_id == ^batch_id,
        order_by: [desc: r.id],
        limit: 1
    )
  end

  def running?(organization_id, batch_id) do
    Repo.exists?(
      from r in BulkPackRun,
        where:
          r.organization_id == ^organization_id and r.manufacturer_batch_id == ^batch_id and
            r.status == "running"
    )
  end

  @doc """
  Packs the run's next group. Returns `:continue` when a shipper was made and
  more may follow, `:done` when the run is over (finished, cancelled or failed
  for good), or `{:retry, reason}` when GS1 was unavailable.
  """
  def pack_next_group(run_id) do
    case Repo.get(BulkPackRun, run_id) do
      %BulkPackRun{status: "running"} = run -> pack_group(run)
      _other -> :done
    end
  end

  @doc "Ends a run that could not finish, keeping the reason to show on the batch."
  def fail(run_id, reason) do
    from(r in BulkPackRun, where: r.id == ^run_id and r.status == "running")
    |> Repo.update_all(
      set: [
        status: "failed",
        last_error: error_message(reason),
        finished_at: now(),
        updated_at: now()
      ]
    )

    :done
  end

  defp pack_group(run) do
    batch = Repo.get!(Batch, run.manufacturer_batch_id)
    product = Manufacturing.get_product!(run.organization_id, batch.manufacturer_product_id)
    claimed = Mobile.claimed_serials(run.organization_id, product.gtin, batch.batch_no)

    case Manufacturing.next_unpacked_serials(
           run.organization_id,
           batch.id,
           run.group_size,
           claimed
         ) do
      [] ->
        finish(run)

      serials ->
        run.organization_id
        |> Manufacturing.pack_serials_into_shipper(
          product,
          batch,
          serials,
          run.shipper_attrs,
          site_gln: run.site_gln,
          bulk_pack_run_id: run.id
        )
        |> handle_pack_result(run, length(serials))
    end
  end

  defp handle_pack_result({:ok, _shipper}, run, packed) do
    from(r in BulkPackRun, where: r.id == ^run.id)
    |> Repo.update_all(
      inc: [shippers_created: 1, serials_packed: packed],
      set: [last_error: nil, updated_at: now()]
    )

    :continue
  end

  defp handle_pack_result({:error, reason}, run, _packed) when reason in @transient do
    from(r in BulkPackRun, where: r.id == ^run.id)
    |> Repo.update_all(set: [last_error: error_message(reason), updated_at: now()])

    {:retry, reason}
  end

  defp handle_pack_result({:error, reason}, run, _packed), do: fail(run.id, reason)

  defp finish(run) do
    from(r in BulkPackRun, where: r.id == ^run.id and r.status == "running")
    |> Repo.update_all(
      set: [status: "completed", last_error: nil, finished_at: now(), updated_at: now()]
    )

    :done
  end

  @doc false
  def enqueue(run_id), do: %{"run_id" => run_id} |> BulkPackWorker.new() |> Oban.insert()

  defp packable_count(organization_id, batch) do
    product = Manufacturing.get_product!(organization_id, batch.manufacturer_product_id)
    claimed = Mobile.claimed_serials(organization_id, product.gtin, batch.batch_no)
    Manufacturing.count_unpacked_serials(organization_id, batch.id, claimed)
  end

  defp validate_group_size(size) when is_integer(size) and size > 0, do: :ok
  defp validate_group_size(_size), do: {:error, :invalid_group_size}

  defp ensure_open(%Batch{manufacturing_completed_at: nil}), do: :ok
  defp ensure_open(_batch), do: {:error, :batch_completed}

  @doc "Plain-language reason a group could not be packed."
  def error_message(:batch_completed), do: "The batch was completed."

  def error_message(reason) when reason in [:unavailable, :sscc_unavailable],
    do: "GS1 couldn't create a shipper label. Thamani Dawa is retrying."

  def error_message(:serial_claimed),
    do: "Some serials were scanned into another shipper. Thamani Dawa is retrying."

  def error_message(:serial_not_available),
    do: "Some serials were marked damaged or unused while packing."

  def error_message({:invalid, message}) when is_binary(message), do: message

  def error_message(:unauthorized),
    do: "GS1 rejected your API key. Check it in organization settings."

  def error_message(:forbidden), do: "GS1 refused the request for this account."

  def error_message(:unconfigured),
    do: "GS1 isn't set up for your organization. Add your GS1 key in organization settings."

  def error_message(:gave_up),
    do: "GS1 stayed unavailable after several tries."

  def error_message(_reason), do: "A shipper could not be created."

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
