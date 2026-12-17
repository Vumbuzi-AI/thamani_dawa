defmodule ThamaniDawa.Simulator do
  @moduledoc """
  A side-effect-free model of one consignment, for the Simulator page.

  Given a product, a batch and a packing plan (units per case, cases per
  pallet, pallets), it builds the identifiers a real run would create:

    * a GS1 serial and DataMatrix element string for every unit,
    * an SSCC for every case (shipper) and every pallet,
    * a GLN for every location the goods pass through,
    * example EPCIS events for each stage of the journey,
    * the token cost of the run at the organization's prices.

  Nothing is stored, sent to GS1 Kenya or PPB, or charged. Every SSCC and
  GLN uses the company prefix `6160000`, which belongs to no real company, so
  production receiving refuses them (`ThamaniDawa.GS1.Sscc.reject_practice?/1`).

  Output is deterministic: the same inputs always give the same SSCCs and
  serials, so a page can re-render or link to a case without storing it.
  Unit serials are generated per case on demand (`units/3`), so a plan of
  hundreds of thousands of units costs nothing until a case is opened.
  """

  alias ThamaniDawa.Billing.TokenPricing
  alias ThamaniDawa.GS1.Sscc

  @prefix "6160000"
  @vat 0.16
  @serial_alphabet ~c"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

  @limits %{units_per_case: 1..1_000, cases_per_pallet: 1..120, pallets: 1..10}

  @demo_product %{name: "Amoxicillin 500 mg capsules, 20s", gtin: "06160000000017"}

  defstruct [
    :product_name,
    :gtin,
    :batch,
    :expiry,
    :production,
    :order_number,
    :units_per_case,
    :cases_per_pallet,
    :pallets,
    :seed
  ]

  @type t :: %__MODULE__{}

  @doc "Allowed ranges for the packing plan."
  def limits, do: @limits

  @doc "The built-in product used when an organization has none."
  def demo_product, do: @demo_product

  @doc "The simulated company prefix."
  def prefix, do: @prefix

  # Where the goods are handled, each identified by a GLN (GS1 Global
  # Location Number). The road between them has none: goods in transit
  # are tracked by SSCC alone.
  @locations [
    manufacturer: {"00001", "Manufacturer site"},
    distributor: {"00002", "Distributor warehouse"},
    pharmacy: {"00003", "Pharmacy"}
  ]

  @doc """
  The locations of the journey, as `%{manufacturer: %{name, gln}, ...}`.
  Each GLN is 13 digits: the simulated prefix, a location reference and a
  check digit.
  """
  def locations do
    Map.new(@locations, fn {key, {ref, name}} ->
      {key, %{name: name, gln: gln(ref)}}
    end)
  end

  @doc "The GLN of a location: `:manufacturer`, `:distributor` or `:pharmacy`."
  def gln_of(key), do: locations() |> Map.fetch!(key) |> Map.fetch!(:gln)

  defp gln(ref) do
    body = @prefix <> ref
    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  @doc """
  Builds a simulation from form params (string keys). Missing or out-of-range
  values fall back to sensible defaults, so any input renders.
  """
  @spec new(map()) :: t()
  def new(params \\ %{}) do
    gtin = params |> Map.get("gtin", "") |> String.trim() |> valid_gtin(@demo_product.gtin)
    batch = params |> Map.get("batch", "") |> clean_batch()

    sim = %__MODULE__{
      product_name: blank(params["product_name"], @demo_product.name),
      gtin: gtin,
      batch: batch,
      expiry: parse_date(params["expiry"]) || default_expiry(),
      units_per_case: int(params["units_per_case"], 24, @limits.units_per_case),
      cases_per_pallet: int(params["cases_per_pallet"], 8, @limits.cases_per_pallet),
      pallets: int(params["pallets"], 1, @limits.pallets)
    }

    seed = :erlang.phash2({sim.gtin, sim.batch}, 90_000) + 10_000
    %{sim | seed: seed, production: Date.utc_today(), order_number: "PO-#{seed}"}
  end

  @doc "The inputs as form params, for `to_form/2`."
  def to_params(%__MODULE__{} = sim) do
    %{
      "product_name" => sim.product_name,
      "gtin" => sim.gtin,
      "batch" => sim.batch,
      "expiry" => Date.to_iso8601(sim.expiry),
      "units_per_case" => Integer.to_string(sim.units_per_case),
      "cases_per_pallet" => Integer.to_string(sim.cases_per_pallet),
      "pallets" => Integer.to_string(sim.pallets)
    }
  end

  ## Totals

  @doc "Counts for the whole consignment."
  def totals(%__MODULE__{} = sim) do
    cases = sim.cases_per_pallet * sim.pallets
    units = cases * sim.units_per_case

    %{pallets: sim.pallets, cases: cases, units: units, ssccs: cases + sim.pallets}
  end

  ## Hierarchy

  @doc "Pallets, each with its SSCC and its cases' SSCCs (no units)."
  def pallets(%__MODULE__{} = sim) do
    for p <- 1..sim.pallets do
      %{
        index: p,
        sscc: pallet_sscc(sim, p),
        cases: for(c <- 1..sim.cases_per_pallet, do: %{index: c, sscc: case_sscc(sim, p, c)})
      }
    end
  end

  @doc "The SSCC of pallet `p` (1-based)."
  def pallet_sscc(sim, p), do: sscc(sim, (p - 1) * (sim.cases_per_pallet + 1))

  @doc "The SSCC of case `c` on pallet `p` (both 1-based)."
  def case_sscc(sim, p, c), do: sscc(sim, (p - 1) * (sim.cases_per_pallet + 1) + c)

  defp sscc(sim, offset) do
    reference = sim.seed * 10_000 + offset
    body = "0" <> @prefix <> String.pad_leading(Integer.to_string(reference), 9, "0")
    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  @doc "The units packed in case `c` of pallet `p`, each with its serial and GS1 string."
  def units(%__MODULE__{} = sim, p, c) do
    for u <- 1..sim.units_per_case do
      serial = serial(sim, p, c, u)

      %{
        index: u,
        serial: serial,
        gtin: sim.gtin,
        batch: sim.batch,
        expiry: sim.expiry,
        element_string: unit_element_string(sim, serial)
      }
    end
  end

  @doc "The GS1 element string printed in a unit's DataMatrix."
  def unit_element_string(sim, serial),
    do:
      "(01)#{sim.gtin}(10)#{sim.batch}(11)#{yymmdd(sim.production)}(17)#{yymmdd(sim.expiry)}(21)#{serial}"

  defp serial(sim, p, c, u) do
    digest = :crypto.hash(:sha256, "#{sim.gtin}|#{sim.batch}|#{p}|#{c}|#{u}")

    digest
    |> :binary.bin_to_list()
    |> Enum.take(12)
    |> Enum.map(&Enum.at(@serial_alphabet, rem(&1, length(@serial_alphabet))))
    |> List.to_string()
  end

  ## Scanning

  @doc """
  What a scan of `code` would resolve to in this consignment: a pallet or
  case SSCC (bare, or as `(00)…` / `00…`), or a unit's element string or
  serial. Returns `{:pallet, p}`, `{:case, p, c}`, `{:unit, p, c, u}` or
  `{:error, reason}`.
  """
  def scan(%__MODULE__{} = sim, code) when is_binary(code) do
    code = code |> String.trim() |> String.replace(~r/\s/, "")
    # A label's DataMatrix reads as a GS-delimited string starting 00 + SSCC.
    sscc =
      case Regex.run(~r/\A\x1D?\(?00\)?(\d{18})(?:\D|\z|\x1D|01)/, code <> "\x1D") do
        [_, sscc] -> sscc
        _ -> code
      end

    cond do
      code == "" -> {:error, :empty}
      Regex.match?(~r/\A\d{18}\z/, sscc) -> scan_sscc(sim, sscc)
      true -> scan_unit(sim, unit_serial(code))
    end
  end

  defp scan_sscc(sim, sscc) do
    cond do
      not Sscc.valid?(sscc) ->
        {:error, :bad_check_digit}

      p = Enum.find(1..sim.pallets, &(pallet_sscc(sim, &1) == sscc)) ->
        {:pallet, p}

      found = find_case(sim, sscc) ->
        found

      true ->
        {:error, :not_in_consignment}
    end
  end

  defp find_case(sim, sscc) do
    Enum.find(
      for(p <- 1..sim.pallets, c <- 1..sim.cases_per_pallet, do: {:case, p, c}),
      fn {:case, p, c} -> case_sscc(sim, p, c) == sscc end
    )
  end

  defp unit_serial(code) do
    case Regex.run(~r/\(21\)([^(]+)/, code) do
      [_, serial] -> serial
      _ -> code
    end
  end

  # Serials are derived, not stored, so finding one means regenerating them.
  # Above 50,000 units that is too slow for a page, so the scan says no.
  defp scan_unit(sim, serial) do
    found =
      if totals(sim).units <= 50_000 do
        Enum.find(
          for(
            p <- 1..sim.pallets,
            c <- 1..sim.cases_per_pallet,
            u <- 1..sim.units_per_case,
            do: {:unit, p, c, u}
          ),
          fn {:unit, p, c, u} -> serial(sim, p, c, u) == serial end
        )
      end

    found || {:error, :not_in_consignment}
  end

  ## Journey

  @doc """
  The stages of the consignment's life, in order, from the point of view of
  `role` (`:manufacturer` or `:distributor`). Each has who acts, what they do,
  what identifiers it creates or reads, and an example EPCIS event.
  """
  def journey(%__MODULE__{} = sim, role) do
    t = totals(sim)
    first_pallet = pallet_sscc(sim, 1)
    first_case = case_sscc(sim, 1, 1)
    first_serial = serial(sim, 1, 1, 1)

    [
      %{
        id: "serialise",
        actor: "Manufacturer",
        you?: role == :manufacturer,
        title: "Serialise the batch",
        summary:
          "Every pack gets a unique serial, printed with GTIN, batch and expiry in a GS1 DataMatrix.",
        creates: "#{fmt(t.units)} serials",
        example: unit_element_string(sim, first_serial),
        event:
          "ObjectEvent"
          |> event("ADD", "commissioning", [sgtin(sim, first_serial)], sim)
          |> at(:manufacturer)
      },
      %{
        id: "pack",
        actor: "Manufacturer",
        you?: role == :manufacturer,
        title: "Pack units into cases",
        summary:
          "#{sim.units_per_case} units go into each case. The case gets its own SSCC, so scanning it stands for everything inside.",
        creates: "#{fmt(t.cases)} case SSCCs",
        example: first_case,
        event: first_case |> aggregation([sgtin(sim, first_serial)], sim) |> at(:manufacturer)
      },
      %{
        id: "palletise",
        actor: "Manufacturer",
        you?: role == :manufacturer,
        title: "Build the pallet",
        summary:
          "#{sim.cases_per_pallet} cases are stacked on each pallet, which gets the SSCC on its logistic label.",
        creates: "#{fmt(t.pallets)} pallet SSCC#{if t.pallets > 1, do: "s"}",
        example: first_pallet,
        event: first_pallet |> aggregation([sscc_uri(first_case)], sim) |> at(:manufacturer)
      },
      %{
        id: "ship",
        actor: "Manufacturer",
        you?: role == :manufacturer,
        title: "Ship and report",
        summary:
          "The pallet leaves the manufacturer's GLN for the distributor's GLN. The shipment is recorded against the pallet SSCC and reported to the regulator (PPB) for track and trace.",
        creates: "1 shipping event",
        example: first_pallet,
        event: shipping(first_pallet, :manufacturer, :distributor, sim)
      },
      %{
        id: "receive",
        actor: "Distributor",
        you?: role == :distributor,
        title: "Scan and receive",
        summary:
          "One scan of the pallet SSCC brings up every case and serial inside. The distributor checks it and receives #{fmt(t.units)} units into stock at its own GLN.",
        creates: "1 receiving event · #{fmt(t.units)} units in stock",
        example: first_pallet,
        event:
          "ObjectEvent"
          |> event("OBSERVE", "receiving", [sscc_uri(first_pallet)], sim)
          |> at(:distributor)
          |> Map.merge(%{
            "sourceList" => [party("source", :manufacturer)],
            "destinationList" => [party("destination", :distributor)]
          })
      },
      %{
        id: "dispatch",
        actor: "Distributor",
        you?: role == :distributor,
        title: "Dispatch to pharmacies",
        summary:
          "The goods now leave from a new location, the distributor's GLN, so every outgoing shipment is scanned again and gets a new SSCC. Ship a whole case under a new label, or break bulk into a smaller shipper. Every pack stays traceable to the patient.",
        creates: "A new SSCC and shipping event per order",
        example: first_case,
        event: shipping(first_case, :distributor, :pharmacy, sim)
      }
    ]
  end

  defp event(type, action, step, epcs, sim) do
    %{
      "type" => type,
      "action" => action,
      "bizStep" => "urn:epcglobal:cbv:bizstep:#{step}",
      "epcList" => epcs,
      "eventTime" => "#{Date.to_iso8601(Date.utc_today())}T09:00:00+03:00",
      "ilmd" => %{"lotNumber" => sim.batch, "itemExpirationDate" => Date.to_iso8601(sim.expiry)},
      "simulated" => true
    }
  end

  # Where an event happened: EPCIS readPoint and bizLocation, as GS1
  # Digital Link URIs for the location's GLN.
  defp at(event, key),
    do:
      Map.merge(event, %{
        "readPoint" => %{"id" => gln_uri(key)},
        "bizLocation" => %{"id" => gln_uri(key)}
      })

  defp party(role, key),
    do: %{"type" => "urn:epcglobal:cbv:sdt:location", role => gln_uri(key)}

  defp gln_uri(key), do: "https://id.gs1.org/414/#{gln_of(key)}"

  defp shipping(sscc, from, to, sim) do
    "ObjectEvent"
    |> event("OBSERVE", "shipping", [sscc_uri(sscc)], sim)
    |> at(from)
    |> Map.merge(%{
      "sourceList" => [party("source", from)],
      "destinationList" => [party("destination", to)]
    })
  end

  defp aggregation(parent, children, sim) do
    "AggregationEvent"
    |> event("ADD", "packing", [], sim)
    |> Map.delete("epcList")
    |> Map.merge(%{"parentID" => sscc_uri(parent), "childEPCs" => children})
  end

  defp sgtin(sim, serial) do
    # GTIN-14 = indicator(1) + company prefix(7, as simulated) + item(5) + check.
    "urn:epc:id:sgtin:#{String.slice(sim.gtin, 1, 7)}.#{String.slice(sim.gtin, 0, 1)}#{String.slice(sim.gtin, 8, 5)}.#{serial}"
  end

  defp sscc_uri(sscc),
    do: "urn:epc:id:sscc:#{@prefix}.#{String.slice(sscc, 0, 1)}#{String.slice(sscc, 8, 9)}"

  ## Dispatch

  @doc """
  Breaking case `c` of pallet `p` to ship `n` packs on their own: the case is
  opened, the first `n` packs are repacked into a new, smaller shipper with
  its own SSCC, and the rest stay in stock. Returns the new shipper, the
  packs moved, what is left, and the track-and-trace events in order.
  """
  def break_bulk(%__MODULE__{} = sim, p, c, n) do
    n = n |> max(1) |> min(sim.units_per_case)
    source = case_sscc(sim, p, c)
    shipper = sscc(sim, 5_000 + (p - 1) * sim.cases_per_pallet + c)
    {picked, left} = sim |> units(p, c) |> Enum.split(n)

    %{
      source_sscc: source,
      new_sscc: shipper,
      picked: picked,
      left: length(left),
      events: reship_events(sim, source, shipper, picked, "Open case #{source}")
    }
  end

  @doc """
  Shipping case `c` of pallet `p` whole, from the distributor to a pharmacy.
  The case stays sealed, but it leaves from a new location, so it is scanned
  and relabelled with a new SSCC for this shipment: the manufacturer's SSCC
  is retired and the same packs are aggregated under the new one.
  """
  def ship_whole_case(%__MODULE__{} = sim, p, c) do
    source = case_sscc(sim, p, c)
    shipper = sscc(sim, 7_000 + (p - 1) * sim.cases_per_pallet + c)
    packs = units(sim, p, c)

    %{
      source_sscc: source,
      new_sscc: shipper,
      packs: length(packs),
      events: reship_events(sim, source, shipper, packs, "Scan case #{source}, retire its SSCC")
    }
  end

  defp reship_events(sim, source, shipper, packs, unpack_note) do
    epcs = Enum.map(packs, &sgtin(sim, &1.serial))

    [
      {"Unpacking", unpack_note, source |> unpack(epcs, sim) |> at(:distributor)},
      {"Packing", "#{length(packs)} packs under new SSCC #{shipper}",
       shipper |> aggregation(epcs, sim) |> at(:distributor)},
      {"Shipping", "SSCC #{shipper} to the pharmacy",
       shipping(shipper, :distributor, :pharmacy, sim)}
    ]
  end

  defp unpack(parent, children, sim) do
    parent
    |> aggregation(children, sim)
    |> Map.merge(%{"action" => "DELETE", "bizStep" => "urn:epcglobal:cbv:bizstep:unpacking"})
  end

  ## Cost

  @doc """
  Token cost of the consignment for an organization of `type` paying for
  `service` (see `ThamaniDawa.Billing.TokenPricing.service/1`), assuming
  `used` units were already charged this year. KES, ex-VAT and incl. VAT, on
  both plans.
  """
  def cost(%__MODULE__{} = sim, type, service, used \\ 0) do
    units = totals(sim).units
    flex = TokenPricing.subtotal(type, service, units, used, :flex)
    prepay = TokenPricing.subtotal(type, service, units, used, :prepay)

    %{
      units: units,
      service: service,
      flex: flex,
      flex_vat: Float.round(flex * (1 + @vat), 2),
      prepay: prepay,
      prepay_vat: Float.round(prepay * (1 + @vat), 2),
      per_unit_flex: if(units > 0, do: flex / units, else: 0.0),
      rates: TokenPricing.rates(type, service, :flex)
    }
  end

  ## Helpers

  defp valid_gtin(gtin, default) do
    real_length? = Regex.match?(~r/\A(\d{8}|\d{12,14})\z/, gtin)
    gtin = String.pad_leading(gtin, 14, "0")

    if real_length? and
         Sscc.mod10_check_digit(String.slice(gtin, 0, 13)) ==
           String.to_integer(String.last(gtin)),
       do: gtin,
       else: default
  end

  defp clean_batch(batch) do
    case batch |> String.trim() |> String.upcase() |> String.replace(~r/[^A-Z0-9\-]/, "") do
      "" -> "SIM#{Date.utc_today().year}A"
      b -> String.slice(b, 0, 20)
    end
  end

  defp blank(nil, default), do: default

  defp blank(value, default) do
    case String.trim(value) do
      "" -> default
      v -> v
    end
  end

  defp int(value, default, min..max//_) do
    case Integer.parse(to_string(value || "")) do
      {n, _} -> n |> max(min) |> min(max)
      :error -> default
    end
  end

  defp parse_date(nil), do: nil

  defp parse_date(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp default_expiry do
    today = Date.utc_today()
    Date.new!(today.year + 2, today.month, 1)
  end

  defp yymmdd(date), do: Calendar.strftime(date, "%y%m%d")

  defp fmt(n), do: n |> Integer.to_string() |> String.replace(~r/\B(?=(\d{3})+\z)/, ",")
end
