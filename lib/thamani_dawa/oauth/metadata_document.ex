defmodule ThamaniDawa.OAuth.MetadataDocument do
  @moduledoc """
  OAuth Client ID Metadata Documents (CIMD), as in the MCP authorization spec
  (draft, and `draft-ietf-oauth-client-id-metadata-document`): a client uses an
  https URL as its `client_id`, and the URL serves its metadata as JSON.

  `fetch/1` fetches and validates one document:

    * the URL is https, with a path, no fragment, no user info and at most 255
      bytes (the `oauth_clients.client_id` column). Plain http is allowed only
      for loopback hosts, and only when `:allow_loopback` is set (dev);
    * the host must not resolve to a private, loopback or link-local address
      (SSRF), unless it is a loopback host and `:allow_loopback` is set;
    * the request has short timeouts, follows no redirects, retries nothing and
      stops reading after #{5_120} bytes;
    * the document's `client_id` must equal the URL exactly, its `redirect_uris`
      must pass the same rules as dynamic registration, it must be a public
      client (`token_endpoint_auth_method` absent or `none`, no secret), and its
      grant types must be ones this server supports.

  `ThamaniDawa.OAuth` stores the validated client in `oauth_clients` (keyed by
  the URL) and re-fetches it when the stored copy is older than `ttl/0`.
  """

  alias ThamaniDawa.OAuth
  alias ThamaniDawa.Partners.Webhooks

  @max_bytes 5_120
  @max_url 255
  @timeout 5_000
  @ttl 3_600
  @loopback ["localhost", "127.0.0.1", "::1"]

  @doc "Seconds a fetched document is trusted before it is fetched again."
  def ttl, do: config(:ttl, @ttl)

  @doc "True when `client_id` is a URL, so it names a metadata document rather than a registered client."
  def url?(client_id) when is_binary(client_id),
    do: String.starts_with?(client_id, "https://") or String.starts_with?(client_id, "http://")

  def url?(_client_id), do: false

  @doc "Fetches and validates the document at `url`. Returns `{:ok, %{client_name, redirect_uris}}` or `{:error, reason}`."
  @spec fetch(String.t()) :: {:ok, map()} | {:error, String.t()}
  def fetch(url) do
    with {:ok, uri} <- check_url(url),
         :ok <- check_host(uri),
         {:ok, body} <- get(url),
         {:ok, doc} <- decode(body) do
      check_document(doc, url)
    end
  end

  # --- URL ---------------------------------------------------------------------

  defp check_url(url) when byte_size(url) > @max_url,
    do: {:error, "client_id URL is longer than #{@max_url} bytes."}

  defp check_url(url) do
    uri = URI.parse(url)

    cond do
      uri.host in [nil, ""] ->
        {:error, "client_id URL has no host."}

      uri.fragment != nil ->
        {:error, "client_id URL must not have a fragment."}

      uri.userinfo != nil ->
        {:error, "client_id URL must not have user info."}

      uri.path in [nil, "", "/"] ->
        {:error, "client_id URL must have a path."}

      String.contains?(uri.path, ["/./", "/../"]) ->
        {:error, "client_id URL must not have dot segments."}

      uri.scheme == "https" ->
        {:ok, uri}

      uri.scheme == "http" and loopback?(uri) ->
        {:ok, uri}

      true ->
        {:error, "client_id URL must be https."}
    end
  end

  defp loopback?(%URI{host: host}), do: config(:allow_loopback, false) and host in @loopback

  defp check_host(%URI{host: host} = uri) do
    cond do
      loopback?(uri) -> :ok
      Webhooks.private_host?(host) -> {:error, "client_id URL must be on a public host."}
      true -> :ok
    end
  end

  # --- fetch -------------------------------------------------------------------

  defp get(url) do
    options =
      [
        url: url,
        headers: [{"accept", "application/json"}, {"user-agent", "ThamaniDawa-OAuth/1"}],
        receive_timeout: @timeout,
        connect_options: [timeout: @timeout],
        pool_timeout: @timeout,
        retry: false,
        redirect: false,
        decode_body: false,
        into: &capped/2
      ] ++ config(:req_options, [])

    case Req.get(options) do
      {:ok, %Req.Response{status: 200} = resp} ->
        if Req.Response.get_private(resp, :too_large),
          do: {:error, "client metadata document is larger than #{@max_bytes} bytes."},
          else:
            {:ok,
             IO.iodata_to_binary(resp |> Req.Response.get_private(:chunks, []) |> Enum.reverse())}

      {:ok, %Req.Response{status: status}} ->
        {:error, "client metadata document returned HTTP #{status}."}

      {:error, _exception} ->
        {:error, "client metadata document could not be fetched."}
    end
  end

  # Collects the body and stops once it passes the size cap.
  defp capped({:data, data}, {req, resp}) do
    chunks = [data | Req.Response.get_private(resp, :chunks, [])]
    size = Req.Response.get_private(resp, :size, 0) + byte_size(data)

    resp =
      resp |> Req.Response.put_private(:chunks, chunks) |> Req.Response.put_private(:size, size)

    if size > @max_bytes,
      do: {:halt, {req, Req.Response.put_private(resp, :too_large, true)}},
      else: {:cont, {req, resp}}
  end

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, %{} = doc} -> {:ok, doc}
      _ -> {:error, "client metadata document is not a JSON object."}
    end
  end

  # --- document ----------------------------------------------------------------

  defp check_document(doc, url) do
    uris = doc["redirect_uris"]
    method = doc["token_endpoint_auth_method"]
    grant_types = doc["grant_types"] || ["authorization_code"]
    name = doc["client_name"]

    cond do
      doc["client_id"] != url ->
        {:error, "client metadata document's client_id does not match its URL."}

      not (is_list(uris) and uris != [] and length(uris) <= 10 and
               Enum.all?(uris, &OAuth.valid_redirect_uri?/1)) ->
        {:error,
         "client metadata document must list 1 to 10 redirect_uris, each https or http on a loopback host."}

      method not in [nil, "none"] or Map.has_key?(doc, "client_secret") ->
        {:error,
         "client metadata document must describe a public client (token_endpoint_auth_method none)."}

      not (is_list(grant_types) and
               Enum.all?(grant_types, &(&1 in ["authorization_code", "refresh_token"]))) ->
        {:error, "client metadata document asks for an unsupported grant type."}

      not (is_nil(name) or (is_binary(name) and byte_size(name) <= 200)) ->
        {:error, "client metadata document's client_name must be at most 200 bytes."}

      true ->
        {:ok, %{client_name: name, redirect_uris: uris}}
    end
  end

  defp config(key, default),
    do: :thamani_dawa |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
end
