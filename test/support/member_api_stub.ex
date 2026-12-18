defmodule ThamaniDawa.GS1.MemberApiStub do
  @moduledoc """
  Test double for `ThamaniDawa.GS1.MemberApi`.

  `create_sscc` mints a unique, check-digit-valid SSCC without touching the
  network. `sscc_contents` returns whatever `put_contents/2` stored for that
  SSCC, or `:not_found`. A failure queued with `fail_next/1` applies only to
  the calling process, so one test can force an error without affecting
  others.
  """

  @behaviour ThamaniDawa.GS1.MemberApi

  use Agent

  @default_prefixes ["6160001"]

  @default_glns [
    %{
      "gln" => "0614141000784",
      "description" => "Test Licensee",
      "address" => "Nairobi, Kenya",
      "location" => "Nairobi",
      "status" => "active",
      "company" => "Afya Test Org"
    },
    %{
      "gln" => "0614141000456",
      "description" => "Test Licensee Annex",
      "address" => "Mombasa, Kenya",
      "location" => "Mombasa",
      "status" => "active",
      "company" => "Afya Test Org"
    }
  ]

  def start_link(_opts \\ []) do
    Agent.start_link(&default_state/0, name: __MODULE__)
  end

  def reset do
    ensure_started()

    owned_reset([
      :contents,
      :fail_next,
      :pallets,
      :lookups,
      :products,
      :serial_creates,
      :serial_responses,
      :shipper_sscc_creates,
      :prefixes,
      :company_sector,
      :glns,
      :mobile_users,
      :mobile_user_list_failure,
      :balance
    ])
  end

  def put_company_sector(sector) do
    ensure_started()
    owned_update(:company_sector, nil, fn _ -> sector end)
  end

  def put_prefixes(prefixes) when is_list(prefixes) do
    ensure_started()
    owned_update(:prefixes, @default_prefixes, fn _ -> prefixes end)
  end

  def put_glns(glns) when is_list(glns) do
    ensure_started()
    owned_update(:glns, @default_glns, fn _ -> glns end)
  end

  @doc "Adds directory rows without dropping the defaults other tests search for."
  def add_glns(glns) when is_list(glns) do
    ensure_started()

    owned_update(:glns, @default_glns, fn current ->
      Enum.uniq_by(glns ++ current, & &1["gln"])
    end)
  end

  def remove_glns(glns) when is_list(glns) do
    ensure_started()
    drop = MapSet.new(glns, & &1["gln"])

    owned_update(:glns, @default_glns, fn current ->
      Enum.reject(current, &MapSet.member?(drop, &1["gln"]))
    end)
  end

  def fail_next(reason) do
    ensure_started()
    Process.put({__MODULE__, :fail}, reason)
    owned_update(:fail_next, nil, fn _ -> reason end)
    :ok
  end

  def lose_next_response(reason) do
    Process.put({__MODULE__, :lose_response}, reason)
    :ok
  end

  def drop_next_request(reason) do
    Process.put({__MODULE__, :drop_request}, reason)
    :ok
  end

  def lose_next_shipper_response(reason) do
    Process.put({__MODULE__, :lose_shipper_response}, reason)
    :ok
  end

  def report_shipper_ssccs do
    Process.put({__MODULE__, :report_ssccs}, true)
    :ok
  end

  def fail_prefixes(reason) do
    Process.put({__MODULE__, :fail_prefixes}, reason)
    :ok
  end

  def fail_glns(reason) do
    Process.put({__MODULE__, :fail_glns}, reason)
    :ok
  end

  @impl true
  def post_upload_gtins(%{"gtins" => gtins}),
    do: {:ok, %{"result" => "success", "created" => length(gtins), "gtins" => gtins}}

  @impl true
  def post_upload_batches(%{"gtin" => gtin, "batches" => batches}),
    do: {:ok, %{"result" => "success", "gtin" => gtin, "batches_added" => length(batches)}}

  @impl true
  def post_upload_serials(%{"gtin" => gtin, "batch" => batch, "serials" => serials}),
    do:
      {:ok,
       %{
         "result" => "success",
         "gtin" => gtin,
         "batch" => batch,
         "serials_added" => length(serials)
       }}

  @impl true
  def post_upload_sscc(%{"sscc" => sscc}),
    do: {:ok, %{"result" => "success", "sscc" => sscc}}

  # Stub data is scoped to the test process that created it. LiveView and
  # controller processes resolve the same owner through `$callers`, so one
  # async test's `reset/1` cannot wipe another test's data.
  defp owner do
    [self() | Process.get(:"$callers", [])]
    |> Enum.reverse()
    |> Enum.find(&Process.alive?/1)
  end

  defp owned_get(field, default) do
    owner = owner()

    Agent.get(__MODULE__, fn state ->
      case Map.get(state, field) do
        %{^owner => value} -> value
        _ -> default
      end
    end)
  end

  defp owned_update(field, default, fun) do
    owner = owner()

    Agent.update(__MODULE__, fn state ->
      values = Map.get(state, field, %{})
      current = Map.get(values, owner, default)
      Map.put(state, field, Map.put(values, owner, fun.(current)))
    end)
  end

  defp owned_reset(fields) do
    owner = owner()

    Agent.update(__MODULE__, fn state ->
      Enum.reduce(fields, state, fn field, acc ->
        Map.update(acc, field, %{}, &Map.delete(&1, owner))
      end)
    end)
  end

  defp consume_fail do
    case Process.delete({__MODULE__, :fail}) do
      nil -> owned_consume_fail()
      reason -> reason
    end
  end

  defp owned_consume_fail do
    owner = owner()

    Agent.get_and_update(__MODULE__, fn state ->
      fails = Map.get(state, :fail_next, %{})

      case Map.pop(fails, owner) do
        {nil, _} -> {nil, state}
        {reason, rest} -> {reason, Map.put(state, :fail_next, rest)}
      end
    end)
  end

  defp prefixes_failure, do: caller_flag(:fail_prefixes)

  defp caller_flag(name) do
    [self() | Process.get(:"$callers", [])]
    |> Enum.find_value(fn pid ->
      with {:dictionary, dictionary} <- Process.info(pid, :dictionary),
           {_key, reason} <- List.keyfind(dictionary, {__MODULE__, name}, 0) do
        reason
      else
        _ -> nil
      end
    end)
  end

  def create_requests do
    {__MODULE__, :creates}
    |> Process.get([])
    |> Enum.reverse()
  end

  def shipper_sscc_requests do
    ensure_started()
    Enum.reverse(owned_get(:shipper_sscc_creates, []))
  end

  def serial_requests do
    ensure_started()
    Enum.reverse(owned_get(:serial_creates, []))
  end

  @doc "Simulates GS1 reporting that no serials were issued for any batch."
  def clear_serial_creates do
    ensure_started()
    owned_update(:serial_creates, [], fn _ -> [] end)
  end

  def put_pallet(sscc, shipper_ssccs) when is_binary(sscc) and is_list(shipper_ssccs) do
    ensure_started()
    owned_update(:pallets, %{}, fn pallets -> Map.put(pallets, sscc, shipper_ssccs) end)
  end

  @impl true
  def post_pallet_shippers(sscc) when is_binary(sscc) do
    ensure_started()

    case Map.get(owned_get(:pallets, %{}), sscc) do
      nil ->
        {:error, :not_found}

      shippers ->
        {:ok,
         %{
           "result" => "success",
           "sscc" => sscc,
           "shipper_count" => length(shippers),
           "shipper_ssccs" => shippers
         }}
    end
  end

  def put_contents(sscc, products) when is_binary(sscc) and is_list(products) do
    ensure_started()
    owned_update(:contents, %{}, fn contents -> Map.put(contents, sscc, products) end)
  end

  def requested_contents do
    ensure_started()
    Enum.reverse(owned_get(:lookups, []))
  end

  @doc "Sets the balance result; the default is an uncapped flex cycle."
  def put_balance(result) do
    ensure_started()
    owned_update(:balance, nil, fn _ -> result end)
  end

  @doc "A serialisation balance in the live client's normalized shape."
  def balance(attrs \\ %{}) do
    Map.merge(
      %{
        plan: "flex",
        status: "active",
        quantity_limit: nil,
        generated: 7,
        remaining: nil,
        buffer_limit: 100,
        buffer_used: 0,
        available: nil,
        next_billing_date: nil
      },
      attrs
    )
  end

  @impl true
  def post_serialisation_balance(_params) do
    ensure_started()
    owned_get(:balance, nil) || {:ok, balance()}
  end

  @impl true
  def post_charge_track_and_trace(params) do
    units = params |> Map.get("units", []) |> Enum.uniq() |> length()
    {:ok, %{charged_units: units, already_charged_units: 0, amount_kes: 0.0}}
  end

  @impl true
  def post_token_usage(_params) do
    {:ok,
     %{
       usage: %{
         "units" => 0,
         "amount_kes" => 0.0,
         "by_service" => %{},
         "by_site_role" => %{},
         "by_role_and_service" => [],
         "by_site" => [],
         "by_month" => []
       },
       balance: nil
     }}
  end

  @doc "Sets what `list_products/2` returns next, in the live client's normalized shape."
  def put_products(products) when is_list(products) do
    ensure_started()
    owned_update(:products, [], fn _ -> products end)
  end

  @impl true
  def post_create_sscc(params) when is_map(params) do
    Process.put({__MODULE__, :creates}, [params | Process.get({__MODULE__, :creates}, [])])

    case Process.delete({__MODULE__, :fail}) do
      nil -> {:ok, mint_sscc()}
      reason -> {:error, reason}
    end
  end

  @impl true
  def post_create_pallet_sscc(params) when is_map(params) do
    Process.put(
      {__MODULE__, :pallet_creates},
      [params | Process.get({__MODULE__, :pallet_creates}, [])]
    )

    case Process.delete({__MODULE__, :fail_pallet}) || Process.delete({__MODULE__, :fail}) do
      nil -> {:ok, mint_sscc()}
      reason -> {:error, reason}
    end
  end

  @doc "Fails only the next `create_pallet_sscc` in this process."
  def fail_next_pallet(reason) do
    ensure_started()
    Process.put({__MODULE__, :fail_pallet}, reason)
  end

  @impl true
  def post_list_pallet_ssccs(_params) do
    pallets = Process.get({__MODULE__, :pallets}, [])
    {:ok, %{"pallets" => pallets, "total_pages" => 1}}
  end

  @doc "Sets the pallets `list_pallet_ssccs` returns in this process."
  def put_pallets(pallets) when is_list(pallets), do: Process.put({__MODULE__, :pallets}, pallets)

  @doc "Bodies sent to `create_pallet_sscc` by this process, oldest first."
  def pallet_requests do
    {__MODULE__, :pallet_creates}
    |> Process.get([])
    |> Enum.reverse()
  end

  @impl true
  def post_create_shipper_sscc(params) when is_map(params) do
    ensure_started()
    owned_update(:shipper_sscc_creates, [], fn creates -> [params | creates] end)

    case {Process.delete({__MODULE__, :fail}),
          Process.delete({__MODULE__, :lose_shipper_response})} do
      {nil, nil} ->
        sscc = mint_sscc()
        record_packed(params["serials"] || [], sscc)
        {:ok, sscc}

      {nil, reason} ->
        record_packed(params["serials"] || [], mint_sscc())
        {:error, reason}

      {reason, _} ->
        {:error, reason}
    end
  end

  @impl true
  def post_unpack_shipper_sscc(params) when is_map(params) do
    ensure_started()
    Process.put({__MODULE__, :unpacks}, [params | Process.get({__MODULE__, :unpacks}, [])])

    case Process.delete({__MODULE__, :fail}) do
      nil ->
        source = params["sscc"]
        packed = Process.get({__MODULE__, :packed}, %{})
        present = for {serial, sscc} <- packed, sscc == source, do: serial
        moved = List.wrap(params["serials"] || present)
        sscc = mint_sscc()
        record_packed(moved, sscc)

        {:ok,
         %{
           "result" => "success",
           "sscc" => sscc,
           "source_sscc" => source,
           "source_remaining_count" => max(length(present) - length(moved), 0),
           "primary_count" => length(moved),
           "primary_serials" => moved
         }}

      reason ->
        {:error, reason}
    end
  end

  @doc "Bodies sent to `unpack_shipper_sscc` by this process, oldest first."
  def unpack_requests do
    {__MODULE__, :unpacks}
    |> Process.get([])
    |> Enum.reverse()
  end

  defp record_packed(serials, sscc) do
    packed = Process.get({__MODULE__, :packed}, %{})
    Process.put({__MODULE__, :packed}, Enum.reduce(serials, packed, &Map.put(&2, &1, sscc)))
  end

  @impl true
  def post_sscc_contents(sscc) when is_binary(sscc) do
    ensure_started()
    owned_update(:lookups, [], fn lookups -> [sscc | lookups] end)

    case Map.get(owned_get(:contents, %{}), sscc) do
      nil -> {:error, :not_found}
      products -> {:ok, %{"result" => "success", "sscc" => sscc, "products" => products}}
    end
  end

  @impl true
  def post_create_serials(params) when is_map(params) do
    ensure_started()

    case Process.delete({__MODULE__, :drop_request}) do
      nil -> post_received_create_serials(params)
      reason -> {:error, reason}
    end
  end

  defp post_received_create_serials(params) do
    owned_update(:serial_creates, [], fn creates -> [params | creates] end)

    case {Process.delete({__MODULE__, :fail}), Process.delete({__MODULE__, :lose_response})} do
      {nil, lost} ->
        response = build_serialisation(params)
        owned_update(:serial_responses, [], fn responses -> [response | responses] end)

        for shipper <- response["shippers"] || [],
            do: record_packed(shipper["primary_serials"] || [], shipper["sscc"])

        if lost, do: {:error, lost}, else: {:ok, response}

      {reason, _} ->
        {:error, reason}
    end
  end

  # Batches and serials are derived from the `create_serialised_datamatrix`
  # calls this stub has seen, so anything generated in a test reads back.
  @impl true
  def post_barcode_batches(gtin) when is_binary(gtin) do
    ensure_started()

    rows =
      for params <- created_for(gtin),
          serial <- created_serials(params) do
        %{
          "barcode" => gtin,
          "batch" => params["batch"],
          "production" => params["production"],
          "expiry" => params["expiry"],
          "serial" => serial
        }
      end

    {:ok, rows}
  end

  @impl true
  def post_batch_serials(gtin, batch) when is_binary(gtin) and is_binary(batch) do
    ensure_started()

    results =
      for params <- created_for(gtin),
          params["batch"] == batch,
          serial <- created_serials(params) do
        %{
          "serial" => serial,
          "payload" => "https://gs1.ke/01/#{gtin}/21/#{serial}",
          "human_readable" => "(01)#{gtin} (10)#{batch} (21)#{serial}",
          "exists" => true
        }
      end

    results =
      if Process.get({__MODULE__, :report_ssccs}) do
        packed = Process.get({__MODULE__, :packed}, %{})
        Enum.map(results, &Map.put(&1, "sscc", Map.get(packed, &1["serial"])))
      else
        results
      end

    {:ok, results}
  end

  # Same paging rules as GS1: search and exclude_serials narrow the batch,
  # ordered by serial.
  @impl true
  def post_batch_serial_page(gtin, batch, query) do
    {:ok, all} = post_batch_serials(gtin, batch)
    excluded = MapSet.new(query["exclude_serials"] || [])
    term = String.downcase(query["search"] || "")
    page = query["page"] || 1
    per_page = query["per_page"] || 50

    matching =
      all
      |> Enum.reject(&MapSet.member?(excluded, &1["serial"]))
      |> Enum.filter(&String.contains?(String.downcase(&1["serial"]), term))
      |> Enum.sort_by(& &1["serial"])

    total = length(matching)

    {:ok,
     %{
       results: Enum.slice(matching, (page - 1) * per_page, per_page),
       page: page,
       per_page: per_page,
       total: total,
       total_pages: max(ceil(total / per_page), 1)
     }}
  end

  # Unpacked = generated without shippers and not yet in a later
  # `create_shipper_sscc` call.
  @impl true
  def post_unpacked_serials(gtin, batch) when is_binary(gtin) do
    ensure_started()

    shipper_creates = owned_get(:shipper_sscc_creates, [])

    packed =
      shipper_creates
      |> Enum.filter(&(&1["barcode"] == gtin))
      |> Enum.flat_map(&List.wrap(&1["serials"]))
      |> MapSet.new()

    serials =
      for params <- created_for(gtin),
          !Map.get(params, "create_shippers"),
          is_nil(batch) or params["batch"] == batch,
          serial <- created_serials(params),
          not MapSet.member?(packed, serial) do
        %{
          "serial" => serial,
          "batch" => params["batch"],
          "production" => params["production"],
          "expiry" => params["expiry"]
        }
      end

    {:ok, serials}
  end

  defp created_for(gtin) do
    creates = owned_get(:serial_creates, [])

    creates
    |> Enum.reverse()
    |> Enum.filter(&(&1["barcode"] == gtin))
  end

  defp created_serials(params) do
    case stored_serial_response(params) do
      %{"primary_datamatrices" => rows} when is_list(rows) ->
        Enum.map(rows, & &1["serial"])

      _ ->
        for n <- 1..parse_qty(Map.get(params, "trade_item_qty", 1)),
            do: n |> Integer.to_string() |> String.pad_leading(4, "0")
    end
  end

  defp stored_serial_response(params) do
    :serial_responses
    |> owned_get([])
    |> Enum.find(fn response ->
      response["gtin"] == params["barcode"] and response["batch"] == params["batch"] and
        response["primary_count"] == parse_qty(Map.get(params, "trade_item_qty", 1))
    end)
  end

  @impl true
  def post_list_products(_params) do
    ensure_started()

    case consume_fail() do
      nil -> {:ok, owned_get(:products, [])}
      reason -> {:error, reason}
    end
  end

  @impl true
  def post_get_company_profile(_params) do
    with {:ok, prefixes} <- post_get_company_prefixes(%{}) do
      {:ok, %{"company_prefixes" => prefixes, "sector" => owned_get(:company_sector, nil)}}
    end
  end

  @impl true
  def post_get_company_prefixes(_params) do
    ensure_started()

    case prefixes_failure() do
      nil -> {:ok, owned_get(:prefixes, @default_prefixes)}
      reason -> {:error, reason}
    end
  end

  @impl true
  def post_register_contract_location(params) do
    ensure_started()

    case consume_fail() do
      nil ->
        owned_update(:contract_locations, %{}, &Map.put(&1, params["gln"], params))
        {:ok, Map.put(params, "active", true)}

      reason ->
        {:error, reason}
    end
  end

  def registered_contract_locations, do: owned_get(:contract_locations, %{})

  @impl true
  def post_list_glns(_params) do
    ensure_started()

    case caller_flag(:fail_glns) do
      nil -> {:ok, owned_get(:glns, @default_glns)}
      reason -> {:error, reason}
    end
  end

  @impl true
  def post_lookup_gcp(%{"gcp" => prefix}) do
    ensure_started()

    state =
      cond do
        String.starts_with?(prefix, "000") or
            prefix in Application.get_env(:thamani_dawa, :gs1_unknown_identifiers, []) ->
          "not_found"

        String.starts_with?(prefix, "999") ->
          "inactive"

        true ->
          "verified"
      end

    glns =
      Enum.filter(owned_get(:glns, @default_glns), &String.starts_with?(&1["gln"] || "", prefix))

    {:ok,
     %{
       "result" => "success",
       "gcp" => prefix,
       "company_name" =>
         case prefix do
           "8901234" -> "India Pharma"
           "6164005409" -> "UCL BRANDS LIMITED"
           _ -> "GS1 registered manufacturer"
         end,
       "verification_status" => state,
       "valid" => state == "verified",
       "source" => "local",
       "glns" => glns,
       "count" => length(glns),
       "glns_complete" => true
     }}
  end

  @impl true
  def post_search_glns(%{"query" => query}) do
    ensure_started()
    term = query |> String.trim() |> String.downcase()

    all_glns = owned_get(:glns, @default_glns)

    glns =
      all_glns
      |> Enum.filter(fn gln ->
        Enum.any?(
          ~w(gln description address location company company_name building ward region country),
          fn field ->
            gln
            |> Map.get(field, "")
            |> to_string()
            |> String.downcase()
            |> String.contains?(term)
          end
        )
      end)

    {:ok, glns}
  end

  defp default_state do
    %{
      next: 1,
      serial_next: %{},
      contents: %{},
      lookups: %{},
      products: %{},
      serial_creates: %{},
      serial_responses: %{},
      shipper_sscc_creates: %{},
      prefixes: %{},
      glns: %{},
      mobile_users: %{}
    }
  end

  defp next_serial_start(gtin, batch, quantity) do
    ensure_started()
    key = {gtin, batch}

    Agent.get_and_update(__MODULE__, fn state ->
      current = Map.get(state.serial_next, key, 1)
      {current, %{state | serial_next: Map.put(state.serial_next, key, current + quantity)}}
    end)
  end

  def fail_next_mobile_user_list(reason) do
    ensure_started()
    owned_update(:mobile_user_list_failure, nil, fn _ -> reason end)
  end

  @impl true
  def post_mobile_users("list", _params) do
    ensure_started()

    case take_mobile_user_list_failure() do
      nil ->
        users_by_id = owned_get(:mobile_users, %{})
        users = users_by_id |> Map.values() |> Enum.sort_by(& &1["name"])

        {:ok, %{"result" => "success", "count" => length(users), "mobile_users" => users}}

      reason ->
        {:error, reason}
    end
  end

  def post_mobile_users("create", params) do
    ensure_started()

    with :ok <- validate_mobile_user(params) do
      id = Ecto.UUID.generate()
      user = params |> mobile_user_fields(%{"id" => id, "active" => true}) |> mobile_user_json()
      put_mobile_user(id, user)
      {:ok, %{"result" => "success", "mobile_user" => user, "pin_delivery" => "sent"}}
    end
  end

  def post_mobile_users("update", %{"id" => id} = params) do
    with {:ok, existing} <- fetch_mobile_user(id),
         :ok <- validate_mobile_user(Map.merge(existing, params)) do
      user = params |> mobile_user_fields(existing) |> mobile_user_json()
      put_mobile_user(id, user)
      {:ok, %{"result" => "success", "mobile_user" => user}}
    end
  end

  def post_mobile_users("resend_pin", %{"id" => id}) do
    with {:ok, user} <- fetch_mobile_user(id),
         do: {:ok, %{"result" => "success", "mobile_user" => user, "pin_delivery" => "sent"}}
  end

  def post_mobile_users("set_active", %{"id" => id, "active" => active}) do
    with {:ok, user} <- fetch_mobile_user(id) do
      user = Map.put(user, "active", active)
      put_mobile_user(id, user)
      {:ok, %{"result" => "success", "mobile_user" => user}}
    end
  end

  defp take_mobile_user_list_failure do
    owner = owner()

    Agent.get_and_update(__MODULE__, fn state ->
      values = Map.get(state, :mobile_user_list_failure, %{})
      {reason, values} = Map.pop(values, owner)
      {reason, Map.put(state, :mobile_user_list_failure, values)}
    end)
  end

  defp put_mobile_user(id, user) do
    owned_update(:mobile_users, %{}, fn users -> Map.put(users, id, user) end)
  end

  defp fetch_mobile_user(id) do
    ensure_started()

    case Map.get(owned_get(:mobile_users, %{}), id) do
      nil -> {:error, :not_found}
      user -> {:ok, user}
    end
  end

  defp validate_mobile_user(params) do
    errors =
      for field <- ~w(name username email), params[field] in [nil, ""], into: %{} do
        {field, ["can't be blank"]}
      end

    if errors == %{}, do: :ok, else: {:error, {:validation, errors}}
  end

  defp mobile_user_fields(params, base) do
    Map.merge(base, Map.take(params, ~w(name username email phone role aggregation_only)))
  end

  # Mirrors the GS1 API: aggregation-only applies to manufacturing users.
  defp mobile_user_json(user) do
    role = if user["role"] == "distribution", do: "distribution", else: "manufacturing"
    aggregation? = role == "manufacturing" and user["aggregation_only"] in [true, "true"]

    user
    |> Map.drop(["aggregation_only"])
    |> Map.merge(%{
      "role" => role,
      "access_scope" => if(aggregation?, do: "aggregation_only", else: "full")
    })
  end

  defp build_serialisation(params) do
    quantity = parse_qty(Map.get(params, "trade_item_qty", 1))
    start = next_serial_start(params["barcode"], params["batch"], quantity)

    primary_datamatrices =
      for n <- start..(start + quantity - 1) do
        serial = n |> Integer.to_string() |> String.pad_leading(4, "0")

        %{
          "serial" => serial,
          "payload" => "https://gs1.ke/01/#{params["barcode"]}/21/#{serial}",
          "human_readable" => "(01)#{params["barcode"]} (21)#{serial}"
        }
      end

    shippers =
      if create_shippers?(params) do
        shipper_quantity = params |> Map.fetch!("shipper_qty") |> parse_qty()

        primary_datamatrices
        |> Enum.map(& &1["serial"])
        |> Enum.chunk_every(shipper_quantity, shipper_quantity, :discard)
        |> Enum.with_index(1)
        |> Enum.map(fn {primary_serials, index} ->
          %{
            "sscc" => mint_sscc(),
            "serial" => "shipper-#{index}",
            "primary_serials" => primary_serials
          }
        end)
      else
        []
      end

    %{
      "result" => "success",
      "gtin" => params["barcode"],
      "batch" => params["batch"],
      "production_date" => params["production"],
      "expiry_date" => params["expiry"],
      "primary_count" => quantity,
      "primary_datamatrices" => primary_datamatrices,
      "shippers" => shippers
    }
  end

  defp parse_qty(value) when is_integer(value), do: value
  defp parse_qty(value) when is_binary(value), do: String.to_integer(value)

  defp create_shippers?(params), do: Map.get(params, "create_shippers") in [true, "true", "1", 1]

  defp mint_sscc do
    ensure_started()

    serial =
      Agent.get_and_update(__MODULE__, fn state ->
        {state.next, %{state | next: state.next + 1}}
      end)

    body = "06160000" <> (serial |> Integer.to_string() |> String.pad_leading(9, "0"))
    body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))
  end

  # The stub is shared by async tests, so it must not be linked to whichever
  # test process happens to start it first.
  defp ensure_started do
    case Agent.start(&default_state/0, name: __MODULE__) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end
end
