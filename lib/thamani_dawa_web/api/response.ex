defmodule ThamaniDawaWeb.Api.Response do
  @moduledoc """
  JSON envelope for `/api/v1`.

  Success bodies are `%{"data" => ...}` plus optional `"meta"`. Errors are
  `%{"error" => %{"code", "message", "fields"}}`. Branch on `code`.
  """

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  require Logger

  def data(conn, payload, status \\ 200) do
    conn
    |> put_status(status)
    |> json(%{data: payload})
  end

  def page(conn, entries, meta) do
    json(conn, %{data: entries, meta: meta})
  end

  def error(conn, status, code, message, extra \\ %{}) do
    Logger.warning("#{conn.method} #{conn.request_path} #{status} #{code}: #{message}")
    body = Map.merge(%{code: code, message: message}, extra)

    conn
    |> put_status(status)
    |> json(%{error: body})
  end

  def changeset(conn, %Ecto.Changeset{} = changeset) do
    error(conn, 422, "validation_failed", "Some fields are invalid.", %{
      fields: field_errors(changeset)
    })
  end

  def reason(conn, {:account_locked, locked_until}) do
    extra =
      if match?(%DateTime{}, locked_until),
        do: %{locked_until: DateTime.to_iso8601(locked_until)},
        else: %{}

    error(conn, 423, "account_locked", "This account is locked. Try again later.", extra)
  end

  def reason(conn, reason) do
    {status, code, message} = reason_details(reason)
    error(conn, status, code, message)
  end

  def field_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end

  defp reason_details(:bad_request),
    do: {400, "bad_request", "The request is missing a required value."}

  defp reason_details(:device_required),
    do: {400, "bad_request", "Missing X-Device-Id."}

  defp reason_details(:invalid_credentials),
    do: {401, "invalid_credentials", "Invalid email or password."}

  defp reason_details(:invalid_token), do: {401, "invalid_token", "Sign in again."}
  defp reason_details(:unauthorized), do: {401, "unauthorized", "Sign in again."}

  defp reason_details(:account_inactive),
    do: {403, "account_inactive", "This account is disabled."}

  defp reason_details(:account_locked),
    do: {423, "account_locked", "This account is locked. Try again later."}

  defp reason_details(:rate_limited),
    do: {429, "rate_limited", "Too many attempts. Try again later."}

  defp reason_details(:forbidden), do: {403, "forbidden", "You cannot do that."}

  defp reason_details(:not_assigned),
    do: {403, "not_assigned", "You are not assigned to that site."}

  defp reason_details(:not_found), do: {404, "not_found", "Not found."}

  defp reason_details(:unknown_lot),
    do: {404, "not_found", "No batch on this line matches that code."}

  defp reason_details(:parties_required),
    do: {409, "parties_required", "Set From and To before opening a box."}

  defp reason_details(:no_unpacked),
    do: {409, "no_unpacked", "No loose serials on this batch."}

  defp reason_details(:already_claimed),
    do: {409, "already_claimed", "That serial is already in another box."}

  defp reason_details(:not_editable),
    do: {409, "not_editable", "This box is already saved."}

  defp reason_details(:idempotency_conflict),
    do:
      {409, "idempotency_conflict",
       "That idempotency key was already used with a different request."}

  defp reason_details(:invalid_gln),
    do: {422, "invalid_gln", "Enter a 13-digit GLN."}

  defp reason_details(:same_party),
    do: {422, "same_party", "From and To must be different."}

  defp reason_details(:wrong_batch),
    do: {422, "wrong_batch", "That serial is not from this batch."}

  defp reason_details(:not_unpacked),
    do: {422, "not_unpacked", "That serial is already packed."}

  defp reason_details(:invalid_destination),
    do:
      {422, "invalid_destination",
       "Send to_gln, or a to address with company_name, address and city."}

  defp reason_details({:gs1_rejected, message}) when is_binary(message) and message != "",
    do: {422, "gs1_rejected", "GS1 rejected the shipper: #{message}"}

  defp reason_details({:gs1_rejected, _message}),
    do: {422, "gs1_rejected", "GS1 rejected the shipper."}

  defp reason_details(:unreadable),
    do: {422, "unreadable", "Could not read that scan."}

  defp reason_details(:empty_box),
    do: {422, "empty_box", "Scan at least one serial before saving."}

  defp reason_details(:already_received),
    do: {409, "already_received", "This SSCC, or something in it, was already received."}

  defp reason_details(:practice_sscc),
    do: {422, "practice_sscc", "This SSCC comes from the Simulator and can't be received."}

  defp reason_details(:origin_required),
    do: {422, "origin_required", "We couldn't tell who sent this SSCC."}

  defp reason_details(:expired_stock),
    do: {422, "expired_stock", "This SSCC holds expired stock and can't be received."}

  defp reason_details(:duplicate_sscc),
    do: {422, "duplicate_sscc", "The same SSCC appears more than once."}

  defp reason_details(:empty_delivery),
    do: {422, "empty_delivery", "This SSCC holds no stock to receive."}

  defp reason_details({:wrong_destination, _gln}),
    do: {422, "wrong_destination", "This SSCC is addressed to a different site."}

  defp reason_details(:empty_pallet),
    do: {422, "empty_pallet", "Add at least one shipper before saving."}

  defp reason_details(:po_required),
    do: {422, "po_required", "Enter the order number for this pallet."}

  defp reason_details(:shipper_full),
    do:
      {422, "shipper_full", "This shipper already has its packs. Save it and start the next one."}

  defp reason_details(:out_of_stock),
    do: {422, "insufficient_stock", "There is not enough stock."}

  defp reason_details(:insufficient_quantity),
    do: {422, "insufficient_stock", "There is not enough stock."}

  defp reason_details(:insufficient_stock),
    do: {422, "insufficient_stock", "There is not enough stock."}

  defp reason_details(:invalid_gtin),
    do: {422, "invalid_gtin", "That is not a valid GTIN or GS1 scan."}

  defp reason_details(:site_required), do: {422, "site_required", "Choose a site first."}
  defp reason_details(:no_lines), do: {422, "validation_failed", "Add at least one line."}

  defp reason_details(:duplicate_products),
    do: {422, "validation_failed", "Each product can only appear once."}

  defp reason_details(:reason_required),
    do: {422, "validation_failed", "A reason is required to change a completed result."}

  defp reason_details(:unsupported_preparation_method),
    do:
      {422, "unsupported_preparation_method",
       "This batch can only be prepared during packing. Choose that option and try again."}

  defp reason_details(:serialization_not_completed),
    do:
      {422, "serialization_not_completed",
       "Generate product serials before creating shippers for this batch."}

  defp reason_details(:preparation_method_locked),
    do:
      {422, "preparation_method_locked",
       "This batch has already started packing. Refresh it and continue from the current step."}

  defp reason_details(:sscc_prerequisites_missing),
    do:
      {422, "sscc_prerequisites_missing",
       "A valid ship-from and ship-to GLN is needed before a shipper can be created."}

  defp reason_details(:sscc_unavailable),
    do: {503, "unavailable", "GS1 couldn't create the shipper label right now. Try again."}

  defp reason_details(:reconciliation_required),
    do:
      {422, "reconciliation_required",
       "We couldn't confirm whether GS1 created the label. Check your GS1 account before trying again."}

  defp reason_details(:not_actionable),
    do:
      {422, "not_actionable",
       "That step is no longer available. Refresh the batch and continue from the current step."}

  defp reason_details(:unconfigured),
    do:
      {422, "unconfigured",
       "GS1 isn't set up for your organization. Add your GS1 key in organization settings."}

  defp reason_details(:unavailable),
    do: {503, "unavailable", "We couldn't reach GS1. Try again in a moment."}

  defp reason_details(:unknown_serial),
    do: {422, "unknown_serial", "That serial is not in this batch."}

  defp reason_details(:already_aggregated),
    do: {422, "already_aggregated", "That item is already packed."}

  defp reason_details(:unknown_shipper),
    do: {422, "unknown_shipper", "No shipper with that label was found."}

  defp reason_details(:already_shipped),
    do: {422, "already_shipped", "This shipment has already shipped."}

  defp reason_details(:shipper_expired),
    do: {422, "shipper_expired", "A shipper on this pallet has expired."}

  defp reason_details(:destination_unresolved),
    do: {422, "destination_unresolved", "The destination could not be resolved."}

  defp reason_details({:ineligible, _}),
    do: {422, "ineligible", "This pallet cannot be shipped."}

  defp reason_details(:not_approved),
    do: {422, "not_approved", "Approve the shipment first."}

  defp reason_details(:no_shippers),
    do: {422, "no_shippers", "Pick the shippers to put on the pallet first."}

  defp reason_details(:invalid_shipper),
    do:
      {422, "invalid_shipper",
       "That shipper can't go on this pallet. It may already be on one, or not be in this shipment."}

  defp reason_details(:no_shippers_captured),
    do: {422, "no_shippers_captured", "Scan at least one shipper before continuing."}

  defp reason_details(:capacity_not_reached),
    do: {422, "capacity_not_reached", "Scan more items before finishing this shipper."}

  defp reason_details(:capacity_reached),
    do: {422, "capacity_reached", "This shipper is full. Request its label first."}

  defp reason_details(:parent_mismatch),
    do: {422, "parent_mismatch", "That label does not match."}

  defp reason_details(:pallet_not_found),
    do: {404, "not_found", "That pallet is no longer open."}

  defp reason_details({:invalid, message}) when is_binary(message) and message != "",
    do: {422, "label_incomplete", message}

  defp reason_details(:label_incomplete),
    do:
      {422, "label_incomplete",
       "This pallet needs a destination address and an order number before a label can be minted."}

  defp reason_details(:invalid_scan),
    do: {422, "invalid_scan", "That code could not be used here. Scan it again."}

  defp reason_details(:duplicate_scan),
    do: {422, "duplicate_scan", "That item has already been scanned."}

  defp reason_details(:line_required),
    do: {422, "line_required", "Choose the product line you are packing before scanning."}

  defp reason_details(:wrong_line),
    do: {422, "wrong_line", "That pack is not the product selected for this line."}

  defp reason_details(:line_full),
    do: {422, "line_full", "That line already has every pack it needs."}

  defp reason_details(:shipper_incomplete),
    do: {422, "shipper_incomplete", "Finish every line on this shipper before printing the slip."}

  defp reason_details(:invalid_product_identifier),
    do: {422, "invalid_product_identifier", "That product code is not valid for this batch."}

  defp reason_details(:wrong_product_or_batch),
    do: {422, "wrong_product_or_batch", "That item belongs to a different product or batch."}

  defp reason_details(:invalid_sscc),
    do: {422, "invalid_sscc", "That shipper label is not valid."}

  defp reason_details(:shipper_in_transit),
    do: {422, "shipper_in_transit", "That shipper is already on a shipment."}

  defp reason_details(:shipper_not_completed),
    do: {422, "shipper_not_completed", "That shipper has not been packed yet."}

  defp reason_details(:shipper_blocked),
    do: {422, "shipper_blocked", "That shipper label is blocked."}

  defp reason_details(:on_shipment),
    do: {422, "on_shipment", "That shipper is already on a shipment."}

  defp reason_details(:empty_shipper),
    do: {422, "empty_shipper", "That shipper has no confirmed contents."}

  defp reason_details(:missing_destination),
    do: {422, "missing_destination", "That shipper has no destination."}

  defp reason_details(:different_destination),
    do: {422, "different_destination", "That shipper is going to a different destination."}

  defp reason_details(:different_origin),
    do: {422, "different_origin", "That shipper is at a different site."}

  defp reason_details(:manufacturing_site_required),
    do:
      {422, "manufacturing_site_required",
       "Choose a manufacturing site with a GLN to build a pallet."}

  defp reason_details(:no_available_sscc),
    do: {422, "no_available_sscc", "There is no shipper label available right now."}

  defp reason_details(:prepacked_batch),
    do:
      {422, "prepacked_batch",
       "This batch's shippers were created with its serials. Check packing instead of aggregating."}

  defp reason_details(:batch_not_ready),
    do: {422, "batch_not_ready", "This batch is not ready for that step yet."}

  defp reason_details(:shipper_preparation_required),
    do: {422, "shipper_preparation_required", "Prepare this batch for shipper packing first."}

  defp reason_details(:invalid_session_stage),
    do:
      {422, "invalid_session_stage",
       "This step is no longer available. Refresh the batch and continue from the current step."}

  defp reason_details(:active_session_exists),
    do: {422, "active_session_exists", "This batch already has an active packing session."}

  defp reason_details(:batch_not_found),
    do: {404, "not_found", "That batch is no longer available."}

  defp reason_details(:missing_serials),
    do: {422, "missing_serials", "GS1 returned no serials for this batch. Try again."}

  defp reason_details(:not_reconcilable),
    do: {422, "not_reconcilable", "This batch does not need that check. Refresh it and continue."}

  defp reason_details({:epcis_unbuildable, reason}) do
    {422, "epcis_unbuildable", "Reporting could not be prepared: #{epcis_reason(reason)}"}
  end

  defp reason_details(:missing_gs1_company_prefix) do
    {422, "missing_gs1_company_prefix", "Your organization has no GS1 company prefix."}
  end

  defp reason_details({:biz_location_gln, :missing}) do
    {422, "biz_location_gln_missing", "Set your site GLN before reporting this action."}
  end

  defp reason_details({:destination_gln, :missing}) do
    {422, "destination_gln_missing", "Set a destination GLN before reporting this action."}
  end

  defp reason_details({:source_party_gln, :missing}) do
    {422, "source_party_gln_missing",
     "We could not determine who sent this case. Receive it from the web portal, or use an SSCC minted on Thamani Dawa."}
  end

  defp reason_details(:batch_completed) do
    {409, "batch_completed", "This batch is already completed."}
  end

  defp reason_details(:bulk_pack_running) do
    {409, "bulk_pack_running",
     "This batch is being packed in groups on the web portal. Wait for it to finish, or stop it there."}
  end

  defp reason_details(:serial_not_available) do
    {422, "serial_not_available", "That serial is damaged or unused and cannot be packed."}
  end

  defp reason_details(:site_not_found),
    do: {422, "site_not_found", "Choose the warehouse the stock leaves from."}

  defp reason_details(:receipt_not_found),
    do: {422, "receipt_not_found", "That receipt couldn't be found."}

  defp reason_details(:invalid_reason),
    do: {422, "invalid_reason", "Choose a reason."}

  defp reason_details(:whole_unit),
    do:
      {422, "whole_unit",
       "This shipper ships whole, so its packs can't be changed. To change them, remove it and scan the packs into a new shipper."}

  defp reason_details(:serial_already_shipped),
    do: {422, "serial_already_shipped", "That pack is already on another shipment."}

  defp reason_details(:parsed_mismatch),
    do:
      {422, "parsed_mismatch",
       "The details sent with this scan don't match the code on the pack. Scan it again."}

  defp reason_details(:missing_gtin),
    do:
      {422, "missing_gtin",
       "That code has no product number (GTIN). Scan the DataMatrix on the pack."}

  defp reason_details(:missing_serial),
    do:
      {422, "missing_serial", "That code has no serial number. Scan the DataMatrix on the pack."}

  defp reason_details(:missing_data_matrix),
    do: {422, "missing_data_matrix", "No code was received. Scan the DataMatrix on the pack."}

  defp reason_details({:unreadable, _reason}),
    do:
      {422, "unreadable",
       "Could not read that code. Scan the full DataMatrix on the pack, not only its serial."}

  defp reason_details({:invalid_scan, :gtin_not_found, _gtin}),
    do: {422, "gtin_not_found", "No product was found for that GTIN."}

  defp reason_details({:invalid_state, _status}),
    do:
      {422, "invalid_state",
       "This can't be changed in its current status. Refresh and try again."}

  defp reason_details(:unit_empty),
    do: {422, "unit_empty", "There's nothing left in stock in this unit."}

  defp reason_details(:pallet_has_no_shippers),
    do: {422, "pallet_has_no_shippers", "This pallet has no shippers to add."}

  defp reason_details(reason) when is_atom(reason) do
    {422, Atom.to_string(reason), "The request could not be completed."}
  end

  defp reason_details(_reason) do
    {422, "validation_failed", "The request could not be completed."}
  end

  defp epcis_reason(:missing_gs1_company_prefix), do: "sync your GS1 company prefixes in settings"
  defp epcis_reason({:biz_location_gln, :missing}), do: "set your site GLN"
  defp epcis_reason({:destination_gln, :missing}), do: "set the destination GLN"
  defp epcis_reason(reason), do: inspect(reason)
end
