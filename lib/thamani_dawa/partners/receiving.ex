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

  alias ThamaniDawa.{GoodsReceipts, Manufacturing, Partners}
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
      {:error, :account_inactive} -> {:error, :state_conflict}
      error -> error
    end
  end

  def incoming(_integration, _params), do: {:error, :forbidden}

  def receive(%Integration{role: :distributor} = integration, key, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["ship_to_gln"]) do
      case params do
        %{"consignment_id" => id} when is_integer(id) ->
          receive_consignment(integration, key, site, id, params)

        %{"ssccs" => ssccs} when is_list(ssccs) ->
          receive_delivery(integration, key, site, ssccs, params)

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
        {:error, :account_inactive} -> {:error, :state_conflict}
        {:error, reason} -> receipt_error(reason)
      end
    end)
  end

  defp receive_delivery(integration, key, site, ssccs, params) do
    with :ok <- validate_ssccs(ssccs),
         {:ok, lines, origin} <- resolve(integration, site, ssccs),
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
          {:ok, receipt} -> created(receipt, %{"consignment_id" => nil, "ssccs" => ssccs})
          {:error, reason} -> receipt_error(reason)
        end
      end)
    else
      {:error, :account_inactive} -> {:error, :state_conflict}
      error -> error
    end
  end

  # Resolves every SSCC first, so one bad label fails the whole delivery
  # before anything is posted. All SSCCs must come from one origin party.
  defp resolve(integration, site, ssccs) do
    ssccs
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, [], nil}, fn {sscc, index}, {:ok, lines, origin} ->
      with {:ok, shipper} <- lookup(integration, sscc, index),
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

    {:ok, 201, body, nil}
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
  defp receipt_error({:invalid_state, _}), do: {:error, :state_conflict}
  defp receipt_error(:already_received), do: {:error, :state_conflict}
  defp receipt_error(reason) when is_atom(reason), do: {:error, {:receipt_rejected, reason}}
  defp receipt_error(reason), do: {:error, {:receipt_rejected, inspect(reason)}}

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
