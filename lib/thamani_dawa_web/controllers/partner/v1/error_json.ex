defmodule ThamaniDawaWeb.Partner.V1.ErrorJSON do
  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  def send(conn, reason) do
    {status, code, message, details} = describe(reason)

    conn =
      case reason do
        {:rate_limited, seconds} ->
          put_resp_header(conn, "retry-after", Integer.to_string(seconds))

        :unauthorized ->
          put_resp_header(conn, "www-authenticate", "Bearer")

        _ ->
          conn
      end

    [request_id] = get_resp_header(conn, "x-request-id")

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_status(status)
    |> json(%{error: %{code: code, message: message, request_id: request_id, details: details}})
    |> halt()
  end

  defp describe(:malformed), do: {400, "malformed_input", "Send a valid JSON object.", %{}}

  defp describe(:unauthorized),
    do: {401, "unauthorized", "A valid bearer credential is required.", %{}}

  defp describe(:forbidden),
    do: {403, "forbidden", "The credential lacks the required grant.", %{}}

  defp describe(:not_found), do: {404, "not_found", "Resource not found.", %{}}

  defp describe(:idempotency_key_required),
    do: {400, "idempotency_key_required", "Send one valid Idempotency-Key header.", %{}}

  defp describe(:idempotency_conflict),
    do: {409, "idempotency_conflict", "The key was already used for a different request.", %{}}

  defp describe(:reference_conflict),
    do:
      {409, "reference_conflict",
       "The external reference already identifies a different resource.", %{}}

  defp describe(:too_large),
    do: {413, "request_too_large", "The request exceeds the size limit.", %{}}

  defp describe({:validation, field, message}),
    do:
      {422, "validation_failed", "The request failed validation.", %{fields: %{field => message}}}

  defp describe({:rate_limited, _seconds}),
    do: {429, "rate_limited", "The integration reached its write limit.", %{}}

  defp describe(:state_conflict),
    do: {409, "state_conflict", "The action conflicts with the current shipment state.", %{}}

  defp describe(reason) when reason in [:insufficient_stock, :reservation_missing, :unknown_unit],
    do: {409, "stock_conflict", "Reserved stock is no longer available for this shipment.", %{}}

  defp describe({:invalid, _problems}),
    do: {409, "stock_conflict", "A serialized item is already reserved.", %{}}

  defp describe(:reporting_unbuildable),
    do:
      {422, "reporting_unbuildable", "The configured identifiers cannot produce dispatch events.",
       %{}}
end
