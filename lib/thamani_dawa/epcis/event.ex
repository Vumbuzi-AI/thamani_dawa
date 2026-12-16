defmodule ThamaniDawa.Epcis.Event do
  @moduledoc """
  Builders for the EPCIS 2.0 JSON-LD events v1 submits to the PPB Hub
  (docs/PPB_TNT_INTEGRATION.md §5): distributor Receiving, Packing,
  Unpacking and Shipping, plus manufacturer Commission, Pallet Packing and
  Damage. Builders are pure — they take plain maps and return
  `{:ok, event_map}` or `{:error, {field, reason}}`; persistence and
  submission live in `ThamaniDawa.Epcis.Outbox` / `SubmissionWorker`.

  Per the platform profile, JSON-LD events carry plain CBV tokens
  (`"receiving"`, `"in_transit"`, `"desadv"`) — never full CBV URNs.
  """

  alias ThamaniDawa.Epcis.Urn

  @time_zone_offset "+03:00"

  @error_reasons ~w(did_not_occur incorrect_data)

  @doc """
  Distributor inbound receiving (D1). The PPB Hub spec (§3.2.1/§3.3.1) lists
  `epcList` as mandatory for Receiving with no `quantityList` alternative
  (unlike Dispensing/Regulator Approval, which explicitly allow either) —
  so `ssccs` (the inbound case/pallet SSCCs) and/or `sgtins` (loose serialised
  units as `%{gtin:, serial:}`, e.g. packs a customer returns) must hold at
  least one EPC; there is no class-level fallback.
  """
  def receiving(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, source_party} <- sgln(args, :source_party_gln),
         {:ok, destination_party} <- sgln(args, :destination_party_gln),
         {:ok, sscc_epcs} <- sscc_urns(args),
         {:ok, sgtin_epcs} <- sgtin_urns(args, :sgtins, :sgtin),
         epcs = sscc_epcs ++ sgtin_epcs,
         :ok <- require_content(epcs, []) do
      event = %{
        "type" => "ObjectEvent",
        "eventID" => event_id(args),
        "eventTime" => event_time(args),
        "eventTimeZoneOffset" => @time_zone_offset,
        "epcList" => epcs,
        "action" => "OBSERVE",
        "bizStep" => "receiving",
        "disposition" => Map.get(args, :disposition, "active"),
        "readPoint" => %{"id" => biz_location},
        "bizLocation" => %{"id" => biz_location},
        "bizTransactionList" => [
          biz_transaction("recadv", args.org_prefix, args.grn_number)
        ],
        "sourceList" => [%{"type" => "owning_party", "source" => source_party}],
        "destinationList" => [
          %{"type" => "owning_party", "destination" => destination_party}
        ]
      }

      {:ok, event}
    end
  end

  @doc """
  Distributor packing (D2) — one AggregationEvent per shipper, emitted when
  the shipper's SSCC is assigned at approval. Also used when a storage split
  packs a new mini-SSCC.

  Serialized contents go in `childEPCs`. A quantity-only parent (no unit
  serials) packs with `quantityList` instead. Passing neither is refused.
  Omitting `:quantities` leaves the serialized payload unchanged.
  """
  def packing(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, parent} <- Urn.sscc(args.parent_sscc, String.length(args.org_prefix)),
         {:ok, children} <- child_sgtins(args),
         {:ok, quantity_list} <- quantity_elements(args),
         :ok <- require_content(children, quantity_list) do
      event =
        %{
          "type" => "AggregationEvent",
          "eventID" => event_id(args),
          "eventTime" => event_time(args),
          "eventTimeZoneOffset" => @time_zone_offset,
          "parentID" => parent,
          "action" => "ADD",
          "bizStep" => "packing",
          "disposition" => "active",
          "readPoint" => %{"id" => biz_location},
          "bizLocation" => %{"id" => biz_location}
        }
        |> put_if_present("childEPCs", children)
        |> put_if_present("quantityList", quantity_list)

      {:ok, event}
    end
  end

  @doc "Manufacturer pallet packing: a pallet SSCC is parent of completed shipper SSCCs."
  def sscc_packing(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, parent} <- Urn.sscc(args.parent_sscc, String.length(args.org_prefix)),
         {:ok, children} <- sscc_urns(Map.put(args, :ssccs, Map.get(args, :sscc_children, []))),
         :ok <- require_content(children, []) do
      {:ok,
       %{
         "type" => "AggregationEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "parentID" => parent,
         "childEPCs" => children,
         "action" => "ADD",
         "bizStep" => "packing",
         "disposition" => "active",
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location}
       }}
    end
  end

  @doc """
  Distributor unpacking (D4) — AggregationEvent DELETE for units physically
  removed from a received SSCC. Partial unpack is allowed: `children` /
  `quantities` describe only what left the parent, not the whole case.
  Serialized contents go in `childEPCs`; a quantity-only case uses
  `quantityList`. At least one of the two must be non-empty.
  """
  def unpack(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, parent} <-
           Urn.sscc(args.parent_sscc, Urn.prefix_length_for(args.parent_sscc, args.org_prefix)),
         {:ok, unit_children} <- child_sgtins(args),
         {:ok, sscc_children} <-
           sscc_urns(Map.put(args, :ssccs, Map.get(args, :sscc_children, []))),
         children = sscc_children ++ unit_children,
         {:ok, quantity_list} <- quantity_elements(args),
         :ok <- require_content(children, quantity_list) do
      event =
        %{
          "type" => "AggregationEvent",
          "eventID" => event_id(args),
          "eventTime" => event_time(args),
          "eventTimeZoneOffset" => @time_zone_offset,
          "parentID" => parent,
          "action" => "DELETE",
          "bizStep" => "unpacking",
          "disposition" => "active",
          "readPoint" => %{"id" => biz_location},
          "bizLocation" => %{"id" => biz_location}
        }
        |> put_if_present("childEPCs", children)
        |> put_if_present("quantityList", quantity_list)

      {:ok, event}
    end
  end

  @doc """
  Decommissions a logistic unit's SSCC (CBV `decommissioning`/`inactive`).
  The inbound case ceases to exist once it is broken into mini-SSCCs for
  storage, so its SSCC is retired after the unpack. `epcList` carries only
  the parent SSCC — never child SGTINs.
  """
  def decommission(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, sscc} <- Urn.sscc(args.sscc, String.length(args.org_prefix)) do
      {:ok,
       %{
         "type" => "ObjectEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "epcList" => [sscc],
         "action" => "DELETE",
         "bizStep" => "decommissioning",
         "disposition" => "inactive",
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location}
       }}
    end
  end

  @doc """
  Distributor outbound shipping (D3). `ssccs` are the approved shipment's
  shipper SSCCs — child SGTINs must never appear here.
  """
  def shipping(args) do
    destination_party_args =
      Map.put(
        args,
        :destination_party_gln,
        Map.get(args, :destination_party_gln, args.destination_gln)
      )

    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, destination} <- sgln(args, :destination_gln),
         {:ok, destination_party} <- sgln(destination_party_args, :destination_party_gln),
         {:ok, epcs} <- sscc_urns(args),
         :ok <- require_content(epcs, []) do
      {:ok,
       %{
         "type" => "ObjectEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "epcList" => epcs,
         "action" => "OBSERVE",
         "bizStep" => "shipping",
         "disposition" => Map.get(args, :disposition, "in_transit"),
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location},
         "bizTransactionList" => [
           biz_transaction("desadv", args.org_prefix, args.order_number)
         ],
         "sourceList" => [
           %{"type" => "owning_party", "source" => biz_location},
           %{"type" => "location", "source" => biz_location}
         ],
         "destinationList" => [
           %{"type" => "owning_party", "destination" => destination_party},
           %{"type" => "location", "destination" => destination}
         ]
       }}
    end
  end

  @doc """
  Facility dispensing (F2) — synchronous-capable ObjectEvent for stock handed
  over a pharmacy counter (docs/PPB_TNT_INTEGRATION.md §5.2). `epcs` holds
  allocations with a known unit serial (one SGTIN per physically dispensed
  unit — only valid when exactly one unit was taken under that serial);
  `quantities` holds the class-level GTIN + lot + quantity remainder. At
  least one of the two must be non-empty; both together is a mixed dispense.
  Never SSCCs — only SGTINs are allowed in `epcList` at dispensing.
  """
  def dispensing(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, epcs} <- sgtin_urns(args, :epcs, :epc),
         {:ok, quantity_list} <- quantity_elements(args),
         :ok <- require_content(epcs, quantity_list) do
      event =
        %{
          "type" => "ObjectEvent",
          "eventID" => event_id(args),
          "eventTime" => event_time(args),
          "eventTimeZoneOffset" => @time_zone_offset,
          "action" => "OBSERVE",
          "bizStep" => "dispensing",
          "disposition" => "dispensed",
          "readPoint" => %{"id" => biz_location},
          "bizLocation" => %{"id" => biz_location}
        }
        |> put_if_present("epcList", epcs)
        |> put_if_present("quantityList", quantity_list)

      {:ok, event}
    end
  end

  @doc """
  Manufacturer commissioning — ObjectEvent ADD/`commissioning`/`active` for
  freshly serialised units entering circulation for the first time. Always
  SGTIN `epcList` — commissioning is inherently a per-serial act.
  """
  def commission(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, epcs} <- sgtin_urns(args, :epcs, :epc),
         {:ok, ilmd} <- commissioning_ilmd(args),
         :ok <- require_content(epcs, []) do
      {:ok,
       %{
         "type" => "ObjectEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "epcList" => epcs,
         "action" => "ADD",
         "bizStep" => "commissioning",
         "disposition" => "active",
         "ilmd" => ilmd,
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location}
       }}
    end
  end

  @doc """
  Manufacturer decommissioning of commissioned serials that will never be
  used — ObjectEvent DELETE/`decommissioning`/`inactive` over SGTINs.
  """
  def serial_decommission(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, epcs} <- sgtin_urns(args, :epcs, :epc),
         :ok <- require_content(epcs, []) do
      {:ok,
       %{
         "type" => "ObjectEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "epcList" => epcs,
         "action" => "DELETE",
         "bizStep" => "decommissioning",
         "disposition" => "inactive",
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location}
       }}
    end
  end

  @doc """
  Manufacturer damage declaration — ObjectEvent DELETE/`decommissioning`/
  `damaged` for serials that were labelled but will not be packed. The
  declared serials were commissioned, so they stay in the `epcList`.
  """
  def damaged(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, epcs} <- sgtin_urns(args, :epcs, :epc),
         :ok <- require_content(epcs, []) do
      {:ok,
       %{
         "type" => "ObjectEvent",
         "eventID" => event_id(args),
         "eventTime" => event_time(args),
         "eventTimeZoneOffset" => @time_zone_offset,
         "epcList" => epcs,
         "action" => "DELETE",
         "bizStep" => "decommissioning",
         "disposition" => "damaged",
         "readPoint" => %{"id" => biz_location},
         "bizLocation" => %{"id" => biz_location}
       }}
    end
  end

  defp commissioning_ilmd(args) do
    lot = Map.get(args, :lot_number)
    expiry = Map.get(args, :item_expiration_date)

    cond do
      not is_binary(lot) or lot == "" -> {:error, {:lot_number, "is required for commissioning"}}
      is_nil(expiry) -> {:error, {:item_expiration_date, "is required for commissioning"}}
      true -> {:ok, %{"lotNumber" => lot, "itemExpirationDate" => format_date(expiry)}}
    end
  end

  defp format_date(%Date{} = date), do: Date.to_iso8601(date)
  defp format_date(date) when is_binary(date), do: date

  @doc """
  Batch status-transition events (docs/PPB_TNT_INTEGRATION.md §4.3/§4.4):
  damaged, expired, stolen, lost, exported, recalled, destroyed. Always
  lot-level (`quantityList`); the PPB sandbox accepts lot-level status
  events. `reference`/`reference_type` are optional (omitted for expiry and
  lost goods) and become a `bizTransactionList` entry when present, with the
  reference reduced to URN-safe characters.
  """
  def status_change(args) do
    with {:ok, biz_location} <- sgln(args, :biz_location_gln),
         {:ok, quantity_list} <- quantity_elements(args),
         :ok <- require_content([], quantity_list) do
      event =
        %{
          "type" => "ObjectEvent",
          "eventID" => event_id(args),
          "eventTime" => event_time(args),
          "eventTimeZoneOffset" => @time_zone_offset,
          "quantityList" => quantity_list,
          "action" => "OBSERVE",
          "bizStep" => args.biz_step,
          "disposition" => args.disposition,
          "readPoint" => %{"id" => biz_location},
          "bizLocation" => %{"id" => biz_location}
        }
        |> maybe_put_biz_transaction(args)

      {:ok, event}
    end
  end

  defp maybe_put_biz_transaction(
         event,
         %{reference: reference, reference_type: reference_type} = args
       )
       when is_binary(reference) and reference != "" and is_binary(reference_type) do
    case urn_safe(reference) do
      "" ->
        event

      safe ->
        Map.put(event, "bizTransactionList", [
          biz_transaction(reference_type, args.org_prefix, safe)
        ])
    end
  end

  defp maybe_put_biz_transaction(event, _args), do: event

  @doc false
  def urn_safe(reference) do
    reference
    |> String.normalize(:nfd)
    |> String.replace(~r/[^A-Za-z0-9._-]+/u, "-")
    |> String.replace(~r/-{2,}/, "-")
    |> String.trim("-")
    |> String.slice(0, 120)
  end

  defp event_id(%{event_id: uuid}), do: "urn:uuid:" <> uuid

  @doc """
  Builds the EPCIS 2.0 error-declaration form of an already-stored event
  (docs/PPB_TNT_INTEGRATION.md §7, manual test T7): the same payload — same
  `eventID`, same body — with an `errorDeclaration` injected. Since the Hub
  treats accepted events as immutable, re-declaring the same event with the
  declaration attached is the only legal same-eventID resubmission and the
  only way to void or correct something already stored.

  `args`:

    * `:declaration_time` — must be strictly after the payload's `eventTime`
    * `:reason` — a CBV error reason token, `"did_not_occur"` or
      `"incorrect_data"`
    * `:corrective_event_ids` — optional list of `urn:uuid:` references to
      the events that fix a declared-incorrect event; only included when
      non-empty
  """
  def error_declaration(payload, args) when is_map(payload) and is_map(args) do
    with {:ok, reason} <- error_reason(args),
         {:ok, declaration_time} <- declaration_time(args, payload),
         :ok <- require_event_id(payload) do
      declaration =
        %{"declarationTime" => iso8601(declaration_time), "reason" => reason}
        |> maybe_put_corrective_ids(args)

      {:ok, Map.put(payload, "errorDeclaration", declaration)}
    end
  end

  defp error_reason(%{reason: reason}) when reason in [:did_not_occur, :incorrect_data],
    do: {:ok, Atom.to_string(reason)}

  defp error_reason(%{reason: reason}) when reason in @error_reasons, do: {:ok, reason}

  defp error_reason(%{reason: _reason}), do: {:error, {:reason, :invalid}}

  defp declaration_time(%{declaration_time: %DateTime{} = time}, payload) do
    with {:ok, event_time, _offset} <- parse_event_time(payload),
         :ok <- check_declared_later(time, event_time) do
      {:ok, time}
    end
  end

  defp declaration_time(_args, _payload), do: {:error, {:declaration_time, :missing}}

  defp parse_event_time(%{"eventTime" => iso}) when is_binary(iso) do
    DateTime.from_iso8601(iso)
  end

  defp parse_event_time(_payload), do: {:error, {:event_time, :missing}}

  defp check_declared_later(declaration_time, event_time) do
    if DateTime.compare(declaration_time, event_time) == :gt do
      :ok
    else
      {:error, {:declaration_time, :not_after_event_time}}
    end
  end

  defp require_event_id(%{"eventID" => event_id}) when is_binary(event_id) and event_id != "",
    do: :ok

  defp require_event_id(_payload), do: {:error, {:event_id, :missing}}

  defp maybe_put_corrective_ids(declaration, %{corrective_event_ids: [_ | _] = ids}) do
    Map.put(declaration, "correctiveEventIDs", ids)
  end

  defp maybe_put_corrective_ids(declaration, _args), do: declaration

  defp iso8601(time) do
    time
    |> DateTime.shift_zone!("Etc/UTC")
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
  end

  defp event_time(%{event_time: %DateTime{} = time}) do
    time
    |> DateTime.shift_zone!("Etc/UTC")
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
  end

  defp sgln(args, key) do
    case Map.fetch!(args, key) do
      gln when is_binary(gln) and gln != "" ->
        case Urn.sgln(gln, Urn.prefix_length_for(gln, args.org_prefix)) do
          {:ok, urn} -> {:ok, urn}
          {:error, reason} -> {:error, {key, reason}}
        end

      _missing ->
        {:error, {key, :missing}}
    end
  end

  defp sscc_urns(args) do
    args
    |> Map.get(:ssccs, [])
    |> map_while_ok(fn sscc ->
      case Urn.sscc(sscc, Urn.prefix_length_for(sscc, args.org_prefix)) do
        {:ok, urn} -> {:ok, urn}
        {:error, reason} -> {:error, {:sscc, sscc, reason}}
      end
    end)
  end

  defp child_sgtins(args), do: sgtin_urns(args, :children, :child)

  defp sgtin_urns(args, key, error_tag) do
    args
    |> Map.get(key, [])
    |> map_while_ok(fn %{gtin: gtin, serial: serial} ->
      case Urn.sgtin(gtin, serial, Urn.prefix_length_for(gtin, args.org_prefix)) do
        {:ok, urn} -> {:ok, urn}
        {:error, reason} -> {:error, {error_tag, gtin, reason}}
      end
    end)
  end

  defp quantity_elements(args) do
    args
    |> Map.get(:quantities, [])
    |> map_while_ok(fn %{gtin: gtin, lot: lot, quantity: quantity} = line ->
      case Urn.lgtin(gtin, lot, Urn.prefix_length_for(gtin, args.org_prefix)) do
        {:ok, urn} ->
          {:ok,
           %{
             "epcClass" => urn,
             "quantity" => quantity,
             "uom" => Map.get(line, :uom, "EA")
           }}

        {:error, reason} ->
          {:error, {:quantity, gtin, reason}}
      end
    end)
  end

  defp require_content([], []), do: {:error, :empty_event}
  defp require_content(_epcs, _quantities), do: :ok

  defp put_if_present(event, _key, []), do: event
  defp put_if_present(event, key, value), do: Map.put(event, key, value)

  defp biz_transaction(type, org_prefix, reference) do
    %{
      "type" => type,
      "bizTransaction" => "urn:epcglobal:cbv:bt:#{org_prefix}:#{reference}"
    }
  end

  defp map_while_ok(items, fun) do
    result =
      Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
        case fun.(item) do
          {:ok, value} -> {:cont, {:ok, [value | acc]}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)

    case result do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      error -> error
    end
  end
end
