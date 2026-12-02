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
    # Only interpolate placeholders the message actually uses: options such
    # as an Ecto.Enum cast error's `:type` are tuples with no string form.
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, &interpolate(&1, &2, opts))
    end)
  end

  defp interpolate(placeholder, key, opts) do
    case Enum.find(opts, fn {opt, _value} -> Atom.to_string(opt) == key end) do
      {_opt, value} -> to_string(value)
      nil -> placeholder
    end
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

  # Team and role assignment, as the web's team page reports them.
  defp reason_details(:cannot_edit_self),
    do: {403, "cannot_edit_self", "You cannot edit your own roles."}

  defp reason_details(:cannot_grant_unheld_capability),
    do: {403, "cannot_grant_unheld_capability", "You cannot grant a permission you do not hold."}

  defp reason_details(:last_roles_manager),
    do: {422, "last_roles_manager", "The organization must keep at least one role manager."}

  defp reason_details(:invalid_role), do: {422, "invalid_role", "Select a valid role."}

  defp reason_details(:superadmin_not_assignable),
    do: {422, "invalid_role", "That role cannot be assigned."}

  defp reason_details(:last_active_admin),
    do: {422, "last_active_admin", "Assign another active admin before removing this admin."}

  defp reason_details(:cannot_demote_self),
    do: {422, "cannot_demote_self", "You cannot remove your own admin role."}

  # Receiving a manufacturer consignment, as the web's receiving page reports it.
  defp reason_details(:already_received),
    do: {409, "already_received", "This consignment, or part of it, has already been received."}

  defp reason_details(:expired_stock),
    do: {422, "expired_stock", "This consignment has expired stock, so nothing was received."}

  defp reason_details(:incomplete_contents),
    do:
      {422, "incomplete_contents",
       "A shipper is missing its product, lot, expiry or unit count, so nothing was received."}

  defp reason_details(:lot_conflict),
    do:
      {422, "lot_conflict",
       "A lot in stock has different details from this consignment, so nothing was received."}

  defp reason_details({:epcis, _reason}),
    do:
      {422, "epcis_unbuildable",
       "The receiving event couldn't be created, so nothing was received. Check the GS1 company prefix and site GLNs."}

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

  defp reason_details(:site_id_required),
    do: {422, "site_id_required", "Send the site_id of the site this stock is for."}

  defp reason_details(:invalid_site_id),
    do: {422, "invalid_site_id", "site_id must be a whole number."}

  defp reason_details(:quantity_required),
    do: {422, "quantity_required", "Enter how many units to move (quantity)."}

  defp reason_details(:invalid_quantity),
    do: {422, "invalid_quantity", "quantity must be a whole number."}

  defp reason_details(:invalid_dispatch_quantity),
    do: {422, "invalid_quantity", "quantity must be more than zero."}

  defp reason_details(:already_dispatched),
    do:
      {422, "already_dispatched",
       "This batch is already at a site. Only warehouse stock can be dispatched."}

  defp reason_details(:nothing_to_dispatch),
    do: {422, "insufficient_stock", "This batch has no stock left to move."}

  defp reason_details(:not_draft),
    do: {422, "not_draft", "This can only be changed while it is a draft."}

  defp reason_details(:not_pending),
    do: {422, "not_pending", "Only a pending request can do that."}

  defp reason_details(:not_approvable),
    do: {422, "not_approvable", "Only a draft or pending request can be approved."}

  defp reason_details(:not_requester),
    do: {403, "not_requester", "Only the person who started this can do that."}

  defp reason_details(:no_counted_items),
    do: {422, "no_counted_items", "Count at least one batch before submitting."}

  defp reason_details(:no_items),
    do: {422, "no_items", "Add at least one item first."}

  defp reason_details(:items_not_inspected),
    do: {422, "items_not_inspected", "Every item needs a condition first."}

  defp reason_details(:not_received),
    do: {409, "not_received", "Mark this return received first."}

  defp reason_details(:not_inspected),
    do: {409, "not_inspected", "Finish inspecting this return first."}

  defp reason_details(:shipment_return),
    do:
      {422, "shipment_return",
       "This return is linked to a shipment; only packs from that shipment can be added."}

  defp reason_details(:already_resolved),
    do: {409, "already_resolved", "This discrepancy is already resolved."}

  defp reason_details(:not_expired),
    do: {422, "not_expired", "Only a batch past its expiry date can be written off."}

  defp reason_details(:partial_expiry),
    do: {422, "partial_expiry", "An expiry write-off must take the whole remaining quantity."}

  defp reason_details(:no_supplier),
    do: {422, "no_supplier", "This batch has no supplier recorded, so it cannot be returned."}

  defp reason_details({:stock_changed, _item_id}),
    do: {409, "stock_changed", "Stock moved since this was added. Review the quantities."}

  defp reason_details(:not_authorized), do: {403, "forbidden", "You cannot do that."}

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

  defp reason_details({:source_party_gln, :missing}) do
    {422, "source_party_gln_missing",
     "The other party has no GLN on record, so this can't be reported. Add their GLN first."}
  end

  defp reason_details({:destination_gln, :missing}) do
    {422, "destination_gln_missing", "Set a destination GLN before reporting this action."}
  end

  defp reason_details(:batch_completed) do
    {409, "batch_completed", "This batch is already completed."}
  end

  defp reason_details(:serial_not_available) do
    {422, "serial_not_available", "That serial is damaged or unused and cannot be packed."}
  end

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
