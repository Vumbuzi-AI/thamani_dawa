defmodule ThamaniDawa.Partners.Receiving do
  @moduledoc """
  Distributor goods receiving over the Partner API.

  Two ways in, both landing in `ThamaniDawa.GoodsReceipts` exactly as the
  warehouse app does (stock, receipt number, EPCIS receiving event):

    * a **consignment**: an approved own-organization transfer listed by
      `incoming/2`, received whole;
    * a **delivery** of one or more SSCCs from any supplier, resolved through
      GS1 Kenya and received as one goods receipt.

  GS1 lookups run before the idempotent transaction so no network call holds
  the integration lock. The goods-receipt posting key is derived from the
  integration and the request's Idempotency-Key, so even a retry that misses
  the stored response cannot post the same delivery twice.
  """

  import Ecto.Query

  alias ThamaniDawa.{GoodsReceipts, Manufacturing, Partners, Repo}
  alias ThamaniDawa.GoodsReceipts.{GoodsReceipt, ReceivingDiscrepancy}
  alias ThamaniDawa.Distributor.{GlnLookup, Inbound}
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Partners.{Idempotency, Integration}

  @max_ssccs 100

  @doc "Approved consignments addressed to the site and not yet received."
  def incoming(%Integration{role: :distributor} = integration, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["ship_to_gln"]),
         {:ok, scope} <- Inbound.receive_scope(integration.organization_id, site.id) do
      data =
        scope
        |> Manufacturing.list_incoming_shipments(site_id: site.id)
        |> Enum.map(&consignment/1)

      {:ok, %{data: data}}
    else
      {:error, :account_inactive} -> {:error, {:state_conflict, :account_inactive}}
      error -> error
    end
  end

  def incoming(_integration, _params), do: {:error, :forbidden}

  def receive(%Integration{role: :distributor} = integration, key, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["ship_to_gln"]) do
      case params do
        %{"consignment_id" => _id, "ssccs" => _ssccs} ->
          invalid("consignment_id", "Send either consignment_id or ssccs, not both.")

        %{"consignment_id" => id} when is_integer(id) ->
          receive_consignment(integration, key, site, id, params)

        %{"ssccs" => ssccs} when is_list(ssccs) ->
          receive_delivery(integration, key, site, ssccs, params)

        %{"consignment_id" => _id} ->
          invalid("consignment_id", "Use an integer consignment id.")

        _ ->
          invalid("ssccs", "Send either consignment_id or a list of ssccs.")
      end
    end
  end

  def receive(_integration, _key, _params), do: {:error, :forbidden}

  defp receive_consignment(integration, key, site, id, params) do
    Idempotency.execute(integration, site, "receipt.create", key, params, fn ->
      with {:ok, scope} <- Inbound.receive_scope(integration.organization_id, site.id),
           {:ok, receipt} <- GoodsReceipts.receive_consignment(scope, site, id) do
        created(receipt, %{"consignment_id" => id, "ssccs" => []})
      else
        {:error, :account_inactive} -> {:error, {:state_conflict, :account_inactive}}
        {:error, reason} -> receipt_error(reason)
      end
    end)
  end

  defp receive_delivery(integration, key, site, ssccs, params) do
    with :ok <- validate_ssccs(ssccs),
         replay? = Idempotency.claimed?(integration, "receipt.create", key),
         {:ok, lines, origin} <- resolve(integration, site, ssccs, replay?),
         {:ok, lines, missing} <- split_missing(lines, params["missing_serials"]),
         {:ok, origin} <- ensure_origin(origin, params["from_gln"]),
         {:ok, actor_id} <- Inbound.receipt_actor_id(integration.organization_id) do
      posting_key = posting_key(integration, key)

      Idempotency.execute(integration, site, "receipt.create", key, params, fn ->
        case GoodsReceipts.receive_delivery(
               integration.organization_id,
               actor_id,
               lines,
               posting_key,
               origin
             ) do
          {:ok, receipt} ->
            record_missing(integration, receipt, missing)

            created(receipt, %{
              "consignment_id" => nil,
              "ssccs" => ssccs,
              "missing_serials" => Enum.map(missing, & &1.attrs["serial"])
            })

          {:error, reason} ->
            receipt_error(reason)
        end
      end)
    else
      {:error, :account_inactive} -> {:error, {:state_conflict, :account_inactive}}
      error -> error
    end
  end

  # Resolves every SSCC first, so one bad label fails the whole delivery
  # before anything is posted. All SSCCs must come from one origin party.
  defp resolve(integration, site, ssccs, replay?) do
    ssccs
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, [], nil}, fn {sscc, index}, {:ok, lines, origin} ->
      with :ok <- if(replay?, do: :ok, else: not_received(integration, sscc)),
           {:ok, shipper} <- lookup(integration, sscc, index),
           :ok <- addressed_here(shipper, site, index),
           {:ok, items} <- receipt_lines(shipper, site, index) do
        {:cont, {:ok, lines ++ items, origin || Inbound.origin(shipper, sscc)}}
      else
        error -> {:halt, error}
      end
    end)
  end

  # The receiving event names who shipped the goods. It is derived from the
  # platform shipment or the minting manufacturer; for an off-platform
  # supplier the partner supplies it as `from_gln`.
  defp ensure_origin(%{gln: gln} = origin, _from_gln) when is_binary(gln) and gln != "",
    do: {:ok, origin}

  defp ensure_origin(_origin, from_gln) when is_binary(from_gln) do
    if valid_gln?(from_gln) do
      case GlnLookup.resolve_party(from_gln) do
        {:ok, party} -> {:ok, Map.take(party, [:gln, :company, :address, :po_box, :site_id])}
        {:error, _} -> {:ok, %{gln: from_gln, company: nil, address: nil}}
      end
    else
      invalid("from_gln", "Use a 13-digit GLN.")
    end
  end

  defp ensure_origin(_origin, _from_gln),
    do: invalid("from_gln", "The shipper is not known to the platform; send the supplier's GLN.")

  defp valid_gln?(gln) do
    Regex.match?(~r/\A\d{13}\z/, gln) and
      Sscc.mod10_check_digit(binary_part(gln, 0, 12)) == String.to_integer(String.last(gln))
  end

  defp not_received(integration, sscc) do
    if GoodsReceipts.sscc_received?(integration.organization_id, sscc),
      do: {:error, {:state_conflict, :already_received}},
      else: :ok
  end

  defp lookup(integration, sscc, index) do
    case Inbound.lookup(integration.organization_id, sscc) do
      {:ok, shipper} -> {:ok, shipper}
      {:error, :not_found} -> invalid("ssccs.#{index}", "GS1 does not know this SSCC.")
      {:error, _} -> {:error, :upstream_unavailable}
    end
  end

  defp addressed_here(shipper, site, index) do
    case Inbound.destination_gln(shipper) do
      gln when is_binary(gln) and gln != site.gln ->
        {:error,
         {:validation, "ssccs.#{index}",
          "This SSCC was shipped to GLN #{gln}, not to ship_to_gln."}}

      _ ->
        :ok
    end
  end

  defp split_missing(lines, nil), do: {:ok, lines, []}

  defp split_missing(lines, serials) when is_list(serials) do
    wanted = Enum.map(serials, &to_string/1)
    {missing, kept} = Enum.split_with(lines, &(&1.attrs["serial"] in wanted))
    found = Enum.map(missing, & &1.attrs["serial"])

    cond do
      Enum.uniq(wanted) != wanted ->
        invalid("missing_serials", "Each serial may appear once.")

      index = Enum.find_index(wanted, &(&1 not in found)) ->
        invalid("missing_serials.#{index}", "This serial is not in the SSCCs sent.")

      kept == [] ->
        invalid(
          "missing_serials",
          "At least one unit must arrive. Do not post a receipt for nothing."
        )

      true ->
        {:ok, kept, missing}
    end
  end

  defp split_missing(_lines, _serials), do: invalid("missing_serials", "Send a list of serials.")

  defp record_missing(_integration, _receipt, []), do: :ok

  defp record_missing(integration, receipt, missing) do
    if not Repo.exists?(from d in ReceivingDiscrepancy, where: d.goods_receipt_id == ^receipt.id) do
      Enum.each(missing, fn %{attrs: attrs} ->
        GoodsReceipts.create_discrepancy!(integration.organization_id, receipt.id, %{
          "sscc" => attrs["sscc"],
          "gtin" => attrs["gtin"],
          "batch_no" => attrs["batch_no"],
          "serial" => attrs["serial"],
          "expiry_date" => attrs["expiry_date"],
          "site_id" => attrs["site_id"],
          "quantity" => 1
        })
      end)
    end

    :ok
  end

  @doc "One goods receipt at a site the integration serves."
  def fetch(%Integration{role: :distributor} = integration, id) do
    with {id, ""} <- Integer.parse(to_string(id)),
         %GoodsReceipt{} = receipt <-
           Repo.one(
             from r in GoodsReceipt,
               where: r.id == ^id and r.organization_id == ^integration.organization_id,
               preload: [:items, :discrepancies]
           ),
         true <- Enum.any?(receipt.items, &(&1.site_id in integration.site_ids)) do
      {:ok, public_receipt(receipt)}
    else
      _ -> {:error, :not_found}
    end
  end

  def fetch(_integration, _id), do: {:error, :forbidden}

  @doc "A receipt as the API and webhooks show it. Needs `:items` and `:discrepancies` loaded."
  def public_receipt(receipt) do
    lines =
      receipt.items
      |> Enum.group_by(&{&1.gtin, &1.batch_no, &1.expiry_date, &1.sscc})
      |> Enum.map(fn {{gtin, batch_no, expiry, sscc}, items} ->
        %{
          "gtin" => gtin,
          "lot" => batch_no,
          "expiry_date" => expiry && Date.to_iso8601(expiry),
          "sscc" => sscc,
          "quantity" => items |> Enum.map(& &1.quantity) |> Enum.sum()
        }
      end)
      |> Enum.sort_by(&{&1["sscc"] || "", &1["gtin"] || "", &1["lot"] || ""})

    %{
      "id" => receipt.id,
      "number" => receipt.number,
      "received_at" => DateTime.to_iso8601(receipt.received_at),
      "origin_gln" => receipt.origin_gln,
      "origin_company" => receipt.origin_company,
      "needs_review" => receipt.needs_review,
      "lines" => lines,
      "missing" =>
        receipt.discrepancies
        |> Enum.sort_by(& &1.id)
        |> Enum.map(fn d ->
          %{
            "sscc" => d.sscc,
            "gtin" => d.gtin,
            "lot" => d.batch_no,
            "serial" => d.serial,
            "quantity" => d.quantity,
            "status" => Atom.to_string(d.status)
          }
        end)
    }
  end

  defp receipt_lines(shipper, site, index) do
    case Inbound.receipt_items(shipper, site.id) do
      {:ok, items} -> {:ok, items}
      {:error, _} -> invalid("ssccs.#{index}", "GS1 returned no contents for this SSCC.")
    end
  end

  defp validate_ssccs(ssccs) do
    cond do
      ssccs == [] or length(ssccs) > @max_ssccs ->
        invalid("ssccs", "Send 1 to #{@max_ssccs} SSCCs.")

      Enum.uniq(ssccs) != ssccs ->
        invalid("ssccs", "Each SSCC may appear once.")

      index = Enum.find_index(ssccs, &Sscc.reject_practice?/1) ->
        invalid(
          "ssccs.#{index}",
          "This is a simulated SSCC from the Simulator (prefix 6160000). It cannot be received in production."
        )

      true ->
        case Enum.find_index(ssccs, &(not Sscc.valid?(&1))) do
          nil -> :ok
          index -> invalid("ssccs.#{index}", "Use an 18-digit SSCC with a valid check digit.")
        end
    end
  end

  # GoodsReceipts keys postings by UUID: derive a stable one (RFC 4122
  # version 5 layout) from the integration and the request's Idempotency-Key.
  defp posting_key(integration, key) do
    <<a::48, _::4, b::12, _::2, c::62, _::binary>> =
      :crypto.hash(:sha256, "partner-receipt:" <> integration.id <> ":" <> key)

    Ecto.UUID.load!(<<a::48, 5::4, b::12, 2::2, c::62>>)
  end

  defp created(receipt, extra) do
    body = %{
      "data" =>
        Map.merge(
          %{
            "id" => receipt.id,
            "number" => receipt.number,
            "received_at" => DateTime.to_iso8601(receipt.received_at)
          },
          extra
        )
    }

    {:ok, 201, body, "/partner/v1/receipts/#{receipt.id}"}
  end

  defp consignment(shipment) do
    %{
      "consignment_id" => shipment.id,
      "reference" => shipment.reference,
      "shipped_at" => shipment.shipped_at && DateTime.to_iso8601(shipment.shipped_at),
      "origin_gln" => shipment.origin_gln,
      "origin_company" => shipment.origin_company,
      "ssccs" =>
        shipment.items
        |> Enum.map(&(&1.shipper_sscc && &1.shipper_sscc.code))
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp receipt_error(%Ecto.Changeset{} = changeset), do: {:error, changeset}
  defp receipt_error(:not_found), do: {:error, :not_found}
  defp receipt_error({:invalid_state, _}), do: {:error, {:state_conflict, :invalid_state}}
  defp receipt_error(:already_received), do: {:error, {:state_conflict, :already_received}}
  defp receipt_error(reason) when is_atom(reason), do: {:error, {:receipt_rejected, reason}}
  defp receipt_error(reason), do: {:error, {:receipt_rejected, inspect(reason)}}

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
