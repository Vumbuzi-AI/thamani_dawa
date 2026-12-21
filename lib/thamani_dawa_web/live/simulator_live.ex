defmodule ThamaniDawaWeb.SimulatorLive do
  @moduledoc """
  The Simulator walks a manufacturer or distributor through one sample
  consignment from end to end, before they spend tokens on a real one:
  serial generation, packing into cases, building the pallet, shipping,
  the distributor's receiving scan and dispatch to a pharmacy. Each step
  shows the real artifact (label sheet, case and pallet labels, scan result)
  and the event sent to track and trace. An animated scene plays the whole
  flow. Built on `ThamaniDawa.Simulator`, which stores and sends nothing.
  """
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.SerialLabelComponents, only: [serial_label: 1]

  alias ThamaniDawa.Billing.TokenPricing
  alias ThamaniDawa.{Organizations, Products, Simulator}
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.ManufacturerSsccLive.Label, as: ShipperLabel

  @steps ~w(serialise pack palletise ship receive dispatch)
  @step_beat 4_000
  @voice_beat 7_500

  @impl true
  def mount(_params, _session, %{assigns: %{live_action: :public}} = socket) do
    {:ok,
     socket
     |> assign(:page_title, "Simulator")
     |> assign(:role, :manufacturer)
     |> assign(:public?, true)
     |> assign(:organization, %{name: "Your company"})
     |> assign(:service, :both)
     |> assign(:products, [])
     |> assign(:product_id, nil)
     |> assign_defaults()
     |> put_sim(Simulator.new())}
  end

  def mount(_params, _session, socket) do
    org_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(org_id)

    products =
      org_id
      |> Products.list_products()
      |> Enum.filter(&(is_binary(&1.gtin) and &1.gtin != ""))
      |> Enum.take(200)

    sim =
      case products do
        [product | _] ->
          Simulator.new(%{"product_name" => product_label(product), "gtin" => product.gtin})

        [] ->
          Simulator.new()
      end

    {:ok,
     socket
     |> assign(:page_title, "Simulator")
     |> assign(:role, socket.assigns.live_action)
     |> assign(:public?, false)
     |> assign(:organization, organization)
     |> assign(:service, TokenPricing.service(organization))
     |> assign(:products, products)
     |> assign(:product_id, products |> List.first() |> then(&(&1 && to_string(&1.id))))
     |> assign_defaults()
     |> put_sim(sim)}
  end

  defp assign_defaults(socket) do
    socket
    |> assign(:step, "serialise")
    |> assign(:playing?, false)
    |> assign(:sheet, 1)
    |> assign(:bulk_packs, 6)
    |> assign(:pallet, 1)
    |> assign(:case, 1)
    |> assign(:scan, nil)
    |> assign(:scan_form, to_form(%{"code" => ""}, as: :scan))
    |> assign(:voice?, false)
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{public?: true}} = socket) do
    role = if params["as"] == "distributor", do: :distributor, else: :manufacturer

    if role == socket.assigns.role and socket.assigns[:role_set?] do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> assign(:role, role)
       |> assign(:role_set?, true)
       |> assign(:scan, nil)
       |> put_sim(socket.assigns.sim)}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp put_sim(socket, sim) do
    socket
    |> assign(:sim, sim)
    |> assign(:form, to_form(Simulator.to_params(sim), as: :sim))
    |> assign(:totals, Simulator.totals(sim))
    |> assign(:pallets, Simulator.pallets(sim))
    |> assign(:journey, Simulator.journey(sim, socket.assigns.role))
    |> assign(:cost, Simulator.cost(sim, socket.assigns.role, socket.assigns.service))
  end

  @impl true
  def handle_event("update", %{"sim" => params}, socket) do
    {params, product_id} = apply_product(params, socket)
    sim = Simulator.new(params)
    pallet = min(socket.assigns.pallet, sim.pallets)

    case_index = min(socket.assigns.case || 1, sim.cases_per_pallet)
    sheet = min(socket.assigns.sheet, sim.pallets * sim.cases_per_pallet)

    {:noreply,
     socket
     |> assign(:product_id, product_id)
     |> assign(:pallet, pallet)
     |> assign(:case, case_index)
     |> assign(:sheet, sheet)
     |> assign(:scan, nil)
     |> put_sim(sim)}
  end

  def handle_event("step", %{"tab" => step}, socket) do
    step = if step in @steps or step == "cost", do: step, else: "serialise"
    {:noreply, socket |> assign(:playing?, false) |> go(step)}
  end

  def handle_event("play", _params, socket) do
    Process.send_after(self(), :advance, beat(socket))
    {:noreply, socket |> assign(:playing?, true) |> go("serialise")}
  end

  def handle_event("pause", _params, socket), do: {:noreply, assign(socket, :playing?, false)}

  def handle_event("voice", _params, socket),
    do: {:noreply, assign(socket, :voice?, !socket.assigns.voice?)}

  def handle_event("bulk", %{"bulk" => %{"packs" => packs}}, socket) do
    n =
      case Integer.parse(packs) do
        {n, _} -> n |> max(1) |> min(socket.assigns.sim.units_per_case)
        :error -> socket.assigns.bulk_packs
      end

    {:noreply, assign(socket, :bulk_packs, n)}
  end

  def handle_event("sheet", %{"index" => index}, socket) do
    sheets = socket.assigns.sim.pallets * socket.assigns.sim.cases_per_pallet
    {:noreply, assign(socket, :sheet, index |> String.to_integer() |> max(1) |> min(sheets))}
  end

  def handle_event("pallet", %{"index" => index}, socket) do
    p = index |> String.to_integer() |> max(1) |> min(socket.assigns.sim.pallets)
    {:noreply, socket |> assign(:pallet, p) |> assign(:case, 1)}
  end

  def handle_event("case", %{"index" => index}, socket) do
    c = index |> String.to_integer() |> max(1) |> min(socket.assigns.sim.cases_per_pallet)
    {:noreply, assign(socket, :case, c)}
  end

  def handle_event("scan", %{"scan" => %{"code" => code}}, socket),
    do: {:noreply, run_scan(socket, code)}

  def handle_event("sample_scan", %{"step" => kind}, socket) do
    sim = socket.assigns.sim

    code =
      case kind do
        "pallet" -> Simulator.pallet_sscc(sim, 1)
        "case" -> Simulator.case_sscc(sim, 1, min(2, sim.cases_per_pallet))
        _unit -> sim |> Simulator.units(1, 1) |> List.last() |> Map.fetch!(:element_string)
      end

    {:noreply, run_scan(socket, code)}
  end

  @impl true
  def handle_info(:advance, %{assigns: %{playing?: true, step: step}} = socket) do
    case Enum.drop_while(@steps, &(&1 != step)) do
      [_current, next | _] ->
        Process.send_after(self(), :advance, beat(socket))
        {:noreply, go(socket, next)}

      _last ->
        {:noreply, assign(socket, :playing?, false)}
    end
  end

  def handle_info(:advance, socket), do: {:noreply, socket}

  # Narration needs longer on each step than the silent animation.
  defp beat(socket), do: if(socket.assigns.voice?, do: @voice_beat, else: @step_beat)

  # Arriving at the receiving step shows the distributor's scan of pallet 1.
  defp go(socket, "receive") do
    socket = assign(socket, :step, "receive")

    if socket.assigns.scan,
      do: socket,
      else: run_scan(socket, Simulator.pallet_sscc(socket.assigns.sim, 1))
  end

  defp go(socket, step), do: assign(socket, :step, step)

  defp run_scan(socket, code) do
    sim = socket.assigns.sim
    result = Simulator.scan(sim, code)

    socket =
      case result do
        {:pallet, p} -> assign(socket, pallet: p, case: 1)
        {:case, p, c} -> assign(socket, pallet: p, case: c)
        {:unit, p, c, _u} -> assign(socket, pallet: p, case: c)
        _ -> socket
      end

    socket
    |> assign(:scan_form, to_form(%{"code" => code}, as: :scan))
    |> assign(:scan, {code, result})
  end

  defp apply_product(params, socket) do
    selected = params["product_id"]

    if selected && selected != socket.assigns.product_id do
      case Enum.find(socket.assigns.products, &(to_string(&1.id) == selected)) do
        nil ->
          demo = Simulator.demo_product()
          {Map.merge(params, %{"product_name" => demo.name, "gtin" => demo.gtin}), selected}

        product ->
          {Map.merge(params, %{"product_name" => product_label(product), "gtin" => product.gtin}),
           selected}
      end
    else
      {params, socket.assigns.product_id}
    end
  end

  # What the narrator reads for the current step.
  defp narration("cost", _stage, _no, cost) do
    "Cost. #{fmt(cost.units)} #{plural(cost.units, "pack")} come to #{money(cost.flex)} shillings in tokens, before VAT. Nothing is charged in the simulator."
  end

  defp narration(_step, nil, _no, _cost), do: ""

  defp narration(_step, stage, no, _cost) do
    "Step #{(no || 0) + 1} of 6. #{stage.actor}. #{stage.title}. #{stage.summary}"
  end

  defp product_label(product), do: product.brand_name || product.generic_name || "Product"

  defp base_path(:manufacturer), do: ~p"/manufacturer/simulator"
  defp base_path(:distributor), do: ~p"/distributor/simulator"

  @impl true
  def render(%{public?: true} = assigns) do
    ~H"""
    <Layouts.contact flash={@flash} current="simulator">
      <div class="td-page td-sim-public">
        <.page {assigns} />
      </div>
    </Layouts.contact>
    """
  end

  def render(assigns) do
    ~H"""
    <%= if @role == :manufacturer do %>
      <Layouts.manufacturer_shell
        flash={@flash}
        current_scope={@current_scope}
        current_path={base_path(@role)}
      >
        <.page {assigns} />
      </Layouts.manufacturer_shell>
    <% else %>
      <Layouts.distributor_shell
        flash={@flash}
        current_scope={@current_scope}
        current_path={base_path(@role)}
      >
        <.page {assigns} />
      </Layouts.distributor_shell>
    <% end %>
    """
  end

  defp page(assigns) do
    current_pallet = Enum.at(assigns.pallets, assigns.pallet - 1)
    stage = Enum.find(assigns.journey, &(&1.id == assigns.step))

    assigns =
      assigns
      |> assign(:steps, @steps)
      |> assign(:current_pallet, current_pallet)
      |> assign(:stage, stage)
      |> assign(:stage_no, Enum.find_index(@steps, &(&1 == assigns.step)))
      |> assign(:units, Simulator.units(assigns.sim, assigns.pallet, assigns.case || 1))

    ~H"""
    <section class="td-recipe td-sim" id="simulator">
      <.td_page_header
        id="simulator-header"
        title="Simulator"
        subtitle="Follow one sample shipment from serial numbers to the patient. Nothing is saved, sent or charged."
      >
        <:actions>
          <.td_button
            :if={!@playing?}
            id="sim-play"
            variant="primary"
            glyph="play"
            label="Play the whole flow"
            phx-click="play"
          />
          <.td_button :if={@playing?} id="sim-pause" glyph="pause" label="Pause" phx-click="pause" />
          <.td_button
            id="sim-voice-toggle"
            glyph={if(@voice?, do: "speaker-high", else: "speaker-slash")}
            label={if(@voice?, do: "Voice on", else: "Listen")}
            tip="Read each step aloud"
            aria-pressed={to_string(@voice?)}
            phx-click="voice"
          />
          <.td_button
            :if={@public?}
            id="sim-signup"
            variant="primary"
            label="Create an account"
            href={~p"/signup"}
          />
        </:actions>
      </.td_page_header>

      <span
        id="sim-narrator"
        hidden
        phx-hook=".Narrator"
        data-on={to_string(@voice?)}
        data-say={narration(@step, @stage, @stage_no, @cost)}
      ></span>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".Narrator">
        export default {
          mounted() {
            this.said = null
            // Chrome loads its voices after the page; until then getVoices()
            // is empty and the default (often male) voice would be used.
            if (window.speechSynthesis) {
              window.speechSynthesis.onvoiceschanged = () => {
                this.said = null
                this.speak()
              }
            }
            this.speak()
          },
          updated() {
            this.speak()
          },
          destroyed() {
            if (window.speechSynthesis) window.speechSynthesis.onvoiceschanged = null
            if (window.speechSynthesis) window.speechSynthesis.cancel()
          },
          // Best natural-sounding female English voices first. Browsers don't
          // expose gender, so this ranks voices by name: Edge's neural voices,
          // Chrome's Google voice, then Apple's premium/enhanced voices.
          pickVoice(synth) {
            const voices = synth.getVoices().filter(v => /^en[-_]/i.test(v.lang))
            const ranked = [
              /Sonia Online \(Natural\)/i,
              /Libby Online \(Natural\)/i,
              /Jenny Online \(Natural\)/i,
              /Aria Online \(Natural\)/i,
              /^Google UK English Female$/i,
              /^Serena \((Premium|Enhanced)\)/i,
              /^Kate \((Premium|Enhanced)\)/i,
              /^Samantha \((Premium|Enhanced)\)/i,
              /^Karen \((Premium|Enhanced)\)/i,
              /^Serena\b/i,
              /^Samantha\b/i,
              /^Karen\b/i,
              /^Kate\b/i,
              /^Moira\b/i,
              /Microsoft (Hazel|Susan|Zira)/i,
              /female/i
            ]
            for (const pattern of ranked) {
              const match = voices.find(v => pattern.test(v.name))
              if (match) return match
            }
            return voices.find(v => /^en[-_](KE|GB|US)/i.test(v.lang))
          },
          speak() {
            const synth = window.speechSynthesis
            if (!synth) return
            const on = this.el.dataset.on === "true"
            const say = this.el.dataset.say
            if (!on) {
              synth.cancel()
              this.said = null
              return
            }
            if (say === this.said) return
            this.said = say
            synth.cancel()
            const utterance = new SpeechSynthesisUtterance(say)
            const voice = this.pickVoice(synth)
            if (voice) utterance.voice = voice
            utterance.lang = voice ? voice.lang : "en-GB"
            utterance.rate = 1.2
            utterance.pitch = 1.1
            synth.speak(utterance)
          }
        }
      </script>

      <nav :if={@public?} id="sim-roles" class="td-tabs" aria-label="Who you are">
        <.td_tab
          id="sim-as-manufacturer"
          label="I am a manufacturer"
          active={@role == :manufacturer}
          patch={~p"/simulator"}
        />
        <.td_tab
          id="sim-as-distributor"
          label="I am a distributor"
          active={@role == :distributor}
          patch={~p"/simulator?as=distributor"}
        />
      </nav>

      <.form for={@form} id="sim-form" phx-change="update" class="td-sim-setup">
        <div class="td-sim-setup-what">
          <.td_select
            :if={@products != []}
            id="sim-product"
            name="sim[product_id]"
            label="Product"
            value={@product_id}
            options={
              Enum.map(@products, &{product_label(&1), to_string(&1.id), &1.gtin}) ++
                [{"Demo product", "demo", Simulator.demo_product().gtin}]
            }
          />
          <.td_input
            :if={@products == []}
            field={@form[:product_name]}
            label="Product"
            phx-debounce="300"
          />
          <input
            :if={@products != []}
            type="hidden"
            name="sim[product_name]"
            value={@sim.product_name}
          />
          <input type="hidden" name="sim[gtin]" value={@sim.gtin} />
          <.td_input field={@form[:batch]} label="Batch" phx-debounce="300" />
          <.td_select
            id="sim-expiry"
            name="sim[expiry]"
            label="Expiry"
            value={Date.to_iso8601(@sim.expiry)}
            options={expiry_options(@sim.expiry)}
          />
        </div>
        <div class="td-sim-setup-how" aria-label="Packing plan">
          <.td_input
            field={@form[:units_per_case]}
            type="number"
            label="Packs per case"
            min="1"
            max="1000"
            phx-debounce="300"
          />
          <span class="td-sim-times" aria-hidden="true">×</span>
          <.td_input
            field={@form[:cases_per_pallet]}
            type="number"
            label="Cases per pallet"
            min="1"
            max="120"
            phx-debounce="300"
          />
          <span class="td-sim-times" aria-hidden="true">×</span>
          <.td_input
            field={@form[:pallets]}
            type="number"
            label="Pallets"
            min="1"
            max="10"
            phx-debounce="300"
          />
          <div class="td-sim-total" id="sim-total-units">
            <span>= {fmt(@totals.units)} {plural(@totals.units, "pack")}</span>
            <span class="td-sub" id="sim-total-cost">KES {money(@cost.flex)} in tokens</span>
          </div>
        </div>
      </.form>

      <.scene
        step={@step}
        stage_no={@stage_no}
        totals={@totals}
        playing?={@playing?}
        role={@role}
      />

      <nav id="sim-steps" class="td-tabs td-sim-steps" aria-label="Steps">
        <.td_tab
          :for={{key, i} <- Enum.with_index(@steps, 1)}
          id={"sim-tab-#{key}"}
          label={"#{i}. #{step_name(key)}"}
          active={@step == key}
          phx-click="step"
          phx-value-tab={key}
        />
        <.td_tab
          id="sim-tab-cost"
          label="Cost"
          active={@step == "cost"}
          phx-click="step"
          phx-value-tab="cost"
        />
      </nav>

      <div :if={@stage} id={"sim-stage-#{@step}"} class="td-sim-stage">
        <div class="td-sim-stage-main">
          <div class="td-sim-stage-head">
            <.td_badge
              tone={if(@stage.you?, do: "info", else: "neutral")}
              label={if(@stage.you?, do: "You · #{@stage.actor}", else: @stage.actor)}
            />
            <h2>{@stage.title}</h2>
            <p>{@stage.summary}</p>
          </div>
          <.stage_body {assigns} />
        </div>
        <.tnt_event
          :if={@step != "dispatch"}
          stage={@stage}
          totals={@totals}
          sim={@sim}
        />
        <.tnt_events
          :if={@step == "dispatch"}
          sim={@sim}
          pallet={@pallet}
          case_index={@case}
          bulk_packs={@bulk_packs}
        />
      </div>

      <div :if={@step == "cost"} id="sim-cost" class="td-sim-panel">
        <p class="td-sim-lead">
          {fmt(@cost.units)} {plural(@cost.units, "pack")} at {if(@public?, do: "list", else: "your")} prices for {service_label(
            @service
          )}. Nothing is charged here.
        </p>
        <div class="td-sim-cost">
          <.td_key_value label="Flex, ex-VAT" value={"KES " <> money(@cost.flex)} />
          <.td_key_value label="Flex, incl. 16% VAT" value={"KES " <> money(@cost.flex_vat)} />
          <.td_key_value label="Prepay, ex-VAT" value={"KES " <> money(@cost.prepay)} />
          <.td_key_value label="Per pack" value={"KES " <> rate(@cost.per_unit_flex)} />
        </div>
        <div class="td-list-table">
          <table class="td-rows" id="sim-rates">
            <thead>
              <tr>
                <th>Packs this year</th>
                <th>Flex rate per pack</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={{band, from, upper, r} <- bands(@cost.rates)} id={"sim-rate-#{band}"}>
                <td>{band_label(from, upper)}</td>
                <td class="is-num">KES {rate(r)}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p class="td-sim-note td-sub">
          Rates drop as your yearly volume grows, like tax bands. This estimate assumes these are your first packs this year. You are charged only when track and trace accepts the event.
        </p>
      </div>

      <div :if={@public?} id="sim-cta" class="td-sim-cta">
        <div>
          <h2>Ready to do this with your own products?</h2>
          <p>
            Create an account with your GS1 member key. Your simulator then uses your products and your prices.
          </p>
        </div>
        <div class="td-sim-cta-actions">
          <.td_button href={~p"/contact"} label="Book a walkthrough" />
          <.td_button
            id="sim-cta-signup"
            variant="primary"
            href={~p"/signup"}
            label="Get compliant"
          />
        </div>
      </div>
    </section>
    """
  end

  ## Stage bodies

  defp stage_body(%{step: "serialise"} = assigns) do
    sheets = assigns.sim.pallets * assigns.sim.cases_per_pallet
    p = div(assigns.sheet - 1, assigns.sim.cases_per_pallet) + 1
    c = rem(assigns.sheet - 1, assigns.sim.cases_per_pallet) + 1

    assigns =
      assign(assigns, sheets: sheets, sheet_units: Simulator.units(assigns.sim, p, c))

    ~H"""
    <div class="td-sim-sheet-bar">
      <span>
        <strong>{fmt(@totals.units)} serials</strong>
        printed on {@sheets} label {plural(@sheets, "sheet")} of {@sim.units_per_case}.
      </span>
      <div class="td-sim-pager">
        <.td_button
          id="sim-sheet-prev"
          glyph="arrow-left"
          label="Previous"
          disabled={@sheet == 1}
          phx-click="sheet"
          phx-value-index={@sheet - 1}
        />
        <span class="td-sub">Sheet {@sheet} of {@sheets}</span>
        <.td_button
          id="sim-sheet-next"
          label="Next"
          disabled={@sheet == @sheets}
          phx-click="sheet"
          phx-value-index={@sheet + 1}
        />
      </div>
    </div>
    <div class="td-sim-sheet" id="sim-label-sheet">
      <.serial_label
        :for={u <- @sheet_units}
        id={"sim-sheet-#{@sheet}-#{u.serial}"}
        product={%{name: @sim.product_name, gtin: @sim.gtin}}
        batch={%{batch_no: @sim.batch, production_date: @sim.production, expiry_date: @sim.expiry}}
        serial={%{serial: u.serial}}
      />
    </div>
    """
  end

  defp stage_body(%{step: "pack"} = assigns) do
    ~H"""
    <div class="td-sim-split">
      <figure class="td-sim-label-fig" id="sim-case-label">
        <ShipperLabel.sheet
          sscc={case_record(@sim, @pallet, @case, @organization, @role)}
          product_name={@sim.product_name}
          id_prefix="sim-case"
        />
        <figcaption>
          Case {@case} label. Its SSCC now stands for the {@sim.units_per_case} packs beside it.
        </figcaption>
      </figure>
      <.case_browser sim={@sim} pallet={@current_pallet} case_index={@case} units={@units} />
    </div>
    """
  end

  defp stage_body(%{step: "palletise"} = assigns) do
    ~H"""
    <div :if={@sim.pallets > 1} class="td-sim-toolbar" role="group" aria-label="Pallet">
      <.td_button
        :for={p <- 1..@sim.pallets}
        id={"sim-pallet-#{p}"}
        variant={if(p == @pallet, do: "primary", else: "secondary")}
        label={"Pallet #{p}"}
        phx-click="pallet"
        phx-value-index={p}
      />
    </div>
    <div class="td-sim-split">
      <figure class="td-sim-label-fig" id="sim-pallet-label">
        <PalletLabel.sheet
          pallet={pallet_record(@sim, @current_pallet, @organization, @role)}
          id_prefix="sim-pallet"
        />
        <figcaption>
          Pallet {@pallet} label. One scan of it stands for every case and pack on the pallet.
        </figcaption>
      </figure>
      <div class="td-list-table td-sim-scroll">
        <table class="td-rows" id="sim-cases">
          <thead>
            <tr>
              <th>Case</th>
              <th>SSCC</th>
              <th>Packs</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={c <- @current_pallet.cases} id={"sim-case-#{c.index}"}>
              <td>Case {c.index}</td>
              <td class="td-mono">{c.sscc}</td>
              <td class="is-num">{@sim.units_per_case}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp stage_body(%{step: "ship"} = assigns) do
    ~H"""
    <div class="td-sim-ship" id="sim-shipment">
      <.td_route
        id="sim-route"
        from_name={parties(@organization, @role).from_company_name}
        from_gln={parties(@organization, @role).from_gln}
        to_name={parties(@organization, @role).to_company_name}
        to_gln={parties(@organization, @role).to_gln}
      />
      <div class="td-sim-cost">
        <.td_key_value label="Order" value={@sim.order_number} mono />
        <.td_key_value label="Pallets" value={fmt(@totals.pallets)} />
        <.td_key_value label="Cases" value={fmt(@totals.cases)} />
        <.td_key_value label="Packs" value={fmt(@totals.units)} />
      </div>
      <div class="td-list-table">
        <table class="td-rows" id="sim-ship-pallets">
          <thead>
            <tr>
              <th>Pallet</th>
              <th>SSCC</th>
              <th>Cases</th>
              <th>Packs</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={p <- @pallets} id={"sim-ship-pallet-#{p.index}"}>
              <td>Pallet {p.index}</td>
              <td class="td-mono">{p.sscc}</td>
              <td class="is-num">{length(p.cases)}</td>
              <td class="is-num">{fmt(length(p.cases) * @sim.units_per_case)}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp stage_body(%{step: "receive"} = assigns) do
    ~H"""
    <p :if={@role == :manufacturer} class="td-sim-lead">
      This is your distributor's Receive screen when your pallet arrives. Try it yourself.
    </p>
    <.form for={@scan_form} id="sim-scan-form" phx-submit="scan" class="td-sim-scan-form">
      <.td_input
        field={@scan_form[:code]}
        label="Scan a label or type a code"
        autocomplete="off"
        placeholder="Pallet SSCC, case SSCC or pack DataMatrix"
      />
      <.td_button id="sim-scan-submit" type="submit" variant="primary" label="Scan" />
    </.form>
    <div class="td-sim-scan-samples">
      <span class="td-sub">Or try</span>
      <.td_button
        id="sim-sample-pallet"
        label="Pallet label"
        phx-click="sample_scan"
        phx-value-step="pallet"
      />
      <.td_button
        id="sim-sample-case"
        label="Case label"
        phx-click="sample_scan"
        phx-value-step="case"
      />
      <.td_button
        id="sim-sample-unit"
        label="Pack label"
        phx-click="sample_scan"
        phx-value-step="unit"
      />
    </div>
    <div :if={@scan} id="sim-scan-result">
      <.scan_result
        result={elem(@scan, 1)}
        sim={@sim}
        role={@role}
        pallet={@current_pallet}
        case_index={@case}
        units={@units}
      />
    </div>
    """
  end

  defp stage_body(%{step: "dispatch"} = assigns) do
    bulk =
      Simulator.break_bulk(assigns.sim, assigns.pallet, assigns.case, assigns.bulk_packs)

    assigns =
      assign(assigns,
        bulk: bulk,
        whole: Simulator.ship_whole_case(assigns.sim, assigns.pallet, assigns.case),
        bulk_form: to_form(%{"packs" => to_string(length(bulk.picked))}, as: :bulk)
      )

    ~H"""
    <div class="td-sim-dispatch">
      <section class="td-sim-lane" id="sim-dispatch-whole">
        <header>
          <span class="td-sim-lane-no">A</span>
          <div>
            <h3>Ship a whole case</h3>
            <p class="td-sub">
              The case stays sealed, but it now leaves from your warehouse, a new location with its own GLN. Scan it again: the manufacturer's SSCC is retired and the case gets a new SSCC label for this shipment, covering the same {@whole.packs} packs.
            </p>
          </div>
        </header>
        <div class="td-sim-flow">
          <div class="td-sim-flow-box">
            <.td_icon name="package" />
            <span>Case {@case} scanned</span>
            <span class="td-mono td-sub td-sim-retired">{@whole.source_sscc}</span>
            <span class="td-sub">Manufacturer's SSCC</span>
          </div>
          <.td_icon name="arrow-right" class="td-sim-flow-arrow" />
          <div class="td-sim-flow-box is-new" id="sim-whole-new">
            <.td_icon name="package" />
            <span>New SSCC label</span>
            <span class="td-mono td-sub">{@whole.new_sscc}</span>
            <span class="td-sub">{@whole.packs} packs, still sealed</span>
          </div>
          <.td_icon name="arrow-right" class="td-sim-flow-arrow" />
          <div class="td-sim-flow-box">
            <.td_icon name="first-aid-kit" />
            <span>Pharmacy</span>
            <span class="td-sub">Scans the new label</span>
          </div>
        </div>
      </section>

      <section class="td-sim-lane" id="sim-dispatch-bulk">
        <header>
          <span class="td-sim-lane-no">B</span>
          <div>
            <h3>Break bulk into a smaller shipper</h3>
            <p class="td-sub">
              The order needs fewer packs than a case holds. Scan and open the case, pick the packs, and give them a new shipper with its own SSCC.
            </p>
          </div>
        </header>
        <.form for={@bulk_form} id="sim-bulk-form" phx-change="bulk" class="td-sim-bulk-form">
          <.td_input
            id="sim-bulk-packs"
            field={@bulk_form[:packs]}
            type="number"
            label="Packs for this order"
            min="1"
            max={@sim.units_per_case}
            phx-debounce="200"
          />
        </.form>
        <div class="td-sim-flow">
          <div class="td-sim-flow-box">
            <.td_icon name="package" />
            <span>Case {@case} opened</span>
            <span class="td-mono td-sub">{@bulk.source_sscc}</span>
            <span class="td-sub">{@bulk.left} packs stay in stock</span>
          </div>
          <.td_icon name="arrow-right" class="td-sim-flow-arrow" />
          <div class="td-sim-flow-box is-new" id="sim-bulk-new">
            <.td_icon name="package" />
            <span>New shipper</span>
            <span class="td-mono td-sub">{@bulk.new_sscc}</span>
            <span class="td-sub">{length(@bulk.picked)} packs</span>
          </div>
          <.td_icon name="arrow-right" class="td-sim-flow-arrow" />
          <div class="td-sim-flow-box">
            <.td_icon name="first-aid-kit" />
            <span>Pharmacy</span>
            <span class="td-sub">Scans the new label</span>
          </div>
        </div>
        <div class="td-sim-split">
          <figure class="td-sim-label-fig" id="sim-bulk-label">
            <ShipperLabel.sheet
              sscc={bulk_record(@sim, @bulk, @organization, @role)}
              product_name={@sim.product_name}
              id_prefix="sim-bulk"
            />
            <figcaption>The new shipper's label, printed when the packs are repacked.</figcaption>
          </figure>
          <div class="td-list-table td-sim-scroll">
            <table class="td-rows" id="sim-bulk-packs-table">
              <thead>
                <tr>
                  <th>Pack</th>
                  <th>DataMatrix</th>
                  <th>Serial</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={u <- @bulk.picked} id={"sim-bulk-unit-#{u.index}"}>
                  <td class="is-num">{u.index}</td>
                  <td>
                    <canvas
                      id={"sim-bulk-dm-#{u.serial}"}
                      class="td-sim-dm"
                      phx-hook="DataMatrix"
                      phx-update="ignore"
                      data-gs1-text={u.element_string}
                    ></canvas>
                  </td>
                  <td class="td-mono">{u.serial}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      </section>
    </div>
    """
  end

  # The repacked shipper, shaped like a ShipperSscc row: sent from the
  # distributor to a pharmacy.
  defp bulk_record(sim, bulk, organization, role) do
    from = %{
      from_company_name:
        if(role == :distributor, do: organization.name, else: "Your distributor"),
      from_gln: Simulator.gln_of(:distributor)
    }

    Map.merge(from, %{
      id: "bulk",
      code: bulk.new_sscc,
      gtin: sim.gtin,
      batch: sim.batch,
      expiry_date: sim.expiry,
      production_date: sim.production,
      count_of_trade_items: length(bulk.picked),
      order_number: sim.order_number <> "-P1",
      from_address: nil,
      to_company_name: "Pharmacy",
      to_address: "Their branch address",
      to_gln: Simulator.gln_of(:pharmacy),
      pallet: nil
    })
  end

  ## Track and trace event panel

  attr :stage, :map, required: true
  attr :totals, :map, required: true
  attr :sim, :any, required: true

  defp tnt_event(assigns) do
    assigns =
      assign(assigns,
        event_kind: tnt_kind(assigns.stage.id),
        count: tnt_count(assigns.stage.id, assigns.totals, assigns.sim),
        where: tnt_where(assigns.stage.id)
      )

    ~H"""
    <aside class="td-sim-tnt" id="sim-tnt" aria-label="Event sent to track and trace">
      <span class="td-sub">Sent to PPB track and trace</span>
      <strong>{@event_kind}</strong>
      <div class="td-sim-tnt-row">
        <span class="td-sub">Event</span><span class="td-mono">{@stage.event["type"]}</span>
      </div>
      <div class="td-sim-tnt-row">
        <span class="td-sub">Covers</span><span>{@count}</span>
      </div>
      <div :for={{label, gln} <- @where} class="td-sim-tnt-row">
        <span class="td-sub">{label}</span><span class="td-mono">GLN {gln}</span>
      </div>
      <div class="td-sim-tnt-row">
        <span class="td-sub">Status</span><.td_badge tone="success" label="Accepted (simulated)" />
      </div>
      <details class="td-sim-event">
        <summary>Show the event</summary>
        <pre phx-no-curly-interpolation><%= Jason.encode!(@stage.event, pretty: true) %></pre>
      </details>
    </aside>
    """
  end

  attr :sim, :any, required: true
  attr :pallet, :integer, required: true
  attr :case_index, :integer, required: true
  attr :bulk_packs, :integer, required: true

  defp tnt_events(assigns) do
    bulk =
      Simulator.break_bulk(assigns.sim, assigns.pallet, assigns.case_index, assigns.bulk_packs)

    whole = Simulator.ship_whole_case(assigns.sim, assigns.pallet, assigns.case_index)

    assigns =
      assign(assigns,
        groups: [
          {"A. Whole case, new SSCC", whole.events},
          {"B. Break bulk", bulk.events}
        ]
      )

    ~H"""
    <aside class="td-sim-tnt" id="sim-tnt" aria-label="Events sent to track and trace">
      <span class="td-sub">Sent to PPB track and trace</span>
      <div :for={{group, events} <- @groups} class="td-sim-tnt-group">
        <strong>{group}</strong>
        <details :for={{kind, what, event} <- events} class="td-sim-event">
          <summary>
            <span>{kind}</span>
            <.td_badge tone="success" label="Accepted" />
          </summary>
          <span class="td-sub">{what}</span>
          <pre phx-no-curly-interpolation><%= Jason.encode!(event, pretty: true) %></pre>
        </details>
      </div>
    </aside>
    """
  end

  defp tnt_kind("serialise"), do: "Commissioning"
  defp tnt_kind("pack"), do: "Packing: packs into cases"
  defp tnt_kind("palletise"), do: "Packing: cases onto pallets"
  defp tnt_kind("ship"), do: "Shipping"
  defp tnt_kind("receive"), do: "Receiving"
  defp tnt_kind("dispatch"), do: "Shipping to pharmacy"

  defp tnt_count("serialise", t, _sim), do: "#{fmt(t.units)} serials"
  defp tnt_count("pack", t, sim), do: "#{fmt(t.cases)} cases of #{sim.units_per_case} packs"
  defp tnt_count("palletise", t, _sim), do: "#{t.pallets} #{plural(t.pallets, "pallet")}"
  defp tnt_count("ship", t, _sim), do: "#{t.pallets} #{plural(t.pallets, "pallet")} SSCC"
  defp tnt_count("receive", t, _sim), do: "#{fmt(t.units)} packs into stock"
  defp tnt_count("dispatch", _t, _sim), do: "Each order"

  defp tnt_where(step) when step in ~w(serialise pack palletise),
    do: [{"Location", Simulator.gln_of(:manufacturer)}]

  defp tnt_where("ship"),
    do: [{"From", Simulator.gln_of(:manufacturer)}, {"To", Simulator.gln_of(:distributor)}]

  defp tnt_where("receive"),
    do: [{"Location", Simulator.gln_of(:distributor)}]

  defp tnt_where(_step), do: []

  defp step_name("serialise"), do: "Serials"
  defp step_name("pack"), do: "Pack cases"
  defp step_name("palletise"), do: "Build pallet"
  defp step_name("ship"), do: "Ship"
  defp step_name("receive"), do: "Receive"
  defp step_name("dispatch"), do: "Dispatch"

  defp expiry_options(current) do
    today = Date.utc_today()
    first = Date.new!(today.year, today.month, 1)

    months =
      for n <- 6..60//1 do
        date = Date.shift(first, month: n)
        {Calendar.strftime(date, "%b %Y"), Date.to_iso8601(date)}
      end

    if Enum.any?(months, &(elem(&1, 1) == Date.to_iso8601(current))),
      do: months,
      else: [{Calendar.strftime(current, "%-d %b %Y"), Date.to_iso8601(current)} | months]
  end

  ## The animated scene

  # Stations along the road, x in the 1320-wide viewBox.
  @stations [
    {"serialise", 100, "Print serials"},
    {"pack", 290, "Pack cases"},
    {"palletise", 480, "Build pallet"},
    {"ship", 690, "On the road"},
    {"receive", 900, "Distributor"},
    {"dispatch", 1100, "Pharmacy"}
  ]

  attr :step, :string, required: true
  attr :stage_no, :any, required: true
  attr :totals, :map, required: true
  attr :playing?, :boolean, required: true
  attr :role, :atom, required: true

  defp scene(assigns) do
    no = assigns.stage_no || 5
    x = @stations |> Enum.at(no) |> elem(1)

    assigns =
      assign(assigns,
        stations: @stations,
        no: no,
        x: x,
        carrier: Enum.at(~w(sheet box pallet truck truck van), no),
        glns: Simulator.locations() |> Map.new(fn {k, v} -> {k, v.gln} end)
      )

    ~H"""
    <figure
      id="sim-scene"
      class={["td-sim-scene", @playing? && "is-playing"]}
      aria-label={"Step #{@no + 1} of 6"}
    >
      <svg viewBox="0 0 1320 246" role="img" aria-hidden="true">
        <%!-- Track and trace cloud --%>
        <g transform="translate(660 52)">
          <g class="td-sim-cloud">
            <path d="M-90 22 a20 20 0 0 1 16-36 a32 32 0 0 1 54-22 a34 34 0 0 1 60 8 a22 22 0 0 1 36 24 a18 18 0 0 1 14 26 z" />
            <text y="-3" text-anchor="middle">PPB track &amp; trace</text>
            <text y="13" text-anchor="middle" class="td-sim-cloud-count">
              {@no + 1} of 6 events received
            </text>
          </g>
        </g>
        <line
          :for={sx <- Enum.map(@stations, &elem(&1, 1))}
          class="td-sim-uplink"
          x1={sx}
          y1="118"
          x2="660"
          y2="74"
        />

        <%!-- Road --%>
        <line class="td-sim-road" x1="30" y1="186" x2="1290" y2="186" />
        <line class="td-sim-road-dash" x1="30" y1="186" x2="1290" y2="186" />

        <%!-- Stations --%>
        <g
          :for={{{id, sx, label}, i} <- Enum.with_index(@stations)}
          class={[
            "td-sim-station",
            i < @no && "is-done",
            i == @no && "is-current"
          ]}
          transform={"translate(#{sx} 150)"}
        >
          <.station_icon id={id} />
          <text y="58" text-anchor="middle" class="td-sim-station-label">{label}</text>
        </g>
        <g transform="translate(1270 150)" class="td-sim-station">
          <circle cx="0" cy="-8" r="7" />
          <path d="M-9 14 q9 -18 18 0 z" />
          <text y="58" text-anchor="middle" class="td-sim-station-label">Patient</text>
        </g>

        <%!-- Each place the goods are handled is a GS1 location with a GLN --%>
        <g class="td-sim-gln" id="sim-gln-manufacturer">
          <path d="M60 214 V220 H520 V214" />
          <text x="290" y="234" text-anchor="middle">
            Manufacturer site · GLN {@glns.manufacturer}
          </text>
        </g>
        <g class="td-sim-gln is-muted">
          <text x="690" y="234" text-anchor="middle">In transit · SSCC only</text>
        </g>
        <g class="td-sim-gln" id="sim-gln-distributor">
          <text x="900" y="234" text-anchor="middle">GLN {@glns.distributor}</text>
        </g>
        <g class="td-sim-gln" id="sim-gln-pharmacy">
          <text x="1100" y="234" text-anchor="middle">GLN {@glns.pharmacy}</text>
        </g>

        <%!-- The goods, gliding from station to station --%>
        <g class="td-sim-carrier" style={"transform: translateX(#{@x}px)"}>
          <.carrier kind={@carrier} />
        </g>

        <%!-- This step's event, flying up to track and trace --%>
        <g
          id={"sim-packet-#{@step}"}
          class="td-sim-packet"
          style={"--from-x: #{@x}px"}
        >
          <rect x="-11" y="-8" width="22" height="16" rx="3" />
          <path d="M-11 -7 L0 2 L11 -7" />
        </g>
      </svg>
      <figcaption>
        <span class="td-sim-scene-count">{fmt(@totals.units)} packs</span>
        <span>·</span>
        <span>{fmt(@totals.cases)} {plural(@totals.cases, "case")}</span>
        <span>·</span>
        <span>{@totals.pallets} {plural(@totals.pallets, "pallet")}</span>
      </figcaption>
      <dl class="td-sim-standards" id="sim-standards" aria-label="GS1 standards in this flow">
        <div>
          <dt>GTIN + serial</dt><dd>each pack, in its DataMatrix</dd>
        </div>
        <div>
          <dt>SSCC</dt><dd>each case or pallet, new for every shipment</dd>
        </div>
        <div>
          <dt>GLN</dt><dd>each location that handles the goods</dd>
        </div>
        <div>
          <dt>EPCIS</dt><dd>the events sent to PPB track and trace</dd>
        </div>
      </dl>
    </figure>
    """
  end

  attr :id, :string, required: true

  defp station_icon(%{id: "serialise"} = assigns) do
    ~H"""
    <path class="td-sim-ico" d="M-26 30 V-4 L-14 -14 V-4 L-2 -14 V-4 L10 -14 V-4 L26 -14 V30 Z" />
    <rect class="td-sim-ico-cut" x="16" y="-30" width="6" height="16" />
    <rect class="td-sim-ico-cut" x="-18" y="10" width="8" height="8" />
    <rect class="td-sim-ico-cut" x="-4" y="10" width="8" height="8" />
    """
  end

  defp station_icon(%{id: "pack"} = assigns) do
    ~H"""
    <path class="td-sim-ico" d="M-22 -6 L0 -16 L22 -6 V22 L0 32 L-22 22 Z" />
    <path class="td-sim-ico-cut" d="M-22 -6 L0 4 L22 -6 M0 4 V32" />
    """
  end

  defp station_icon(%{id: "palletise"} = assigns) do
    ~H"""
    <rect class="td-sim-ico" x="-24" y="-14" width="22" height="18" rx="2" />
    <rect class="td-sim-ico" x="2" y="-14" width="22" height="18" rx="2" />
    <rect class="td-sim-ico" x="-12" y="-34" width="22" height="18" rx="2" />
    <rect class="td-sim-ico" x="-28" y="6" width="56" height="6" />
    <rect class="td-sim-ico" x="-28" y="16" width="56" height="4" />
    """
  end

  defp station_icon(%{id: "ship"} = assigns) do
    ~H"""
    <circle class="td-sim-ico-cut" cx="0" cy="22" r="4" />
    """
  end

  defp station_icon(%{id: "receive"} = assigns) do
    ~H"""
    <path class="td-sim-ico" d="M-30 30 V-2 L0 -22 L30 -2 V30 Z" />
    <rect class="td-sim-ico-cut" x="-12" y="8" width="24" height="22" />
    <path class="td-sim-ico-cut" d="M-12 14 H12 M-12 20 H12" />
    """
  end

  defp station_icon(%{id: "dispatch"} = assigns) do
    ~H"""
    <rect class="td-sim-ico" x="-24" y="-10" width="48" height="40" rx="3" />
    <path class="td-sim-ico-cut" d="M-4 -2 H4 V6 H12 V14 H4 V22 H-4 V14 H-12 V6 H-4 Z" />
    """
  end

  attr :kind, :string, required: true

  defp carrier(%{kind: "sheet"} = assigns) do
    ~H"""
    <g transform="translate(0 112)">
      <rect class="td-sim-goods" x="-16" y="-20" width="32" height="40" rx="2" />
      <rect
        :for={{dx, dy} <- for(r <- 0..3, c <- 0..2, do: {c * 9 - 12, r * 9 - 16})}
        class="td-sim-goods-mark"
        x={dx}
        y={dy}
        width="6"
        height="6"
      />
    </g>
    """
  end

  defp carrier(%{kind: "box"} = assigns) do
    ~H"""
    <g transform="translate(0 112)">
      <path class="td-sim-goods" d="M-18 -8 L0 -16 L18 -8 V14 L0 22 L-18 14 Z" />
      <path class="td-sim-goods-line" d="M-18 -8 L0 0 L18 -8 M0 0 V22" />
    </g>
    """
  end

  defp carrier(%{kind: "pallet"} = assigns) do
    ~H"""
    <g transform="translate(0 112)">
      <rect class="td-sim-goods" x="-20" y="-18" width="18" height="15" rx="2" />
      <rect class="td-sim-goods" x="2" y="-18" width="18" height="15" rx="2" />
      <rect class="td-sim-goods" x="-9" y="-34" width="18" height="15" rx="2" />
      <rect class="td-sim-goods-line" x="-24" y="-2" width="48" height="5" />
    </g>
    """
  end

  defp carrier(%{kind: kind} = assigns) when kind in ["truck", "van"] do
    assigns = assign(assigns, :len, if(kind == "truck", do: 70, else: 44))

    ~H"""
    <g transform="translate(0 170)" class="td-sim-vehicle">
      <rect class="td-sim-goods" x={-@len / 2 - 10} y="-34" width={@len} height="30" rx="3" />
      <path
        class="td-sim-cab"
        d={"M#{@len / 2 - 10} -4 V-26 H#{@len / 2 + 6} L#{@len / 2 + 16} -14 V-4 Z"}
      />
      <circle class="td-sim-wheel" cx={-@len / 2 + 4} cy="0" r="6" />
      <circle class="td-sim-wheel" cx={@len / 2 + 4} cy="0" r="6" />
    </g>
    """
  end

  # Label records shaped like the real ShipperSscc and Pallet rows, so the
  # simulator renders the exact label components the app prints.
  defp parties(organization, :manufacturer) do
    %{
      from_company_name: organization.name,
      from_address: nil,
      from_gln: Simulator.gln_of(:manufacturer),
      to_company_name: "Your distributor",
      to_address: "Their warehouse address",
      to_gln: Simulator.gln_of(:distributor)
    }
  end

  defp parties(organization, :distributor) do
    %{
      from_company_name: "The manufacturer",
      from_address: "Their plant address",
      from_gln: Simulator.gln_of(:manufacturer),
      to_company_name: organization.name,
      to_address: nil,
      to_gln: Simulator.gln_of(:distributor)
    }
  end

  defp case_record(sim, p, c, organization, role) do
    Map.merge(parties(organization, role), %{
      id: "#{p}-#{c}",
      code: Simulator.case_sscc(sim, p, c),
      gtin: sim.gtin,
      batch: sim.batch,
      expiry_date: sim.expiry,
      production_date: sim.production,
      count_of_trade_items: sim.units_per_case,
      order_number: sim.order_number,
      pallet: nil
    })
  end

  defp pallet_record(sim, pallet, organization, role) do
    shipper = %{
      gtin: sim.gtin,
      batch: sim.batch,
      expiry_date: sim.expiry,
      production_date: sim.production
    }

    Map.merge(parties(organization, role), %{
      id: "#{pallet.index}",
      code: pallet.sscc,
      order_number: sim.order_number,
      shipper_ssccs: List.duplicate(shipper, length(pallet.cases))
    })
  end

  attr :result, :any, required: true
  attr :sim, :any, required: true
  attr :role, :atom, required: true
  attr :pallet, :map, required: true
  attr :case_index, :integer, default: nil
  attr :units, :list, default: []

  defp scan_result(%{result: {:pallet, _p}} = assigns), do: explorer(assigns)

  defp scan_result(%{result: {:case, _p, _c}} = assigns), do: explorer(assigns)

  defp scan_result(%{result: {:unit, p, c, u}} = assigns) do
    unit = assigns.sim |> Simulator.units(p, c) |> Enum.at(u - 1)
    assigns = assign(assigns, p: p, c: c, unit: unit)

    ~H"""
    <div class="td-sim-found">
      <div class="td-sim-found-head">
        <.td_badge tone="success" label="Pack found" />
        <span>
          Pack {@unit.index} of {@sim.units_per_case} in case {@c}, pallet {@p}. Anyone who scans it sees the product, batch and expiry, and that it's genuine.
        </span>
      </div>
      <div class="td-sim-pack">
        <canvas
          id={"sim-scan-dm-#{@unit.serial}"}
          class="td-sim-dm-lg"
          phx-hook="DataMatrix"
          phx-update="ignore"
          data-gs1-text={@unit.element_string}
        ></canvas>
        <div class="td-sim-pack-info">
          <strong>{@sim.product_name}</strong>
          <.gs1_hri text={@unit.element_string} />
          <ol class="td-sim-path" aria-label="Where this pack sits">
            <li><span class="td-sub">Pallet</span> <span class="td-mono">{@pallet.sscc}</span></li>
            <li>
              <span class="td-sub">Case {@c}</span>
              <span class="td-mono">{Enum.at(@pallet.cases, @c - 1).sscc}</span>
            </li>
            <li><span class="td-sub">Pack</span> <span class="td-mono">{@unit.serial}</span></li>
          </ol>
        </div>
      </div>
    </div>
    """
  end

  defp scan_result(%{result: {:error, reason}} = assigns) do
    assigns = assign(assigns, :message, scan_error(reason))

    ~H"""
    <div class="td-sim-found">
      <div class="td-sim-found-head">
        <.td_badge tone="danger" label="Not found" />
        <span>{@message}</span>
      </div>
    </div>
    """
  end

  # Everything a pallet or case scan brings up: cases on the left, the
  # selected case's packs on the right. Both lists scroll on their own.
  defp explorer(assigns) do
    assigns =
      assign(assigns,
        pallet_scan?: elem(assigns.result, 0) == :pallet,
        pallet_units: assigns.sim.cases_per_pallet * assigns.sim.units_per_case
      )

    ~H"""
    <div class="td-sim-found">
      <div class="td-sim-found-head">
        <.td_badge tone="success" label={if(@pallet_scan?, do: "Pallet found", else: "Case found")} />
        <span :if={@pallet_scan?}>
          Pallet {@pallet.index}: {@sim.cases_per_pallet} {plural(@sim.cases_per_pallet, "case")}, {fmt(
            @pallet_units
          )} packs of {@sim.product_name}, batch {@sim.batch}. {if @role == :distributor,
            do: "One scan on the Receive screen brings all of them into stock.",
            else: "This is exactly what your distributor sees when the pallet arrives."}
        </span>
        <span :if={!@pallet_scan?}>
          Case {@case_index} on pallet {@pallet.index}: {@sim.units_per_case} packs of {@sim.product_name}, batch {@sim.batch}. A case can be received on its own or shipped on unopened.
        </span>
      </div>

      <.case_browser sim={@sim} pallet={@pallet} case_index={@case_index} units={@units} />
    </div>
    """
  end

  attr :sim, :any, required: true
  attr :pallet, :map, required: true
  attr :case_index, :integer, required: true
  attr :units, :list, required: true
  attr :id, :string, default: "sim-browser"

  # Cases on the left, the selected case's packs on the right. Each list
  # scrolls on its own, so the page never has to.
  defp case_browser(assigns) do
    ~H"""
    <div class="td-sim-explorer">
      <nav class="td-sim-explorer-cases" aria-label="Cases on the pallet">
        <div class="td-sim-explorer-root">
          <.td_icon name="stack" />
          <div>
            <strong>Pallet {@pallet.index}</strong>
            <span class="td-mono td-sub">{@pallet.sscc}</span>
          </div>
        </div>
        <button
          :for={c <- @pallet.cases}
          type="button"
          id={"sim-scan-case-#{c.index}"}
          class={["td-sim-explorer-case", @case_index == c.index && "is-active"]}
          phx-click="case"
          phx-value-index={c.index}
          aria-pressed={to_string(@case_index == c.index)}
        >
          <.td_icon name="package" />
          <span>
            <strong>Case {c.index}</strong>
            <span class="td-mono td-sub">{c.sscc}</span>
          </span>
          <span class="td-sub">{@sim.units_per_case}</span>
        </button>
      </nav>

      <div class="td-sim-explorer-packs td-list-table">
        <table class="td-rows" id={"sim-scan-units-#{@case_index}"}>
          <thead>
            <tr>
              <th>Pack</th>
              <th>DataMatrix</th>
              <th>Serial and encoded data</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={u <- @units} id={"sim-scan-unit-#{@case_index}-#{u.index}"}>
              <td class="is-num">{u.index}</td>
              <td>
                <canvas
                  id={"sim-scan-dm-#{@pallet.index}-#{@case_index}-#{u.index}-#{u.serial}"}
                  class="td-sim-dm"
                  phx-hook="DataMatrix"
                  phx-update="ignore"
                  data-gs1-text={u.element_string}
                ></canvas>
              </td>
              <td>
                <div class="td-sim-serial">
                  <span class="td-mono">{u.serial}</span>
                  <span class="td-mono td-sub">{u.element_string}</span>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  defp scan_error(:empty), do: "Scan or type a code first."

  defp scan_error(:bad_check_digit),
    do: "That SSCC has a wrong check digit. A real scanner would reject it."

  defp scan_error(:not_in_consignment),
    do: "That code isn't in this shipment."

  defp service_label(:both), do: "serialisation and track and trace"
  defp service_label(:serialisation), do: "serialisation"
  defp service_label(:track_and_trace), do: "track and trace"

  defp bands(rates) do
    {rows, _} =
      rates
      |> Enum.with_index(1)
      |> Enum.map_reduce(0, fn {{upper, r}, i}, from -> {{i, from, upper, r}, upper} end)

    rows
  end

  defp band_label(0, upper), do: "First #{fmt(upper)}"
  defp band_label(from, nil), do: "Above #{fmt(from)}"
  defp band_label(from, upper), do: "#{fmt(from + 1)} to #{fmt(upper)}"

  defp plural(1, word), do: word
  defp plural(_n, word), do: word <> "s"

  defp fmt(n) when is_integer(n),
    do: n |> Integer.to_string() |> String.replace(~r/\B(?=(\d{3})+\z)/, ",")

  defp money(amount) do
    [whole, cents] =
      amount |> Float.round(2) |> :erlang.float_to_binary(decimals: 2) |> String.split(".")

    fmt(String.to_integer(whole)) <> "." <> cents
  end

  defp rate(r), do: :erlang.float_to_binary(r * 1.0, decimals: 4)
end
