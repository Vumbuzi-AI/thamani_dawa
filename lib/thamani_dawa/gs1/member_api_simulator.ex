defmodule ThamaniDawa.GS1.MemberApiSimulator do
  @moduledoc """
  A stand-in for the GS1 Kenya member API, used by sandbox deployments
  (`TD_ENVIRONMENT=sandbox`). It never touches the network.

  It mints check-digit-valid SSCCs, issues serials and shipper SSCCs, packs
  pallets, and reads back what it created, so partners can run the whole
  serialize, pack and ship flow against the sandbox.

  State is kept in memory and is shared by every request on the node. It
  resets when the sandbox restarts: serials and SSCC contents created before a
  restart can no longer be read back from the simulator, although the sandbox
  database still has them. SSCC numbers are seeded from the clock at start so
  they do not repeat across restarts at normal sandbox volumes.

  Simulated identifiers use the company prefix `6160000`, which is not a
  real GS1 Kenya prefix.
  """

  @behaviour ThamaniDawa.GS1.MemberApi

  import Ecto.Query

  alias ThamaniDawa.GS1.Sscc

  @prefix "6160000"

  @glns [
    %{
      "gln" => "6160000000016",
      "description" => "Sandbox Pharma plant",
      "address" => "Industrial Area, Nairobi",
      "location" => "Nairobi",
      "status" => "active",
      "company" => "Sandbox Pharma"
    },
    %{
      "gln" => "6160000000023",
      "description" => "Sandbox Distributor warehouse",
      "address" => "Mombasa Road, Nairobi",
      "location" => "Nairobi",
      "status" => "active",
      "company" => "Sandbox Distributor"
    }
  ]

  @doc "Forgets everything. For tests and the seed task."
  def reset do
    ensure_started()
    Agent.update(__MODULE__, fn _ -> initial_state() end)
  end

  def prefix, do: @prefix

  defp initial_state do
    %{
      # Clock-seeded so SSCCs differ across restarts.
      next_sscc: rem(System.os_time(:second), 900_000_000),
      serial_next: %{},
      serial_creates: [],
      serial_responses: [],
      shipper_creates: [],
      packed: %{},
      contents: %{},
      pallets: %{},
      mobile_users: %{}
    }
  end

  # --- uploads ---------------------------------------------------------------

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
  def post_upload_sscc(%{"sscc" => sscc}), do: {:ok, %{"result" => "success", "sscc" => sscc}}

  # --- SSCCs -----------------------------------------------------------------

  @impl true
  def post_create_sscc(_params), do: {:ok, mint_sscc()}

  @impl true
  def post_create_shipper_sscc(params) do
    sscc = mint_sscc()
    serials = List.wrap(params["serials"])

    update(fn state ->
      %{
        state
        | shipper_creates: [params | state.shipper_creates],
          packed: Enum.reduce(serials, state.packed, &Map.put(&2, &1, sscc)),
          contents: Map.put(state.contents, sscc, contents_for(params, serials))
      }
    end)

    {:ok, sscc}
  end

  @impl true
  def post_unpack_shipper_sscc(params) do
    source = params["sscc"]
    state = get()
    present = for {serial, sscc} <- state.packed, sscc == source, do: serial
    moved = List.wrap(params["serials"] || present)
    sscc = mint_sscc()

    update(fn state ->
      %{state | packed: Enum.reduce(moved, state.packed, &Map.put(&2, &1, sscc))}
    end)

    {:ok,
     %{
       "result" => "success",
       "sscc" => sscc,
       "source_sscc" => source,
       "source_remaining_count" => max(length(present) - length(moved), 0),
       "primary_count" => length(moved),
       "primary_serials" => moved
     }}
  end

  @impl true
  def post_create_pallet_sscc(params) do
    sscc = mint_sscc()
    shippers = List.wrap(params["ssccs"])

    update(fn state ->
      products = Enum.flat_map(shippers, &Map.get(state.contents, &1, []))

      %{
        state
        | pallets: Map.put(state.pallets, sscc, shippers),
          contents: Map.put(state.contents, sscc, products)
      }
    end)

    {:ok, sscc}
  end

  @impl true
  def post_list_pallet_ssccs(_params) do
    pallets =
      for {sscc, shippers} <- get().pallets,
          do: %{"sscc" => sscc, "shipper_count" => length(shippers)}

    {:ok, %{"pallets" => pallets, "total_pages" => 1}}
  end

  @impl true
  def post_pallet_shippers(sscc) do
    case Map.get(get().pallets, sscc) do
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

  @impl true
  def post_sscc_contents(sscc) do
    case Map.get(get().contents, sscc) do
      nil -> {:error, :not_found}
      products -> {:ok, %{"result" => "success", "sscc" => sscc, "products" => products}}
    end
  end

  defp contents_for(params, serials) do
    [
      %{
        "gtin" => params["barcode"] || params["gtin"],
        "batch" => params["batch"],
        "production" => params["production"],
        "expiry" => params["expiry"],
        "serials" => serials
      }
    ]
  end

  # --- serials ---------------------------------------------------------------

  @impl true
  def post_create_serials(params) do
    quantity = parse_qty(Map.get(params, "trade_item_qty", 1))
    start = next_serial_start(params["barcode"], params["batch"], quantity)

    primary =
      for n <- start..(start + quantity - 1)//1 do
        serial = n |> Integer.to_string() |> String.pad_leading(4, "0")

        %{
          "serial" => serial,
          "payload" => "https://gs1.ke/01/#{params["barcode"]}/21/#{serial}",
          "human_readable" => "(01)#{params["barcode"]} (21)#{serial}"
        }
      end

    shippers =
      if Map.get(params, "create_shippers") in [true, "true", "1", 1],
        do: pack_shippers(params, primary),
        else: []

    response = %{
      "result" => "success",
      "gtin" => params["barcode"],
      "batch" => params["batch"],
      "production_date" => params["production"],
      "expiry_date" => params["expiry"],
      "primary_count" => quantity,
      "primary_datamatrices" => primary,
      "shippers" => shippers
    }

    update(fn state ->
      %{
        state
        | serial_creates: [params | state.serial_creates],
          serial_responses: [response | state.serial_responses]
      }
    end)

    {:ok, response}
  end

  defp pack_shippers(params, primary) do
    size = params |> Map.fetch!("shipper_qty") |> parse_qty()

    primary
    |> Enum.map(& &1["serial"])
    |> Enum.chunk_every(size, size, :discard)
    |> Enum.with_index(1)
    |> Enum.map(fn {serials, index} -> pack_shipper(params, serials, index) end)
  end

  defp pack_shipper(params, serials, index) do
    sscc = mint_sscc()

    update(fn state ->
      %{
        state
        | packed: Enum.reduce(serials, state.packed, &Map.put(&2, &1, sscc)),
          contents: Map.put(state.contents, sscc, contents_for(params, serials))
      }
    end)

    %{"sscc" => sscc, "serial" => "shipper-#{index}", "primary_serials" => serials}
  end

  @impl true
  def post_barcode_batches(gtin) do
    rows =
      for {params, response} <- created_for(gtin),
          %{"serial" => serial} <- response["primary_datamatrices"] do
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
  def post_batch_serials(gtin, batch) do
    packed = get().packed

    rows =
      for {params, response} <- created_for(gtin),
          params["batch"] == batch,
          %{"serial" => serial} <- response["primary_datamatrices"] do
        %{
          "serial" => serial,
          "payload" => "https://gs1.ke/01/#{gtin}/21/#{serial}",
          "human_readable" => "(01)#{gtin} (10)#{batch} (21)#{serial}",
          "exists" => true,
          "sscc" => Map.get(packed, serial)
        }
      end

    {:ok, rows}
  end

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

  @impl true
  def post_unpacked_serials(gtin, batch) do
    packed = get().packed

    rows =
      for {params, response} <- created_for(gtin),
          is_nil(batch) or params["batch"] == batch,
          %{"serial" => serial} <- response["primary_datamatrices"],
          not Map.has_key?(packed, serial) do
        %{
          "serial" => serial,
          "batch" => params["batch"],
          "production" => params["production"],
          "expiry" => params["expiry"]
        }
      end

    {:ok, rows}
  end

  defp created_for(gtin) do
    state = get()

    state.serial_creates
    |> Enum.zip(state.serial_responses)
    |> Enum.reverse()
    |> Enum.filter(fn {params, _response} -> params["barcode"] == gtin end)
  end

  defp next_serial_start(gtin, _batch, quantity) do
    ensure_started()
    known = if Map.has_key?(get().serial_next, gtin), do: nil, else: highest_stored_serial(gtin)

    Agent.get_and_update(__MODULE__, fn state ->
      current = Map.get(state.serial_next, gtin, (known || 0) + 1)

      {current, %{state | serial_next: Map.put(state.serial_next, gtin, current + quantity)}}
    end)
  end

  defp highest_stored_serial(gtin) do
    forms =
      case ThamaniDawa.Gtin.normalize(gtin || "") do
        {:ok, gtin14} -> ThamaniDawa.Gtin.stored_forms(gtin14)
        {:error, _} -> [gtin]
      end

    ThamaniDawa.Repo.one(
      from s in ThamaniDawa.Manufacturing.Serial,
        join: p in assoc(s, :product),
        where: p.gtin in ^forms and fragment("? ~ '^[0-9]{1,18}$'", s.serial),
        select: max(type(s.serial, :integer))
    )
  rescue
    _ -> nil
  end

  # --- directory -------------------------------------------------------------

  @impl true
  def post_list_products(_params), do: {:ok, []}

  @impl true
  def post_get_company_profile(_params) do
    {:ok, %{"company_prefixes" => [@prefix], "sector" => "Healthcare Manufacturer"}}
  end

  @impl true
  def post_get_company_prefixes(_params), do: {:ok, [@prefix]}

  @impl true
  def post_register_contract_location(params), do: {:ok, Map.put(params, "active", true)}

  @impl true
  def post_list_glns(_params), do: {:ok, @glns}

  @impl true
  def post_lookup_gcp(%{"gcp" => prefix}) do
    glns = Enum.filter(@glns, &String.starts_with?(&1["gln"], prefix))
    valid = prefix == @prefix

    {:ok,
     %{
       "result" => "success",
       "gcp" => prefix,
       "company_name" => if(valid, do: "Sandbox manufacturer", else: nil),
       "valid" => valid,
       "verification_status" => if(valid, do: "verified", else: "not_found"),
       "source" => "local",
       "glns" => glns,
       "count" => length(glns),
       "glns_complete" => true
     }}
  end

  @impl true
  def post_search_glns(%{"query" => query}) do
    term = query |> String.trim() |> String.downcase()

    {:ok,
     Enum.filter(@glns, fn gln ->
       Enum.any?(Map.values(gln), &String.contains?(String.downcase(to_string(&1)), term))
     end)}
  end

  @impl true
  def post_serialisation_balance(_params) do
    {:ok,
     %{
       plan: "sandbox",
       status: "active",
       quantity_limit: nil,
       generated: 0,
       remaining: nil,
       buffer_limit: 100,
       buffer_used: 0,
       available: nil,
       next_billing_date: nil
     }}
  end

  # Track & Trace token charges. The simulator keeps no ledger: every unique
  # unit is charged, at the first-band prepay rate for the kind of site.
  @impl true
  def post_charge_track_and_trace(params) do
    units = params |> Map.get("units", []) |> Enum.uniq() |> length()
    role = if params["site_role"] == "distributor", do: "distributor", else: "manufacturer"

    rate =
      case {role, params["serialised_by_gs1"] in [true, "true"]} do
        {"manufacturer", true} -> 0.045
        {"manufacturer", false} -> 0.09
        {"distributor", true} -> 0.045
        {"distributor", false} -> 0.0675
      end

    {:ok,
     %{charged_units: units, already_charged_units: 0, amount_kes: Float.round(units * rate, 4)}}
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

  # --- mobile users ------------------------------------------------------------

  @impl true
  def post_mobile_users("list", _params) do
    users = get().mobile_users |> Map.values() |> Enum.sort_by(& &1["name"])
    {:ok, %{"result" => "success", "count" => length(users), "mobile_users" => users}}
  end

  def post_mobile_users("create", params) do
    id = Ecto.UUID.generate()

    user =
      params
      |> Map.take(~w(name username email phone role))
      |> Map.merge(%{"id" => id, "active" => true, "access_scope" => "full"})

    update(fn state -> %{state | mobile_users: Map.put(state.mobile_users, id, user)} end)
    {:ok, %{"result" => "success", "mobile_user" => user, "pin_delivery" => "sent"}}
  end

  def post_mobile_users(action, %{"id" => id} = params)
      when action in ["update", "resend_pin", "set_active"] do
    case Map.get(get().mobile_users, id) do
      nil ->
        {:error, :not_found}

      user ->
        user =
          case action do
            "update" -> Map.merge(user, Map.take(params, ~w(name username email phone role)))
            "set_active" -> Map.put(user, "active", params["active"])
            "resend_pin" -> user
          end

        update(fn state -> %{state | mobile_users: Map.put(state.mobile_users, id, user)} end)
        {:ok, %{"result" => "success", "mobile_user" => user, "pin_delivery" => "sent"}}
    end
  end

  def post_mobile_users(_action, _params), do: {:error, :not_found}

  # --- state -------------------------------------------------------------------

  defp mint_sscc do
    ensure_started()

    n =
      Agent.get_and_update(__MODULE__, fn state ->
        {state.next_sscc, %{state | next_sscc: rem(state.next_sscc + 1, 1_000_000_000)}}
      end)

    body = "0" <> @prefix <> (n |> Integer.to_string() |> String.pad_leading(9, "0"))
    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  defp get do
    ensure_started()
    Agent.get(__MODULE__, & &1)
  end

  defp update(fun) do
    ensure_started()
    Agent.update(__MODULE__, fun)
  end

  # Started on first use, unlinked, so a crashing caller never takes it down.
  defp ensure_started do
    case Agent.start(&initial_state/0, name: __MODULE__) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end

  defp parse_qty(value) when is_integer(value), do: value
  defp parse_qty(value) when is_binary(value), do: String.to_integer(value)
end
