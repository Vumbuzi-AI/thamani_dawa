defmodule ThamaniDawa.Epcis.TokenChargeWorker do
  @moduledoc """
  Charges Track & Trace to the organization's GS1 tokens once PPB accepts an
  EPCIS event. The units are the event's EPCs (unit SGTINs; an event that
  only carries SSCCs is charged per SSCC), the site is its business location,
  and the kind of site comes from the event's tier: manufacturer events at
  manufacturer rates, distributor and facility events at distributor rates.

  GS1 charges each unit once per kind of site, so every accepted event can be
  sent: only units reported for the first time cost anything. Manufacturer
  units were serialised by GS1, so they pay only the top-up to the
  both-services price.
  """
  use Oban.Worker,
    queue: :gs1,
    max_attempts: 5,
    unique: [period: 300, keys: [:outbox_event_id]]

  require Logger

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.Urn
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites

  @max_units 100_000

  def enqueue(%OutboxEvent{id: id}) do
    %{outbox_event_id: id} |> new() |> Oban.insert()
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"outbox_event_id" => id}}) do
    with %OutboxEvent{status: status} = event when status in ["accepted", "warning"] <-
           Repo.get(OutboxEvent, id),
         token when is_binary(token) <- Organizations.gs1_api_key(event.organization_id),
         [_ | _] = units <- units(event.payload) do
      site = site(event)

      units
      |> Enum.chunk_every(@max_units)
      |> Enum.reduce_while(:ok, fn chunk, :ok ->
        case MemberApi.charge_track_and_trace(chunk, site, api_token: token) do
          {:ok, _result} ->
            {:cont, :ok}

          # PPB already has the event; a low balance must not undo that. It
          # shows on the Billing page and in GS1's usage report.
          {:error, {:billing, message}} ->
            Logger.warning("Track & Trace not charged for event #{id}: #{message}")
            {:halt, :ok}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end)
      |> tap(fn _ -> Organizations.invalidate_serialisation_balance(event.organization_id) end)
    else
      _ -> :ok
    end
  end

  @doc false
  def units(payload) when is_map(payload) do
    epcs = List.wrap(payload["epcList"]) ++ List.wrap(payload["childEPCs"])
    sgtins = Enum.filter(epcs, &String.starts_with?(to_string(&1), "urn:epc:id:sgtin:"))
    ssccs = Enum.filter(epcs, &String.starts_with?(to_string(&1), "urn:epc:id:sscc:"))
    if(sgtins == [], do: ssccs, else: sgtins) |> Enum.uniq()
  end

  def units(_payload), do: []

  defp site(%OutboxEvent{participant_tier: tier, payload: payload}) do
    role = if tier == "manufacturer", do: "manufacturer", else: "distributor"

    gln =
      case Urn.gln_from_sgln(get_in(payload, ["bizLocation", "id"]) || "") do
        {:ok, gln} -> gln
        :error -> nil
      end

    %{
      site_role: role,
      site_gln: gln,
      site_name: Sites.name_for_gln(gln),
      serialised_by_gs1: role == "manufacturer"
    }
  end
end
