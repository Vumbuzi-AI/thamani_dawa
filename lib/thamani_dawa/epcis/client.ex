defmodule ThamaniDawa.Epcis.Client do
  @moduledoc """
  HTTP client for the PPB Track & Trace Hub capture endpoint. One event per
  capture document (ordering is enforced by submission order), `X-API-Key`
  auth, JSON-LD body. The Hub issues separate credentials per partner tier
  (facility vs distributor vs manufacturer), so each submission picks the
  capture path matching the event's `participant_tier`. The API key is
  never a platform-wide default — it is always the calling organization's
  own key (`Organizations.set_epcis_api_key/3`), passed in as
  `api_key_override`. An organization with no key saved for that tier never
  reaches the Hub; `submit/3` returns `{:paused, reason}` instead.
  Responses are classified for the submission worker:

    * `{:accepted, status, body}` — stored by the Hub (2xx)
    * `{:duplicate, status, body}` — 409; the event already made it
    * `{:rejected, status, body}` — hard 400-level reject; never auto-retried
    * `{:retry, reason}` — transient (408/429/5xx/transport); retried with backoff
    * `{:paused, reason}` — missing or refused API key (401/403); sending for
      that tier stops until the key is replaced

  The real HTTP call sits behind the `submit_document/3` callback so tests
  swap it via the `:client` application env.
  """

  alias ThamaniDawa.Epcis.Document

  @callback submit_document(map(), String.t(), String.t() | nil) ::
              {:ok, integer(), map()} | {:error, term()}

  def enabled?, do: Keyword.get(config(), :enabled, false) && config()[:base_url] not in [nil, ""]

  def submit(payload, tier, api_key_override \\ nil)
      when is_map(payload) and is_binary(tier) do
    if blank?(api_key_override) do
      {:paused, "No EPCIS #{tier} API key configured for this organization."}
    else
      document = Document.wrap(payload)
      result = impl().submit_document(document, tier, api_key_override)
      classify_submission(result, tier)
    end
  end

  @doc """
  Checks a tier's API key by posting an empty document, which records
  nothing. The Hub authenticates before it reads the body, so a body
  rejection means the key was accepted.
  """
  def verify_key(tier, api_key) when is_binary(tier) and is_binary(api_key) do
    case impl().submit_document(%{}, tier, api_key) do
      {:ok, status, _body} when status in 200..299 or status in [400, 422] -> :ok
      {:ok, 401, _body} -> {:error, :unauthorized}
      {:ok, 403, _body} -> {:error, :forbidden}
      _other -> {:error, :unavailable}
    end
  end

  defp classify_submission({:ok, status, body}, _tier) when status in 200..299,
    do: {:accepted, status, body}

  defp classify_submission({:ok, 409, body}, _tier), do: {:duplicate, 409, body}

  defp classify_submission({:ok, status, _body}, tier) when status in [401, 403],
    do: {:paused, "PPB refused the #{tier} API key (HTTP #{status})."}

  defp classify_submission({:ok, status, body}, _tier) when status in [408, 429],
    do: {:retry, {:http, status, body}}

  defp classify_submission({:ok, status, body}, _tier) when status in 400..499,
    do: {:rejected, status, body}

  defp classify_submission({:ok, status, body}, _tier), do: {:retry, {:http, status, body}}

  defp classify_submission({:error, reason}, _tier), do: {:retry, reason}

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(value), do: value in [nil, false]

  @behaviour __MODULE__

  @impl true
  def submit_document(document, tier, api_key_override) do
    if blank?(config()[:base_url]),
      do: {:error, :unconfigured},
      else: post_document(document, tier, api_key_override)
  end

  defp post_document(document, tier, api_key_override) do
    creds = credentials(tier)

    request =
      Req.new(
        base_url: Keyword.fetch!(config(), :base_url),
        url: creds.capture_path,
        headers: [
          {"x-api-key", api_key_override},
          {"content-type", "application/ld+json"}
        ],
        body: Jason.encode!(document),
        receive_timeout: 30_000,
        retry: false
      )

    case Req.post(request) do
      {:ok, %Req.Response{status: status, body: body}} -> {:ok, status, normalize_body(body)}
      {:error, exception} -> {:error, exception}
    end
  end

  defp normalize_body(body) when is_map(body), do: body
  defp normalize_body(body) when is_binary(body), do: %{"raw" => body}
  defp normalize_body(body), do: %{"raw" => inspect(body)}

  @doc """
  Capture path for a partner tier. The Hub issues distinct capture paths per
  tier; `"distributor"` falls back to the facility path when a
  distributor-specific one isn't configured, so single-tier deployments keep
  working unchanged. The API key is never resolved here — it is always the
  calling organization's own key, passed straight through as
  `api_key_override`.
  """
  def credentials("distributor") do
    cfg = config()

    %{
      capture_path:
        Keyword.get(cfg, :distributor_capture_path) || Keyword.fetch!(cfg, :capture_path)
    }
  end

  def credentials("manufacturer") do
    cfg = config()

    %{
      capture_path:
        Keyword.get(cfg, :manufacturer_capture_path) || Keyword.fetch!(cfg, :capture_path)
    }
  end

  def credentials(_tier) do
    %{capture_path: Keyword.fetch!(config(), :capture_path)}
  end

  defp impl do
    Keyword.get(config(), :client, __MODULE__)
  end

  defp config do
    Application.get_env(:thamani_dawa, __MODULE__, [])
  end
end
