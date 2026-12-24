defmodule ThamaniDawa.GS1.MemberApi do
  require Logger

  @moduledoc """
  Client for the GS1 Kenya member API (`/activate`, plus the sibling
  `/HBS/products` endpoint on the same host).

  Standalone SSCC numbers are minted by `POST /create_sscc`; shipper SSCCs
  around already-issued primary serials are minted by `POST /create_shipper_sscc`,
  and pallet SSCCs around those shippers by `POST /create_pallet_sscc`.
  The serials inside a case
  are read with `POST /get_sscc_contents`. Both calls use the sandbox
  contract as-is: the API chooses the SSCC, and contents returns every
  serial that member account has already issued for each GTIN and batch
  listed on the case. `GET /HBS/products` lists every GTIN registered to
  the member account — unlike every other call here, it isn't under
  `/activate`, so it's requested against the base URL's host directly.
  `POST /get_company_prefixes` and `POST /list_glns` read the member's
  company prefixes and GLNs, used during signup.

  The base URL comes from the environment; the bearer token never does —
  every call must pass the calling organization's own token as `:api_token`
  (`ThamaniDawa.Organizations.gs1_api_key/1`). A call with no token returns
  `{:error, :unconfigured}` rather than silently using any platform-wide
  default.

    * `GS1_MEMBER_API_BASE_URL` — origin plus `/activate`, no trailing slash

  `create_sscc` is not retried. A timeout can mean the SSCC was minted
  even though this process did not see it, and a second call would mint
  another one.
  """

  @callback post_create_sscc(map()) :: {:ok, String.t()} | {:error, term()}
  @callback post_create_shipper_sscc(map()) :: {:ok, String.t()} | {:error, term()}
  @callback post_unpack_shipper_sscc(map()) :: {:ok, map()} | {:error, term()}
  @callback post_create_pallet_sscc(map()) :: {:ok, String.t()} | {:error, term()}
  @callback post_sscc_contents(String.t()) :: {:ok, map()} | {:error, term()}
  @callback post_pallet_shippers(String.t()) :: {:ok, map()} | {:error, term()}
  @callback post_list_pallet_ssccs(map()) :: {:ok, map()} | {:error, term()}
  @callback post_create_serials(map()) :: {:ok, map()} | {:error, term()}
  @callback post_list_products(map()) :: {:ok, [map()]} | {:error, term()}
  @callback post_get_company_profile(map()) :: {:ok, map()} | {:error, term()}
  @callback post_get_company_prefixes(map()) :: {:ok, [String.t()]} | {:error, term()}
  @callback post_list_glns(map()) :: {:ok, [map()]} | {:error, term()}
  @callback post_search_glns(map()) :: {:ok, [map()]} | {:error, term()}
  @callback post_lookup_gcp(map()) :: {:ok, map()} | {:error, term()}
  @callback post_register_contract_location(map()) :: {:ok, map()} | {:error, term()}
  @callback post_barcode_batches(String.t()) :: {:ok, [map()]} | {:error, term()}
  @callback post_batch_serials(String.t(), String.t()) :: {:ok, [map()]} | {:error, term()}
  @callback post_batch_serial_page(String.t(), String.t(), map()) ::
              {:ok, map()} | {:error, term()}
  @callback post_unpacked_serials(String.t(), String.t() | nil) ::
              {:ok, [map()]} | {:error, term()}
  @callback post_mobile_users(String.t(), map()) :: {:ok, map()} | {:error, term()}

  @callback post_serialisation_balance(map()) :: {:ok, map()} | {:error, term()}
  @callback post_charge_track_and_trace(map()) :: {:ok, map()} | {:error, term()}
  @callback post_token_usage(map()) :: {:ok, map()} | {:error, term()}
  @callback post_upload_gtins(map()) :: {:ok, map()} | {:error, term()}
  @callback post_upload_batches(map()) :: {:ok, map()} | {:error, term()}
  @callback post_upload_serials(map()) :: {:ok, map()} | {:error, term()}
  @callback post_upload_sscc(map()) :: {:ok, map()} | {:error, term()}

  @mobile_user_actions ~w(list create update resend_pin set_active)

  @doc """
  Mints an SSCC. `params` is the member-API body: `batch_info` and `address`
  are required by the API.
  """
  def create_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_create_sscc, [params], opts)
  end

  @doc "Mints a shipper SSCC around previously issued primary serials."
  def create_shipper_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_create_shipper_sscc, [params], with_idempotency_key(opts, "shipper", params))
  end

  @doc """
  Aggregates shipper SSCCs (`%{"ssccs" => [...]}`) onto a new pallet SSCC on
  the GS1 side, so GS1 Kenya records which shippers are on the pallet. Every
  SSCC must be a shipper GS1 issued to this member and not yet on a pallet.
  Not retried, like `create_sscc`.

  When GS1 answers that the shippers are already on a pallet, the pallet
  holding exactly those shippers is looked up and returned instead, so a
  pallet GS1 minted on an earlier attempt that was never saved locally is
  adopted rather than left stuck.
  """
  def create_pallet_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    case dispatch(:post_create_pallet_sscc, [params], opts) do
      {:error, {:invalid, message}} = error when is_binary(message) ->
        if already_on_pallet?(message),
          do: adopt_existing_pallet(params, opts, error),
          else: error

      result ->
        result
    end
  end

  @adopt_max_pages 10
  @adopt_per_page 100

  defp already_on_pallet?(message),
    do: String.contains?(String.downcase(message), "already on a pallet")

  defp adopt_existing_pallet(%{"ssccs" => [_ | _] = ssccs}, opts, error) do
    wanted = MapSet.new(ssccs)

    Enum.reduce_while(1..@adopt_max_pages, error, fn page, acc ->
      case dispatch(
             :post_list_pallet_ssccs,
             [%{"page" => page, "per_page" => @adopt_per_page}],
             opts
           ) do
        {:ok, %{"pallets" => pallets} = body} when is_list(pallets) ->
          case Enum.find(pallets, &(MapSet.new(&1["shipper_ssccs"] || []) == wanted)) do
            %{"sscc" => sscc} when is_binary(sscc) -> {:halt, {:ok, sscc}}
            nil -> if last_page?(body, page), do: {:halt, acc}, else: {:cont, acc}
          end

        _other ->
          {:halt, acc}
      end
    end)
  end

  defp adopt_existing_pallet(_params, _opts, error), do: error

  defp last_page?(%{"total_pages" => total}, page) when is_integer(total), do: page >= total
  defp last_page?(%{"pallets" => pallets}, _page), do: length(pallets) < @adopt_per_page

  @doc "The member's pallet SSCCs, newest first, each with its shipper SSCCs."
  def list_pallet_ssccs(params \\ %{}, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_list_pallet_ssccs, [params], opts)
  end

  @doc "The shipper SSCCs GS1 Kenya holds on pallet `sscc`. Only the pallet's owner can read it."
  def pallet_shippers(sscc, opts \\ []) when is_binary(sscc) and is_list(opts) do
    dispatch(:post_pallet_shippers, [sscc], opts)
  end

  @doc "Products, batches, and serials packed in `sscc`."
  def sscc_contents(sscc, opts \\ []) when is_binary(sscc) and is_list(opts) do
    dispatch(:post_sscc_contents, [sscc], opts)
  end

  @doc """
  Generates serialised DataMatrix codes for a GTIN/batch. `params` mirrors
  the member-API body: `barcode`, `batch`, `production`, `expiry`,
  `trade_item_qty`, `shipper_qty`, `from`, and `to` are required.
  """
  def create_serials(params, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_create_serials, [params], with_idempotency_key(opts, "serials", params))
  end

  @doc """
  The `Idempotency-Key` GS1 uses to replay a create instead of issuing new
  codes. Derived from the request body, so a retry of the same request
  always carries the same key. A caller-supplied `:idempotency_key` wins.
  """
  def idempotency_key(kind, params) when is_map(params) do
    digest =
      params
      |> :erlang.term_to_binary([:deterministic])
      |> then(&:crypto.hash(:sha256, &1))
      |> Base.encode16(case: :lower)

    "td-#{kind}-#{digest}"
  end

  defp with_idempotency_key(opts, kind, params) do
    if Keyword.get(config(), :idempotency, true),
      do: Keyword.put_new_lazy(opts, :idempotency_key, fn -> idempotency_key(kind, params) end),
      else: opts
  end

  @doc """
  Lists the GTINs registered to this member account, via
  `GET /HBS/products` — a sibling endpoint of the host the configured
  `/activate` base URL points at, not an `/activate` path itself.
  """
  def list_products(params \\ %{}, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_list_products, [params], opts)
  end

  @doc """
  Reads the company prefixes, member ID, company name and registered sector
  behind `opts[:api_token]`, via `POST /get_company_prefixes`. Older GS1
  deployments may omit the member identity fields.
  """
  def get_company_profile(opts \\ []) when is_list(opts) do
    dispatch(:post_get_company_profile, [%{}], opts)
  end

  @doc "Lists the company prefixes registered to the member behind `opts[:api_token]`."
  def get_company_prefixes(opts \\ []) when is_list(opts) do
    dispatch(:post_get_company_prefixes, [%{}], opts)
  end

  @doc """
  The member account's current serialisation balance, via
  `POST /get_serialisation_balance`. Read-only: plans and purchases are
  managed on the GS1 Kenya portal. `available` nil means not capped.
  """
  def serialisation_balance(opts \\ []) when is_list(opts) do
    dispatch(:post_serialisation_balance, [%{}], opts)
  end

  @doc """
  Charges Track & Trace reporting for `units` (EPC URNs or other unit
  identifiers) to the member's GS1 tokens, via
  `POST /charge_track_and_trace`. GS1 charges each unit once per kind of
  site, so sending units that were already charged costs nothing.

  `site` is `%{site_role: "manufacturer" | "distributor", site_gln:,
  site_name:, serialised_by_gs1:}`.
  """
  def charge_track_and_trace(units, site, opts \\ [])
      when is_list(units) and is_map(site) and is_list(opts) do
    params =
      site
      |> Map.take([:site_role, :site_gln, :site_name, :serialised_by_gs1])
      |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
      |> Map.put("units", units)
      |> Map.put("client", "thamani_dawa")

    dispatch(:post_charge_track_and_trace, [params], with_idempotency_key(opts, "tnt", params))
  end

  @doc """
  How the member's GS1 tokens were used this year, via `POST
  /get_token_usage`: by service, kind of site, site and month (KES, VAT
  excluded), with the balance.
  """
  def token_usage(opts \\ []) when is_list(opts) do
    dispatch(:post_token_usage, [%{}], opts)
  end

  @doc "Records existing GTINs in GS1 Data Upload; it does not allocate identifiers."
  def upload_gtins(gtins, opts \\ []) when is_list(gtins) and is_list(opts),
    do: dispatch(:post_upload_gtins, [%{"gtins" => gtins}], opts)

  @doc "Records existing batches for a GTIN in GS1 Data Upload."
  def upload_batches(gtin, batches, opts \\ [])
      when is_binary(gtin) and is_list(batches) and is_list(opts),
      do: dispatch(:post_upload_batches, [%{"gtin" => gtin, "batches" => batches}], opts)

  @doc "Records existing serials for a GTIN and batch, optionally in an uploaded SSCC."
  def upload_serials(gtin, batch, serials, sscc \\ nil, opts \\ [])
      when is_binary(gtin) and is_binary(batch) and is_list(serials) and is_list(opts) do
    params = %{"gtin" => gtin, "batch" => batch, "serials" => serials}
    params = if is_binary(sscc) and sscc != "", do: Map.put(params, "sscc", sscc), else: params
    dispatch(:post_upload_serials, [params], opts)
  end

  @doc "Records an existing shipper SSCC and its contents in GS1 Data Upload."
  def upload_sscc(params, opts \\ []) when is_map(params) and is_list(opts),
    do: dispatch(:post_upload_sscc, [params], opts)

  @doc """
  Lists the GLNs registered to the member account behind
  `opts[:api_token]`, via `POST /list_glns`.
  """
  def list_glns(opts \\ []) when is_list(opts) do
    dispatch(:post_list_glns, [%{"per_page" => 500, "page" => 1}], opts)
  end

  @doc "Searches the GS1 directory for GLNs available to the supplied API token."
  def search_glns(query, opts \\ []) when is_binary(query) and is_list(opts) do
    dispatch(:post_search_glns, [%{"query" => query, "per_page" => 25, "page" => 1}], opts)
  end

  @doc "Registers an exact verified contract-manufacturing ship-from GLN under this API token's member."
  def register_contract_location(params, opts \\ []) when is_map(params),
    do: dispatch(:post_register_contract_location, [params], opts)

  @doc "Checks a GCP locally first through GS1 Kenya, with a Verified by GS1 fallback."
  def lookup_gcp(prefix, opts \\ []) when is_binary(prefix),
    do: dispatch(:post_lookup_gcp, [%{"gcp" => prefix}], opts)

  @doc "Lists known GLNs for an exact GCP through GS1 Kenya's local-first directory."
  def glns_for_prefix(prefix, opts \\ []) when is_binary(prefix) do
    with {:ok, %{"glns" => rows}} <- lookup_gcp(prefix, opts) do
      {:ok, prefix_glns(rows, prefix)}
    end
  end

  @doc false
  def prefix_glns(rows, prefix) do
    rows
    |> Enum.filter(fn row ->
      gln = Map.get(row, "gln")

      is_binary(gln) and Regex.match?(~r/\A[0-9]{13}\z/, gln) and
        String.starts_with?(gln, prefix)
    end)
    |> Enum.uniq_by(& &1["gln"])
  end

  @doc """
  Every batch row GS1 has recorded for a GTIN, via
  `POST /getbarcode_batches`. One row per batch carrying `batch`,
  `production`, `expiry` and `serial_count`; use `batch_serials/3` for the
  serials themselves.
  """
  def barcode_batches(gtin, opts \\ []) when is_binary(gtin) and is_list(opts) do
    dispatch(:post_barcode_batches, [gtin], opts)
  end

  @doc """
  Every serial GS1 has issued for a GTIN + batch, via
  `POST /get_batch_serials`. Each result carries `serial`, `payload`,
  `human_readable`, and `image`.
  """
  def batch_serials(gtin, batch, opts \\ [])
      when is_binary(gtin) and is_binary(batch) and is_list(opts) do
    dispatch(:post_batch_serials, [gtin, batch], opts)
  end

  @doc """
  One page of a batch's serials via `POST /get_batch_serials` with paging.
  `query` takes `"page"`, `"per_page"`, `"search"` and `"exclude_serials"`.
  Returns `%{results:, page:, per_page:, total:, total_pages:}`, serials
  ordered by serial.
  """
  def batch_serial_page(gtin, batch, query, opts \\ [])
      when is_binary(gtin) and is_binary(batch) and is_map(query) and is_list(opts) do
    dispatch(:post_batch_serial_page, [gtin, batch, query], opts)
  end

  @doc """
  Primary serials for a GTIN (optionally one batch) not yet packed into a
  shipper, via `POST /list_unpacked_serials` — the candidates for
  `create_shipper_sscc/2`. Each carries `serial`, `batch`, `production`,
  `expiry`.
  """
  def unpacked_serials(gtin, batch \\ nil, opts \\ []) when is_binary(gtin) and is_list(opts) do
    dispatch(:post_unpacked_serials, [gtin, batch], opts)
  end

  @doc """
  Healthcare mobile users on the member account, via
  `POST /list_healthcare_mobile_users`. Each is the API's JSON map: `id`
  (a UUID), `name`, `username`, `email`, `phone`, `active`, `role`
  (`"distribution"`/`"manufacturing"`), `access_scope`
  (`"full"`/`"aggregation_only"`), `last_login_at`.
  """
  def list_mobile_users(opts \\ []) when is_list(opts) do
    with {:ok, body} <- dispatch(:post_mobile_users, ["list", %{}], opts) do
      {:ok, List.wrap(body["mobile_users"])}
    end
  end

  @doc "Creates a mobile user; GS1 generates and emails the PIN."
  def create_mobile_user(params, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(:post_mobile_users, ["create", params], opts)
  end

  def update_mobile_user(id, params, opts \\ [])
      when is_binary(id) and is_map(params) and is_list(opts) do
    dispatch(:post_mobile_users, ["update", Map.put(params, "id", id)], opts)
  end

  @doc "Generates a new PIN, emails it, and signs the user out everywhere."
  def resend_mobile_user_pin(id, opts \\ []) when is_binary(id) and is_list(opts) do
    dispatch(:post_mobile_users, ["resend_pin", %{"id" => id}], opts)
  end

  def set_mobile_user_active(id, active, opts \\ [])
      when is_binary(id) and is_boolean(active) and is_list(opts) do
    dispatch(:post_mobile_users, ["set_active", %{"id" => id, "active" => active}], opts)
  end

  def post_mobile_users(action, params, opts \\ []) when action in @mobile_user_actions do
    params
    |> post(mobile_users_path(action), opts)
    |> decode_mobile_users_response()
  end

  defp mobile_users_path("list"), do: "/list_healthcare_mobile_users"
  defp mobile_users_path("create"), do: "/create_healthcare_mobile_user"
  defp mobile_users_path("update"), do: "/update_healthcare_mobile_user"
  defp mobile_users_path("resend_pin"), do: "/resend_healthcare_mobile_user_pin"
  defp mobile_users_path("set_active"), do: "/set_healthcare_mobile_user_active"

  @doc false
  def decode_mobile_users_response({:ok, status, body}) when status in 200..299,
    do: {:ok, body}

  def decode_mobile_users_response({:ok, 422, %{"errors" => errors}}) when is_map(errors),
    do: {:error, {:validation, errors}}

  def decode_mobile_users_response({:ok, 404, _body}), do: {:error, :not_found}

  # A 403 with a message means the key is valid but the member isn't a
  # healthcare account; without one it's an auth failure.
  def decode_mobile_users_response({:ok, 403, %{"result" => message}})
      when is_binary(message),
      do: {:error, {:invalid, message}}

  def decode_mobile_users_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, :unauthorized}

  def decode_mobile_users_response({:ok, status, %{"result" => message}})
      when status in 400..499 and is_binary(message),
      do: {:error, {:invalid, message}}

  def decode_mobile_users_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_mobile_users_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_mobile_users_response({:error, _reason}), do: {:error, :unavailable}

  def post_unpacked_serials(gtin, batch, opts \\ []) when is_binary(gtin) and is_list(opts) do
    %{"barcode" => gtin, "limit" => 1_000}
    |> then(&if(is_binary(batch) and batch != "", do: Map.put(&1, "batch", batch), else: &1))
    |> post("/list_unpacked_serials", opts)
    |> decode_unpacked_serials_response()
  end

  def post_barcode_batches(gtin, opts \\ []) when is_binary(gtin) and is_list(opts) do
    %{"barcode" => gtin}
    |> post("/getbarcode_batches", opts)
    |> decode_barcode_batches_response()
  end

  def post_batch_serials(gtin, batch, opts \\ [])
      when is_binary(gtin) and is_binary(batch) and is_list(opts) do
    # A whole batch can hold tens of thousands of serials, so allow longer
    # than the default.
    opts = Keyword.put_new(opts, :receive_timeout, 120_000)

    %{"barcode" => gtin, "batch" => batch}
    |> post("/get_batch_serials", opts)
    |> decode_batch_serials_response()
  end

  def post_batch_serial_page(gtin, batch, query, opts \\ [])
      when is_binary(gtin) and is_binary(batch) and is_map(query) and is_list(opts) do
    # Sending the batch's packed serials to exclude can be a large body.
    opts = Keyword.put_new(opts, :receive_timeout, 60_000)

    query
    |> Map.merge(%{"barcode" => gtin, "batch" => batch})
    |> post("/get_batch_serials", opts)
    |> decode_batch_serial_page_response()
  end

  def post_create_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    result = post(params, "/create_sscc", opts)

    if opts[:partner_allocation],
      do: decode_partner_allocation(result),
      else: decode_create_response(result)
  end

  defp decode_partner_allocation({:ok, 429, _body}), do: {:error, {:throttled, 60}}

  defp decode_partner_allocation({:ok, status, _body}) when status in [400, 402, 404, 422],
    do: {:error, {:rejected, status}}

  defp decode_partner_allocation(result), do: decode_create_response(result)

  def post_create_shipper_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    opts = create_opts(params, opts)

    params
    |> post("/create_shipper_sscc", opts)
    |> decode_create_response()
  end

  @doc """
  Moves all or some serials from an existing shipper into a newly minted
  shipper SSCC (`POST /unpack_shipper_sscc`). Returns the create-shipper
  body plus `source_sscc` and `source_remaining_count`.
  """
  def unpack_shipper_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    dispatch(
      :post_unpack_shipper_sscc,
      [params],
      with_idempotency_key(opts, "unpack-shipper", params)
    )
  end

  def post_unpack_shipper_sscc(params, opts \\ []) do
    params
    |> post("/unpack_shipper_sscc", opts)
    |> decode_unpack_response()
  end

  def post_create_pallet_sscc(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/create_pallet_sscc", opts)
    |> decode_create_response()
  end

  def post_list_pallet_ssccs(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/list_pallet_ssccs", opts)
    |> decode_contents_response()
  end

  def post_sscc_contents(sscc, opts \\ []) when is_binary(sscc) and is_list(opts) do
    %{"sscc" => sscc}
    |> post("/get_sscc_contents", opts)
    |> decode_contents_response()
  end

  def post_pallet_shippers(sscc, opts \\ []) when is_binary(sscc) and is_list(opts) do
    %{"sscc" => sscc}
    |> post("/get_pallet_shippers", opts)
    |> decode_contents_response()
  end

  def post_create_serials(params, opts \\ []) when is_map(params) and is_list(opts) do
    opts = create_opts(params, opts)

    params
    |> post("/create_serialised_datamatrix", opts)
    |> decode_serials_response()
  end

  def post_list_products(_params, opts \\ []) when is_list(opts) do
    opts
    |> get("/HBS/products")
    |> decode_products_response()
  end

  def post_get_company_profile(params, opts \\ []) do
    case post(params, "/get_company_prefixes", opts) do
      {:ok, status, %{"company_prefixes" => prefixes} = body}
      when status in 200..299 and is_list(prefixes) ->
        {:ok, body}

      response ->
        case decode_prefixes_response(response) do
          {:error, reason} -> {:error, reason}
          _ -> {:error, :unavailable}
        end
    end
  end

  def post_get_company_prefixes(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/get_company_prefixes", opts)
    |> decode_prefixes_response()
  end

  def post_charge_track_and_trace(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/charge_track_and_trace", opts)
    |> decode_tnt_charge_response()
  end

  def post_token_usage(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/get_token_usage", opts)
    |> decode_token_usage_response()
  end

  @doc false
  def decode_tnt_charge_response({:ok, status, %{"charged_units" => charged} = body})
      when status in 200..299 do
    {:ok,
     %{
       charged_units: charged,
       already_charged_units: body["already_charged_units"] || 0,
       amount_kes: body["amount_kes"] || 0
     }}
  end

  def decode_tnt_charge_response({:ok, 402, body}),
    do: {:error, {:billing, (is_map(body) && body["result"]) || "Not enough tokens"}}

  def decode_tnt_charge_response({:ok, status, body}) when status in [401, 403],
    do: {:error, auth_error(status, body)}

  def decode_tnt_charge_response({:ok, 422, body}), do: {:error, {:invalid, body}}
  def decode_tnt_charge_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_tnt_charge_response(_response), do: {:error, :unavailable}

  @doc false
  def decode_token_usage_response({:ok, status, %{"usage" => usage} = body})
      when status in 200..299 and is_map(usage) do
    {:ok, %{usage: usage, balance: body["balance"]}}
  end

  def decode_token_usage_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_token_usage_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_token_usage_response(_response), do: {:error, :unavailable}

  def post_serialisation_balance(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/get_serialisation_balance", opts)
    |> decode_balance_response()
  end

  def post_upload_gtins(params, opts \\ []),
    do: params |> post("/upload_gtins", opts) |> decode_data_upload_response()

  def post_upload_batches(params, opts \\ []),
    do: params |> post("/upload_batches", opts) |> decode_data_upload_response()

  def post_upload_serials(params, opts \\ []),
    do: params |> post("/upload_serials", opts) |> decode_data_upload_response()

  def post_upload_sscc(params, opts \\ []),
    do: params |> post("/upload_sscc", opts) |> decode_data_upload_response()

  def post_list_glns(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/list_glns", opts)
    |> decode_glns_response()
  end

  def post_search_glns(params, opts \\ []) when is_map(params) and is_list(opts) do
    params
    |> post("/search_glns", opts)
    |> decode_glns_response()
  end

  def post_lookup_gcp(params, opts \\ []) do
    params |> post("/lookup_gcp", opts) |> decode_gcp_response(params["gcp"])
  end

  @doc false
  def decode_gcp_response(
        {:ok, status,
         %{
           "result" => "success",
           "gcp" => prefix,
           "verification_status" => state,
           "valid" => valid,
           "glns" => glns,
           "glns_complete" => complete
         } = body},
        prefix
      )
      when status in 200..299 and state in ["verified", "inactive", "not_found"] and
             is_list(glns) and is_boolean(complete) and
             ((state == "verified" and valid == true) or
                (state in ["inactive", "not_found"] and valid == false)),
      do: if(Enum.all?(glns, &is_map/1), do: {:ok, body}, else: {:error, :unavailable})

  def decode_gcp_response({:ok, status, body}, _prefix) when status in [401, 403],
    do: {:error, auth_error(status, body)}

  def decode_gcp_response({:ok, 502, _body}, _prefix),
    do: {:error, :registry_unauthorized}

  def decode_gcp_response({:ok, 409, _body}, _prefix), do: {:error, :multiple_owners}
  def decode_gcp_response({:error, :unconfigured}, _prefix), do: {:error, :unconfigured}

  def decode_gcp_response(response, prefix) do
    Logger.warning("GS1 lookup_gcp gave an unexpected response",
      gcp: prefix,
      response: inspect(response, limit: 20, printable_limit: 500)
    )

    {:error, :unavailable}
  end

  def post_register_contract_location(params, opts \\ []) do
    case post(params, "/register_contract_location", opts) do
      {:ok, status,
       %{"result" => "success", "contract_location" => %{"active" => true} = location}}
      when status in 200..299 ->
        {:ok, location}

      response ->
        case decode_data_upload_response(response) do
          {:ok, _body} -> {:error, :unavailable}
          error -> error
        end
    end
  end

  # The test stub implements the callbacks at arity 1. The live client
  # carries the organization's token through to the request.
  defp dispatch(fun, args, opts) do
    case impl() do
      __MODULE__ -> apply(__MODULE__, fun, args ++ [opts])
      client -> apply(client, fun, args)
    end
  end

  @unregistered_origin "GS1 has not registered this ship-from GLN under your account. " <>
                         "If it is a contract manufacturing site, open it in Sites and choose Register with GS1."

  @doc false
  def decode_create_response({:ok, status, body}) when status in 200..299 do
    extract_sscc(body)
  end

  def decode_create_response({:ok, status, body}) when status in [401, 403],
    do: {:error, auth_error(status, body)}

  # GS1 refuses a ship-from GLN that is not under the account, or not
  # registered under it as a contract manufacturing location.
  def decode_create_response({:ok, 404, %{"result" => "from.gln not found" <> _rest}}),
    do: {:error, {:invalid, @unregistered_origin}}

  # 400 bad request; 402 plan/allocation exhausted; 404 GLN not found;
  # 422 serials missing. (GS1 repacks serials already in a shipper and
  # accepts mixed GTIN/batch shippers, flagged by `mixed_contents`.)
  def decode_create_response({:ok, status, %{"result" => message}})
      when status in [400, 402, 404, 422] and is_binary(message),
      do: {:error, {:invalid, message}}

  def decode_create_response({:ok, 400, _body}),
    do: {:error, {:invalid, "GS1 rejected the SSCC request"}}

  def decode_create_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_create_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_create_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_unpack_response({:ok, status, body}) when status in 200..299 do
    decode_unpack_body(body)
  end

  def decode_unpack_response({:ok, status, body}) when status in [401, 403],
    do: {:error, auth_error(status, body)}

  def decode_unpack_response({:ok, status, %{"result" => message}})
      when status in [400, 402, 404, 422] and is_binary(message),
      do: {:error, {:invalid, message}}

  def decode_unpack_response({:ok, 404, _body}), do: {:error, :not_found}

  def decode_unpack_response({:ok, 400, _body}),
    do: {:error, {:invalid, "GS1 rejected the unpack request"}}

  def decode_unpack_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_unpack_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_unpack_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_contents_response({:ok, status, body}) when status in 200..299, do: {:ok, body}
  def decode_contents_response({:ok, 404, _body}), do: {:error, :not_found}

  def decode_contents_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_contents_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_contents_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_contents_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_serials_response({:ok, status, body}) when status in 200..299, do: {:ok, body}

  def decode_serials_response({:ok, 404, %{"result" => "from.gln not found" <> _rest}}),
    do: {:error, {:invalid, @unregistered_origin}}

  def decode_serials_response({:ok, 404, _body}), do: {:error, :not_found}

  def decode_serials_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_serials_response({:ok, 400, %{"result" => message}}) when is_binary(message),
    do: {:error, {:invalid, message}}

  def decode_serials_response({:ok, 400, _body}),
    do: {:error, {:invalid, "GS1 rejected the serialisation request"}}

  def decode_serials_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_serials_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_serials_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_products_response({:ok, status, %{"products" => products}})
      when status in 200..299 and is_list(products) do
    {:ok, Enum.map(products, &normalize_product/1)}
  end

  def decode_products_response({:ok, status, _body}) when status in 200..299,
    do: {:ok, []}

  def decode_products_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_products_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_products_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_products_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_unpacked_serials_response({:ok, status, %{"serials" => serials}})
      when status in 200..299 and is_list(serials),
      do: {:ok, Enum.filter(serials, &is_map/1)}

  def decode_unpacked_serials_response({:ok, status, _body}) when status in 200..299,
    do: {:ok, []}

  def decode_unpacked_serials_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_unpacked_serials_response({:ok, 400, %{"result" => message}})
      when is_binary(message),
      do: {:error, {:invalid, message}}

  def decode_unpacked_serials_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_unpacked_serials_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_unpacked_serials_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_barcode_batches_response({:ok, status, %{"product" => %{"batches" => batches}}})
      when status in 200..299 and is_list(batches),
      do: {:ok, Enum.filter(batches, &is_map/1)}

  def decode_barcode_batches_response({:ok, status, _body}) when status in 200..299,
    do: {:ok, []}

  # GS1 answers 404 when the GTIN has no record yet: no batches.
  def decode_barcode_batches_response({:ok, 404, _body}), do: {:ok, []}

  def decode_barcode_batches_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_barcode_batches_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_barcode_batches_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_barcode_batches_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_batch_serial_page_response({:ok, status, %{"results" => results} = body})
      when status in 200..299 and is_list(results) do
    {:ok,
     %{
       results: Enum.filter(results, &is_map/1),
       page: body["page"] || 1,
       per_page: body["per_page"] || length(results),
       total: body["total"] || length(results),
       total_pages: body["total_pages"] || 1
     }}
  end

  # GS1 answers 404 when the batch carries no serials yet.
  def decode_batch_serial_page_response({:ok, 404, _body}),
    do: {:ok, %{results: [], page: 1, per_page: 0, total: 0, total_pages: 1}}

  def decode_batch_serial_page_response(other) do
    case decode_batch_serials_response(other) do
      {:ok, _results} ->
        {:error, {:unavailable, describe_response(other)}}

      {:error, :unavailable} ->
        {:error, {:unavailable, describe_response(other)}}

      error ->
        error
    end
  end

  # Enough of an unexpected answer to tell a GS1 error from a network one.
  defp describe_response({:ok, status, body}),
    do: "HTTP #{status}: #{body |> inspect() |> String.slice(0, 300)}"

  defp describe_response({:error, reason}), do: inspect(reason)

  @doc false
  def decode_batch_serials_response({:ok, status, %{"results" => results}})
      when status in 200..299 and is_list(results),
      do: {:ok, Enum.filter(results, &is_map/1)}

  def decode_batch_serials_response({:ok, status, _body}) when status in 200..299,
    do: {:ok, []}

  # GS1 answers 404 when the batch carries no serials yet.
  def decode_batch_serials_response({:ok, 404, _body}), do: {:ok, []}

  def decode_batch_serials_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_batch_serials_response({:ok, 400, %{"result" => message}}) when is_binary(message),
    do: {:error, {:invalid, message}}

  def decode_batch_serials_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_batch_serials_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_batch_serials_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_prefixes_response({:ok, status, %{"company_prefixes" => prefixes}})
      when status in 200..299 and is_list(prefixes) do
    {:ok, prefixes}
  end

  def decode_prefixes_response({:ok, status, _body}) when status in 200..299, do: {:ok, []}

  def decode_prefixes_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_prefixes_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_prefixes_response({:error, :unconfigured}), do: {:error, :unavailable}
  def decode_prefixes_response({:error, _reason}), do: {:error, :unavailable}

  @doc false
  def decode_balance_response({:ok, status, %{"balance" => %{"status" => state} = balance}})
      when status in 200..299 and is_binary(state) do
    {:ok,
     %{
       plan: balance["plan"],
       status: state,
       quantity_limit: balance["quantity_limit"],
       generated: balance["generated"] || 0,
       remaining: balance["remaining"],
       buffer_limit: balance["buffer_limit"] || 0,
       buffer_used: balance["buffer_used"] || 0,
       available: balance["available"],
       next_billing_date: parse_balance_date(balance["next_billing_date"]),
       # KES token balance (VAT excluded); nil from an older GS1 API.
       tokens: balance["tokens"]
     }}
  end

  def decode_balance_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_balance_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_balance_response(_response), do: {:error, :unavailable}

  @doc false
  def decode_data_upload_response({:ok, status, body}) when status in 200..299 and is_map(body),
    do: {:ok, body}

  def decode_data_upload_response({:ok, status, body}) when status in [401, 403],
    do: {:error, auth_error(status, body)}

  def decode_data_upload_response({:ok, status, body}) when status in [400, 404, 422],
    do: {:error, {:invalid, body}}

  def decode_data_upload_response({:error, :unconfigured}), do: {:error, :unconfigured}
  def decode_data_upload_response(_response), do: {:error, :unavailable}

  defp parse_balance_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_balance_date(_value), do: nil

  @doc false
  def decode_glns_response({:ok, status, body}) when status in 200..299 do
    case gln_rows(body) do
      rows when is_list(rows) -> {:ok, Enum.map(rows, &normalize_gln_row/1)}
      nil -> {:error, :unavailable}
    end
  end

  def decode_glns_response({:ok, status, _body}) when status in [401, 403],
    do: {:error, auth_error(status, nil)}

  def decode_glns_response({:ok, _status, _body}), do: {:error, :unavailable}
  def decode_glns_response({:error, :unconfigured}), do: {:error, :unavailable}
  def decode_glns_response({:error, _reason}), do: {:error, :unavailable}

  defp gln_rows(%{"glns" => rows}) when is_list(rows), do: rows
  defp gln_rows(%{"data" => rows}) when is_list(rows), do: rows
  defp gln_rows(_body), do: nil

  defp normalize_gln_row(%{} = row), do: Map.put_new(row, "company", row["company_name"])
  defp normalize_gln_row(row), do: row

  defp normalize_product(product) do
    %{
      "gtin" => product["gtin"],
      "name" => product["name"],
      "description" => product["description"],
      "brand_owner" => product["brand_name"],
      "status" => if(product["status"] == "false", do: "inactive", else: "active"),
      "serial_count" => product["serial_count"],
      "sscc_count" => product["sscc_count"]
    }
  end

  defp decode_unpack_body(body) when is_map(body) do
    serials = body["primary_serials"] || body["serials"]
    source = body["source_sscc"]

    with {:ok, sscc} <- extract_sscc(body),
         true <- is_binary(source) and source != "",
         true <- is_list(serials) do
      {:ok,
       body
       |> Map.put("sscc", sscc)
       |> Map.put("source_sscc", source)
       |> Map.put("primary_serials", Enum.filter(serials, &is_binary/1))}
    else
      _ -> {:error, {:invalid, "GS1 did not return the new shipper"}}
    end
  end

  defp decode_unpack_body(_body), do: {:error, {:invalid, "GS1 did not return the new shipper"}}

  defp extract_sscc(%{"sscc" => %{"sscc" => sscc}}) when is_binary(sscc) and sscc != "",
    do: {:ok, sscc}

  defp extract_sscc(%{"sscc" => sscc}) when is_binary(sscc) and sscc != "", do: {:ok, sscc}
  defp extract_sscc(_body), do: {:error, {:invalid, "GS1 did not return an SSCC"}}

  defp auth_error(401, _body), do: :unauthorized
  defp auth_error(403, _body), do: :forbidden

  defp post(params, path, opts) do
    params = tag_request(params, opts)

    with {:ok, base_url, token} <- credentials(opts) do
      options = [
        base_url: base_url,
        url: path,
        headers: request_headers(token, opts),
        json: params,
        receive_timeout: Keyword.get(opts, :receive_timeout, 15_000)
      ]

      options = Keyword.merge(options, retry_options(path, opts))
      options = Enum.reject(options, fn {_k, v} -> is_nil(v) end)

      options =
        case Keyword.get(config(), :plug) do
          nil -> options
          plug -> Keyword.put(options, :plug, plug)
        end

      case Req.post(Req.new(options)) do
        {:ok, %Req.Response{status: status, body: body}} ->
          {:ok, status, normalize_body(body)}

        {:error, exception} ->
          {:error, exception}
      end
    end
  end

  # Calls that spend GS1 tokens pass `token_site:` (site_role, site_gln,
  # site_name), so GS1 charges at that kind of site's rates and records the
  # site; they are also marked as coming from Thamani Dawa.
  defp tag_request(params, opts) when is_map(params) do
    case Keyword.fetch(opts, :token_site) do
      {:ok, site} when is_map(site) -> put_token_site(params, site)
      _ -> params
    end
  end

  defp tag_request(params, _opts), do: params

  defp put_token_site(params, token_site) do
    site =
      token_site
      |> Map.take([:site_role, :site_gln, :site_name])
      |> with_site_details(params)
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)

    params
    |> Map.put_new("client", "thamani_dawa")
    |> Map.merge(site, fn _key, sent, _site -> sent end)
  end

  # The site's GLN, when not given, is the request's ship-from GLN; its name
  # is the Thamani Dawa site with that GLN.
  defp with_site_details(site, _params) when map_size(site) == 0, do: site

  defp with_site_details(site, params) do
    gln =
      site[:site_gln] ||
        get_in(params, ["from", "gln"]) || params["from_gln"] || params["facility_gln"]

    site
    |> Map.put(:site_gln, gln)
    |> Map.put_new_lazy(:site_name, fn -> ThamaniDawa.Sites.name_for_gln(gln) end)
  end

  defp get(opts, path) do
    with {:ok, base_url, token} <- credentials(opts) do
      options = [
        base_url: origin(base_url),
        url: path,
        headers: [{"authorization", "Bearer " <> token}],
        receive_timeout: Keyword.get(opts, :receive_timeout, 15_000),
        retry: Keyword.get(opts, :retry, read_retry_mode()),
        retry_delay: Keyword.get(opts, :retry_delay, &read_retry_delay/1),
        max_retries: Keyword.get(opts, :max_retries, 3)
      ]

      options = Enum.reject(options, fn {_k, v} -> is_nil(v) end)

      options =
        case Keyword.get(config(), :plug) do
          nil -> options
          plug -> Keyword.put(options, :plug, plug)
        end

      case Req.get(Req.new(options)) do
        {:ok, %Req.Response{status: status, body: body}} ->
          {:ok, status, normalize_body(body)}

        {:error, exception} ->
          {:error, exception}
      end
    end
  end

  # `/HBS/products` is a sibling of `/activate` on the same host, not an
  # `/activate` path itself, so it's requested against the host the
  # configured base URL points at, dropping whatever path (`/activate`) is
  # configured onto it.
  @doc """
  A page on the GS1 Kenya member portal, such as `"/company/invoices"`, on
  the same host the member API uses. Nil when the API isn't configured.
  """
  def portal_url(path) when is_binary(path) do
    case config() |> Keyword.get(:base_url) |> normalize_base() do
      base when is_binary(base) -> origin(base) <> path
      _ -> nil
    end
  end

  defp origin(base_url) do
    uri = URI.parse(base_url)
    URI.to_string(%{uri | path: nil, query: nil, fragment: nil})
  end

  defp credentials(opts) do
    cfg = config()
    base_url = cfg |> Keyword.get(:base_url) |> normalize_base()
    token = opts |> Keyword.get(:api_token) |> blank_to_nil()

    if is_binary(base_url) and is_binary(token) do
      {:ok, base_url, token}
    else
      {:error, :unconfigured}
    end
  end

  defp normalize_base(nil), do: nil

  defp normalize_base(url) when is_binary(url) do
    url = String.trim(url)

    case String.trim_trailing(url, "/") do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_body(body) when is_map(body), do: body

  defp normalize_body(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} when is_map(decoded) -> decoded
      _ -> %{"result" => body}
    end
  end

  defp normalize_body(body), do: %{"result" => inspect(body)}

  def create_receive_timeout(opts) do
    Keyword.get(opts, :create_receive_timeout) ||
      Keyword.get(config(), :create_receive_timeout) ||
      create_receive_timeout_for(opts)
  end

  defp create_receive_timeout_for(opts) do
    qty = opts |> Keyword.get(:trade_item_qty, 0) |> parse_qty_int()
    shipper_count = opts |> Keyword.get(:shipper_count, 0) |> parse_qty_int()
    base = 60_000
    per = 15
    cap = 300_000
    min(base + (qty + shipper_count) * per, cap)
  end

  defp parse_qty_int(v) when is_integer(v) and v >= 0, do: v

  defp parse_qty_int(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} when n >= 0 -> n
      _ -> 0
    end
  end

  defp parse_qty_int(_), do: 0

  defp create_opts(params, opts) do
    qty =
      (Map.get(params, "trade_item_qty") || Map.get(params, "quantity") || 0) |> parse_qty_int()

    shipper_count =
      case {Map.get(params, "create_shippers"),
            params |> Map.get("shipper_qty") |> parse_qty_int()} do
        {created, per_shipper} when created in [true, "true"] and per_shipper > 0 ->
          div(qty, per_shipper)

        _ ->
          0
      end

    Keyword.put_new(
      opts,
      :receive_timeout,
      create_receive_timeout(
        Keyword.merge(opts, trade_item_qty: qty, shipper_count: shipper_count)
      )
    )
  end

  defp read_retry?, do: Keyword.get(config(), :read_retry, true)

  defp read_retry_mode, do: if(read_retry?(), do: :transient, else: false)

  defp request_headers(token, opts) do
    case Keyword.get(opts, :idempotency_key) do
      key when is_binary(key) and key != "" ->
        [{"authorization", "Bearer " <> token}, {"idempotency-key", key}]

      _ ->
        [{"authorization", "Bearer " <> token}]
    end
  end

  defp retry_options("/unpack_shipper_sscc", opts),
    do: retry_options("/create_shipper_sscc", opts)

  defp retry_options("/create_" <> _path, opts) do
    if Keyword.get(opts, :idempotency_key) in [nil, ""] do
      [retry: false]
    else
      [
        retry: Keyword.get(opts, :retry, keyed_create_retry()),
        retry_delay: Keyword.get(opts, :retry_delay, &read_retry_delay/1),
        max_retries: Keyword.get(opts, :max_retries, 3)
      ]
    end
  end

  defp retry_options(_path, opts) do
    [
      retry: Keyword.get(opts, :retry, read_retry_mode()),
      retry_delay: Keyword.get(opts, :retry_delay, &read_retry_delay/1),
      max_retries: Keyword.get(opts, :max_retries, 3)
    ]
  end

  defp keyed_create_retry do
    if read_retry?(), do: &keyed_create_retry?/2, else: false
  end

  defp keyed_create_retry?(_request, %Req.Response{status: status}),
    do: status in [408, 409, 429, 500, 502, 503, 504]

  defp keyed_create_retry?(_request, %{__exception__: true}), do: true
  defp keyed_create_retry?(_request, _response), do: false

  defp read_retry_delay(attempt) do
    base = trunc(:math.pow(2, attempt) * 250)
    jitter = :rand.uniform(250)
    min(base + jitter, 5_000)
  end

  @doc """
  Runs `fun` with every GS1 call in this process answered by
  `MemberApiSimulator`, never the network. Partner API test keys use it.
  """
  def with_simulator(fun) when is_function(fun, 0) do
    previous = Process.put(:thamani_gs1_simulated, true)

    try do
      fun.()
    after
      if previous, do: :ok, else: Process.delete(:thamani_gs1_simulated)
    end
  end

  defp impl do
    if Process.get(:thamani_gs1_simulated),
      do: ThamaniDawa.GS1.MemberApiSimulator,
      else: Keyword.get(config(), :client, __MODULE__)
  end

  defp config, do: Application.get_env(:thamani_dawa, __MODULE__, [])
end
