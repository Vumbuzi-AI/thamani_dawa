defmodule ThamaniDawa.Distributor.UploadContainers do
  @moduledoc """
  Pallet and shipper SSCCs a distributor already holds, built up step by step
  and published to GS1 Data Upload, as in the GS1 member portal:

    1. add a pallet SSCC (with from/to parties) or a loose shipper SSCC;
    2. add shipper SSCCs on a pallet, which share the pallet's parties;
    3. add the GTINs and batches packed in each shipper, then their serials;
    4. upload the shipper to GS1.

  GS1 offers no way to read uploaded SSCCs back, so the records live here and
  `uploaded_at` / `uploaded_serials` track what GS1 already holds.
  """

  import Ecto.Query

  alias ThamaniDawa.Distributor.{
    DataUpload,
    UploadLine,
    UploadPallet,
    UploadParties,
    UploadShipper
  }

  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  @serial_pattern ~r/\A[A-Za-z0-9\-\/\.]{1,20}\z/

  ## Reading

  @doc "The organization's pallets (with shipper counts) and shippers not on a pallet."
  def list(organization_id) do
    pallets =
      Repo.all(
        from p in UploadPallet,
          where: p.organization_id == ^organization_id,
          order_by: [desc: p.inserted_at, desc: p.id],
          preload: [shippers: ^shipper_query()]
      )

    loose =
      Repo.all(
        from s in shipper_query(),
          where: s.organization_id == ^organization_id and is_nil(s.pallet_id)
      )

    %{pallets: pallets, loose_shippers: loose}
  end

  def get_pallet!(organization_id, id) do
    UploadPallet
    |> where(organization_id: ^organization_id)
    |> preload(shippers: ^shipper_query())
    |> Repo.get!(id)
  end

  def get_shipper!(organization_id, id) do
    UploadShipper
    |> where(organization_id: ^organization_id)
    |> preload([:pallet, lines: ^from(l in UploadLine, order_by: [asc: l.gtin, asc: l.batch])])
    |> Repo.get!(id)
  end

  defp shipper_query do
    from s in UploadShipper,
      order_by: [desc: s.inserted_at, desc: s.id],
      preload: [lines: ^from(l in UploadLine, order_by: [asc: l.gtin, asc: l.batch])]
  end

  @doc "Whether GS1 holds everything recorded in the shipper."
  def fully_uploaded?(%UploadShipper{uploaded_at: nil}), do: false

  def fully_uploaded?(%UploadShipper{lines: lines}) when is_list(lines),
    do: Enum.all?(lines, &line_uploaded?/1)

  def line_uploaded?(line), do: not is_nil(line.uploaded_at) and pending_serials(line) == []

  def pending_serials(%UploadLine{serials: serials, uploaded_serials: uploaded}),
    do: serials -- uploaded

  def serial_count(%UploadShipper{lines: lines}),
    do: lines |> Enum.map(&length(&1.serials)) |> Enum.sum()

  ## Writing

  def change_pallet(attrs \\ %{}), do: UploadPallet.changeset(%UploadPallet{}, attrs)

  def change_shipper(attrs \\ %{}, pallet? \\ false),
    do: UploadShipper.changeset(%UploadShipper{}, attrs, pallet?: pallet?)

  def change_line(attrs \\ %{}), do: UploadLine.changeset(%UploadLine{}, attrs)

  def create_pallet(organization_id, attrs) do
    %UploadPallet{organization_id: organization_id}
    |> UploadPallet.changeset(attrs)
    |> check_sscc_unused(organization_id)
    |> Repo.insert()
  end

  @doc "Adds a shipper SSCC, on `pallet` when given (using its parties) or loose."
  def create_shipper(organization_id, pallet, attrs)

  def create_shipper(organization_id, nil, attrs) do
    %UploadShipper{organization_id: organization_id}
    |> UploadShipper.changeset(attrs, pallet?: false)
    |> check_sscc_unused(organization_id)
    |> Repo.insert()
  end

  def create_shipper(
        organization_id,
        %UploadPallet{organization_id: organization_id} = pallet,
        attrs
      ) do
    %UploadShipper{organization_id: organization_id, pallet_id: pallet.id}
    |> UploadShipper.changeset(attrs, pallet?: true)
    |> check_sscc_unused(organization_id)
    |> Repo.insert()
  end

  # A pallet and a shipper can't share an SSCC.
  defp check_sscc_unused(changeset, organization_id) do
    sscc = Ecto.Changeset.get_change(changeset, :sscc)

    used? =
      is_binary(sscc) and
        (Repo.exists?(
           from p in UploadPallet,
             where: p.organization_id == ^organization_id and p.sscc == ^sscc
         ) or
           Repo.exists?(
             from s in UploadShipper,
               where: s.organization_id == ^organization_id and s.sscc == ^sscc
           ))

    if used?,
      do: Ecto.Changeset.add_error(changeset, :sscc, "has already been added"),
      else: changeset
  end

  def add_line(%UploadShipper{id: shipper_id}, attrs) do
    %UploadLine{shipper_id: shipper_id}
    |> UploadLine.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Adds the serials in `text` (separated by new lines, commas or spaces) to
  `line`. Serials already on the line are skipped.
  """
  def add_serials(%UploadLine{} = line, text) when is_binary(text) do
    serials = text |> String.split(~r/[\s,;]+/, trim: true) |> Enum.uniq()

    case Enum.reject(serials, &Regex.match?(@serial_pattern, &1)) do
      [] when serials == [] ->
        {:error, "Enter at least one serial."}

      [] ->
        line
        |> Ecto.Changeset.change(serials: line.serials ++ (serials -- line.serials))
        |> Repo.update()

      invalid ->
        {:error,
         "Serials must be 1–20 letters, numbers, dashes, slashes or dots: " <>
           Enum.join(Enum.take(invalid, 5), ", ")}
    end
  end

  @doc "Removes a line GS1 does not hold yet."
  def delete_line(%UploadShipper{} = shipper, line_id) do
    line = Enum.find(shipper.lines, &(to_string(&1.id) == to_string(line_id)))

    cond do
      is_nil(line) -> {:error, "That product line was not found."}
      line.uploaded_serials != [] -> {:error, "GS1 already holds serials for this line."}
      line.uploaded_at -> {:error, "GS1 already holds this GTIN and batch in the shipper."}
      true -> Repo.delete(line)
    end
  end

  def delete_shipper(%UploadShipper{uploaded_at: nil} = shipper), do: Repo.delete(shipper)
  def delete_shipper(_shipper), do: {:error, "GS1 already holds this shipper SSCC."}

  def delete_pallet(%UploadPallet{shippers: shippers} = pallet) do
    if Enum.any?(shippers, & &1.uploaded_at),
      do: {:error, "GS1 already holds shippers on this pallet."},
      else: Repo.delete(pallet)
  end

  ## Uploading

  @doc """
  Publishes `shipper` to GS1: the shipper SSCC with its GTINs and batches
  (and its pallet) on the first upload, batches added since on later ones,
  then every serial GS1 does not hold yet, recorded as packed in the shipper.
  """
  def upload_shipper(%UploadShipper{} = shipper) do
    opts = [
      api_token: Organizations.gs1_api_key(shipper.organization_id),
      receive_timeout: 120_000
    ]

    with {:ok, shipper} <- upload_container(shipper, opts),
         :ok <- upload_new_lines(shipper, opts),
         :ok <- upload_pending_serials(shipper, opts) do
      {:ok, get_shipper!(shipper.organization_id, shipper.id)}
    end
  end

  defp upload_container(%UploadShipper{uploaded_at: nil} = shipper, opts) do
    parties = UploadParties.payload(shipper.pallet || shipper)

    payload =
      parties
      |> Map.merge(%{"sscc" => shipper.sscc, "gtins" => gtin_payload(shipper.lines)})
      |> then(fn payload ->
        if shipper.pallet, do: Map.put(payload, "pallet_sscc", shipper.pallet.sscc), else: payload
      end)

    case accept_existing(MemberApi.upload_sscc(payload, opts)) do
      :ok ->
        now = DateTime.utc_now(:second)
        line_ids = Enum.map(shipper.lines, & &1.id)

        Repo.update_all(from(l in UploadLine, where: l.id in ^line_ids), set: [uploaded_at: now])

        shipper =
          shipper
          |> Ecto.Changeset.change(uploaded_at: now)
          |> Repo.update!()

        {:ok,
         %{
           shipper
           | lines: Enum.map(shipper.lines, &%{&1 | uploaded_at: now}),
             pallet: shipper.pallet
         }}

      error ->
        error
    end
  end

  defp upload_container(shipper, _opts), do: {:ok, shipper}

  defp upload_new_lines(shipper, opts) do
    new_lines = Enum.filter(shipper.lines, &is_nil(&1.uploaded_at))

    with :ok <- upload_gtins(new_lines, opts) do
      each_ok(new_lines, &upload_line_batch(&1, opts))
    end
  end

  defp upload_line_batch(line, opts) do
    with :ok <- accept_existing(MemberApi.upload_batches(line.gtin, [batch_payload(line)], opts)) do
      line |> Ecto.Changeset.change(uploaded_at: DateTime.utc_now(:second)) |> Repo.update!()
      :ok
    end
  end

  defp upload_gtins([], _opts), do: :ok

  defp upload_gtins(lines, opts) do
    gtins = lines |> Enum.map(& &1.gtin) |> Enum.uniq()
    accept_existing(MemberApi.upload_gtins(gtins, opts))
  end

  defp upload_pending_serials(shipper, opts) do
    each_ok(shipper.lines, fn line ->
      line
      |> pending_serials()
      |> Enum.chunk_every(10_000)
      |> each_ok(&upload_serial_chunk(shipper, line, &1, opts))
    end)
  end

  # Records each chunk as soon as GS1 accepts it, so a later failure keeps
  # the progress already made.
  defp upload_serial_chunk(shipper, line, chunk, opts) do
    with :ok <-
           accept_existing(
             MemberApi.upload_serials(line.gtin, line.batch, chunk, shipper.sscc, opts)
           ) do
      line = Repo.get!(UploadLine, line.id)

      line
      |> Ecto.Changeset.change(uploaded_serials: line.uploaded_serials ++ chunk)
      |> Repo.update!()

      :ok
    end
  end

  # Runs `fun` on each item until one returns something other than `:ok`.
  defp each_ok(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp gtin_payload(lines) do
    lines
    |> Enum.group_by(& &1.gtin)
    |> Enum.map(fn {gtin, lines} ->
      %{"gtin" => gtin, "batches" => Enum.map(lines, &batch_payload/1)}
    end)
  end

  defp batch_payload(line),
    do: %{
      "batch" => line.batch,
      "production_date" => Date.to_iso8601(line.production_date),
      "expiry_date" => Date.to_iso8601(line.expiry_date)
    }

  defp accept_existing({:ok, _body}), do: :ok

  defp accept_existing({:error, {:invalid, body}} = error),
    do: if(DataUpload.already_uploaded?(body), do: :ok, else: error)

  defp accept_existing(error), do: error
end
