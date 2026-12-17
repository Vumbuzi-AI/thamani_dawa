defmodule ThamaniDawaWeb.SimulatorLive do
  @moduledoc """
  The Simulator: one page that shows a manufacturer or distributor exactly
  what a consignment looks like before they spend tokens on a real one: the
  pallet label and SSCC, every case SSCC, every unit serial and DataMatrix,
  what each step of the journey records, what a scan resolves to, and what it
  costs. Built on `ThamaniDawa.Simulator`, which stores and sends nothing.
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Billing.TokenPricing
  alias ThamaniDawa.{Organizations, Products, Simulator}
  alias ThamaniDawaWeb.TimeFormat

  @unit_preview 48

  @impl true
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
     |> assign(:organization, organization)
     |> assign(:service, TokenPricing.service(organization))
     |> assign(:products, products)
     |> assign(:product_id, products |> List.first() |> then(&(&1 && to_string(&1.id))))
     |> assign(:pallet, 1)
     |> assign(:case, nil)
     |> assign(:scan, nil)
     |> assign(:scan_form, to_form(%{"code" => ""}, as: :scan))
     |> put_sim(sim)}
  end

  defp put_sim(socket, sim) do
    socket
    |> assign(:sim, sim)
    |> assign(:form, to_form(Simulator.to_params(sim), as: :sim))
    |> assign(:totals, Simulator.totals(sim))
    |> assign(:pallets, Simulator.pallets(sim))
    |> assign(:journey, Simulator.journey(sim, socket.assigns.live_action))
    |> assign(:cost, Simulator.cost(sim, socket.assigns.live_action, socket.assigns.service))
  end

  @impl true
  def handle_event("update", %{"sim" => params}, socket) do
    {params, product_id} = apply_product(params, socket)
    sim = Simulator.new(params)
    pallet = min(socket.assigns.pallet, sim.pallets)

    case_index =
      if socket.assigns.case && socket.assigns.case <= sim.cases_per_pallet,
        do: socket.assigns.case

    {:noreply,
     socket
     |> assign(:product_id, product_id)
     |> assign(:pallet, pallet)
     |> assign(:case, case_index)
     |> assign(:scan, nil)
     |> put_sim(sim)}
  end

  def handle_event("pallet", %{"index" => index}, socket) do
    p = index |> String.to_integer() |> max(1) |> min(socket.assigns.sim.pallets)
    {:noreply, socket |> assign(:pallet, p) |> assign(:case, nil)}
  end

  def handle_event("case", %{"index" => index}, socket) do
    c = index |> String.to_integer() |> max(1) |> min(socket.assigns.sim.cases_per_pallet)
    c = if socket.assigns.case == c, do: nil, else: c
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

  defp run_scan(socket, code) do
    sim = socket.assigns.sim
    result = Simulator.scan(sim, code)

    socket =
      case result do
        {:pallet, p} -> assign(socket, pallet: p, case: nil)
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

  defp product_label(product), do: product.brand_name || product.generic_name || "Product"

  defp base_path(:manufacturer), do: ~p"/manufacturer/simulator"
  defp base_path(:distributor), do: ~p"/distributor/simulator"

  @impl true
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
    assigns =
      assigns
      |> assign(:current_pallet, Enum.at(assigns.pallets, assigns.pallet - 1))
      |> assign(:unit_preview, @unit_preview)
      |> assign(
        :units,
        if(assigns.case,
          do: Simulator.units(assigns.sim, assigns.pallet, assigns.case),
          else: []
        )
      )

    ~H"""
    <section class="td-recipe td-sim" id="simulator">
      <.td_page_header
        id="simulator-header"
        title="Simulator"
        subtitle={intro(@role)}
      >
        <:status><.td_badge tone="info" label="Simulation · nothing is saved or charged" /></:status>
      </.td_page_header>

      <%!-- 1. The consignment --%>
      <section class="td-card" id="sim-plan">
        <.td_card_header
          title="Consignment"
          subtitle="Describe a shipment. Everything below updates as you type."
        />
        <.form for={@form} id="sim-form" phx-change="update" class="td-sim-form">
          <.td_select
            :if={@products != []}
            id="sim-product"
            name="sim[product_id]"
            label="Product"
            value={@product_id}
            options={
              Enum.map(@products, &{"#{product_label(&1)} · #{&1.gtin}", to_string(&1.id)}) ++
                [{"Demo product", "demo"}]
            }
          />
          <.td_input
            :if={@products == []}
            field={@form[:product_name]}
            label="Product"
            phx-debounce="300"
          />
          <input type="hidden" name="sim[product_name]" value={@sim.product_name} />
          <.td_input
            field={@form[:gtin]}
            label="GTIN"
            inputmode="numeric"
            phx-debounce="400"
            hint="14 digits"
          />
          <.td_input field={@form[:batch]} label="Batch" phx-debounce="300" />
          <.date_picker id="sim-expiry" field={@form[:expiry]} label="Expiry" min="today" />
          <.td_input
            field={@form[:units_per_case]}
            type="number"
            label="Units per case"
            min="1"
            max="1000"
            phx-debounce="300"
          />
          <.td_input
            field={@form[:cases_per_pallet]}
            type="number"
            label="Cases per pallet"
            min="1"
            max="120"
            phx-debounce="300"
          />
          <.td_input
            field={@form[:pallets]}
            type="number"
            label="Pallets"
            min="1"
            max="10"
            phx-debounce="300"
          />
        </.form>
      </section>

      <div class="td-sim-glance">
        <.td_glance_strip id="sim-totals">
          <.td_glance_cell id="sim-total-units" value={fmt(@totals.units)} caption="Serialised units">
            <:icon><.td_icon name="pill" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell id="sim-total-cases" value={fmt(@totals.cases)} caption="Cases">
            <:icon><.td_icon name="package" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell id="sim-total-pallets" value={fmt(@totals.pallets)} caption="Pallets">
            <:icon><.td_icon name="stack" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="sim-total-cost"
            tone="info"
            value={"KES " <> money(@cost.flex)}
            caption="Token cost, ex-VAT"
          >
            <:icon><.td_icon name="coins" /></:icon>
          </.td_glance_cell>
        </.td_glance_strip>
      </div>

      <%!-- 2. Anatomy: label + contents --%>
      <section class="td-card" id="sim-anatomy">
        <.td_card_header
          title="Anatomy of the consignment"
          subtitle="A pallet carries one SSCC. Each case on it carries its own SSCC. Each pack inside carries a unique serial."
        >
          <:actions :if={@sim.pallets > 1}>
            <div class="td-sim-pallet-tabs" role="tablist" aria-label="Pallet">
              <.td_button
                :for={p <- 1..@sim.pallets}
                id={"sim-pallet-#{p}"}
                variant={if(p == @pallet, do: "primary", else: "secondary")}
                label={"Pallet #{p}"}
                phx-click="pallet"
                phx-value-index={p}
                aria-pressed={to_string(p == @pallet)}
              />
            </div>
          </:actions>
        </.td_card_header>

        <div class="td-sim-anatomy">
          <div class="td-sim-hierarchy" aria-label="Packing hierarchy">
            <div class="td-sim-level">
              <.td_icon name="stack" />
              <div>
                <strong>Pallet</strong>
                <span class="td-mono">{@current_pallet.sscc}</span>
              </div>
              <span class="td-sub">1 SSCC</span>
            </div>
            <div class="td-sim-level is-child">
              <.td_icon name="package" />
              <div>
                <strong>{@sim.cases_per_pallet} cases</strong>
                <span class="td-sub">each with its own SSCC</span>
              </div>
              <span class="td-sub">{@sim.cases_per_pallet} SSCCs</span>
            </div>
            <div class="td-sim-level is-grandchild">
              <.td_icon name="pill" />
              <div>
                <strong>{@sim.units_per_case} packs per case</strong>
                <span class="td-sub">each with a serial in a DataMatrix</span>
              </div>
              <span class="td-sub">{fmt(@sim.units_per_case * @sim.cases_per_pallet)} serials</span>
            </div>
          </div>

          <.logistic_label
            id="sim-pallet-label"
            kind="Pallet"
            sim={@sim}
            sscc={@current_pallet.sscc}
            count={@sim.units_per_case * @sim.cases_per_pallet}
            from={@role == :manufacturer && @organization.name}
            to={@role == :distributor && @organization.name}
          />
        </div>

        <div class="td-list-table td-sim-cases">
          <table class="td-rows" id="sim-cases">
            <thead>
              <tr>
                <th>Case</th>
                <th>SSCC</th>
                <th>Units</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={c <- @current_pallet.cases} id={"sim-case-#{c.index}"}>
                <td>Case {c.index} of {@sim.cases_per_pallet}</td>
                <td class="td-mono">{c.sscc}</td>
                <td class="is-num">{@sim.units_per_case}</td>
                <td class="td-row-actions">
                  <.td_button
                    id={"sim-open-case-#{c.index}"}
                    label={if(@case == c.index, do: "Hide serials", else: "View serials")}
                    phx-click="case"
                    phx-value-index={c.index}
                    aria-expanded={to_string(@case == c.index)}
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section :if={@case} class="td-card" id={"sim-case-#{@case}-detail"}>
        <.td_card_header
          title={"Case #{@case} on pallet #{@pallet}: serials"}
          subtitle="Every pack in this case, as the packer aggregates it and as a scanner reads it."
        >
          <:actions>
            <.td_button id="sim-close-case" label="Close" phx-click="case" phx-value-index={@case} />
          </:actions>
        </.td_card_header>
        <.case_detail
          sim={@sim}
          pallet={@pallet}
          case_index={@case}
          sscc={Enum.at(@current_pallet.cases, @case - 1).sscc}
          units={@units}
          preview={@unit_preview}
        />
      </section>

      <%!-- 3. Scan --%>
      <section class="td-card" id="sim-scan">
        <.td_card_header
          title="What a scan shows"
          subtitle="Type or scan any code from this consignment (a pallet SSCC, a case SSCC or a pack's DataMatrix) to see what the system resolves it to."
        />
        <.form for={@scan_form} id="sim-scan-form" phx-submit="scan" class="td-sim-scan-form">
          <.td_input
            field={@scan_form[:code]}
            label="Code"
            autocomplete="off"
            placeholder="(00)061600000…"
          />
          <.td_button id="sim-scan-submit" type="submit" variant="primary" label="Scan" />
        </.form>
        <div class="td-sim-scan-samples">
          <span class="td-sub">Try:</span>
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
            label="A single pack"
            phx-click="sample_scan"
            phx-value-step="unit"
          />
        </div>
        <div :if={@scan} id="sim-scan-result" class="td-sim-scan-result">
          <.scan_result result={elem(@scan, 1)} sim={@sim} role={@role} />
        </div>
      </section>

      <%!-- 4. Journey --%>
      <section class="td-card" id="sim-journey">
        <.td_card_header
          title="How it moves"
          subtitle="What happens to this consignment, who does it, and what gets recorded. Every step is reported for track and trace."
        />
        <ol class="td-sim-journey">
          <li
            :for={{step, i} <- Enum.with_index(@journey, 1)}
            id={"sim-step-#{step.id}"}
            class={["td-sim-step", step.you? && "is-you"]}
          >
            <span class="td-sim-step-num">{i}</span>
            <div class="td-sim-step-body">
              <div class="td-sim-step-head">
                <strong>{step.title}</strong>
                <.td_badge
                  tone={if(step.you?, do: "info", else: "neutral")}
                  label={if(step.you?, do: "You", else: step.actor)}
                />
              </div>
              <p>{step.summary}</p>
              <div class="td-sim-step-meta">
                <span>{step.creates}</span>
                <span class="td-mono td-sub">{step.example}</span>
              </div>
              <details class="td-sim-event">
                <summary>EPCIS event recorded</summary>
                <pre phx-no-curly-interpolation><%= Jason.encode!(step.event, pretty: true) %></pre>
              </details>
            </div>
          </li>
        </ol>
      </section>

      <%!-- 5. Cost --%>
      <section class="td-card" id="sim-cost">
        <.td_card_header
          title="What it would cost"
          subtitle={"Tokens for #{fmt(@cost.units)} units, #{service_label(@service)}, at your organization's prices. Nothing is charged here."}
        />
        <div class="td-sim-cost">
          <.td_key_value label="Flex, ex-VAT" value={"KES " <> money(@cost.flex)} />
          <.td_key_value label="Flex, incl. 16% VAT" value={"KES " <> money(@cost.flex_vat)} />
          <.td_key_value label="Prepay, ex-VAT" value={"KES " <> money(@cost.prepay)} />
          <.td_key_value label="Average per unit" value={"KES " <> rate(@cost.per_unit_flex)} />
        </div>
        <div class="td-list-table">
          <table class="td-rows" id="sim-rates">
            <thead>
              <tr>
                <th>Units this year</th>
                <th>Flex rate per unit</th>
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
          Rates are graduated through the year, like tax bands. This estimate assumes these are the first units charged this year, so later volume costs less per unit. Charged only when track and trace accepts the event.
        </p>
      </section>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :kind, :string, required: true
  attr :sim, :any, required: true
  attr :sscc, :string, required: true
  attr :count, :integer, required: true
  attr :from, :any, default: nil
  attr :to, :any, default: nil

  defp logistic_label(assigns) do
    ~H"""
    <figure id={@id} class="td-sim-label" aria-label={"#{@kind} label"}>
      <div class="td-sim-label-band">{@kind} label · simulated</div>
      <div class="td-sim-label-parties">
        <div>
          <span>From</span><strong>{@from || "Manufacturer"}</strong>
        </div>
        <div>
          <span>To</span><strong>{@to || "Your distributor"}</strong>
        </div>
      </div>
      <dl class="td-sim-label-fields">
        <div>
          <dt>Content (02)</dt><dd>{@sim.gtin}</dd>
        </div>
        <div>
          <dt>Count (37)</dt><dd>{@count}</dd>
        </div>
        <div>
          <dt>Batch (10)</dt><dd>{@sim.batch}</dd>
        </div>
        <div>
          <dt>Expiry (17)</dt><dd>{TimeFormat.date(@sim.expiry)}</dd>
        </div>
      </dl>
      <div class="td-sim-label-sscc">
        <span>SSCC</span>
        <strong>(00) {@sscc}</strong>
      </div>
      <canvas
        id={"#{@id}-barcode-#{@sscc}"}
        class="td-sim-barcode"
        phx-hook="DataMatrix"
        phx-update="ignore"
        data-bcid="gs1-128"
        data-gs1-text={"(00)#{@sscc}"}
        aria-label={"GS1-128 barcode for SSCC #{@sscc}"}
      ></canvas>
    </figure>
    """
  end

  attr :sim, :any, required: true
  attr :pallet, :integer, required: true
  attr :case_index, :integer, required: true
  attr :sscc, :string, required: true
  attr :units, :list, required: true
  attr :preview, :integer, required: true

  defp case_detail(assigns) do
    ~H"""
    <div class="td-sim-case">
      <div class="td-sim-case-head">
        <.logistic_label
          id={"sim-case-label-#{@case_index}"}
          kind="Case"
          sim={@sim}
          sscc={@sscc}
          count={@sim.units_per_case}
        />
        <p class="td-sub">
          Packers aggregate these {@sim.units_per_case} serials to SSCC <span class="td-mono">{@sscc}</span>. A distributor who scans the case gets all of them at once. Each pack's DataMatrix carries GTIN, expiry, batch and serial.
        </p>
      </div>
      <div class="td-list-table">
        <table class="td-rows" id={"sim-units-#{@case_index}"}>
          <thead>
            <tr>
              <th>Pack</th>
              <th>DataMatrix</th>
              <th>Serial</th>
              <th>GS1 element string</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={u <- Enum.take(@units, @preview)} id={"sim-unit-#{@case_index}-#{u.index}"}>
              <td class="is-num">{u.index}</td>
              <td>
                <canvas
                  id={"sim-dm-#{@pallet}-#{@case_index}-#{u.index}-#{u.serial}"}
                  class="td-sim-dm"
                  phx-hook="DataMatrix"
                  phx-update="ignore"
                  data-gs1-text={u.element_string}
                ></canvas>
              </td>
              <td class="td-mono">{u.serial}</td>
              <td class="td-mono td-sub is-wrap">{u.element_string}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <p :if={length(@units) > @preview} class="td-sim-note td-sub">
        Showing the first {@preview} of {length(@units)} packs in this case.
      </p>
    </div>
    """
  end

  attr :result, :any, required: true
  attr :sim, :any, required: true
  attr :role, :atom, required: true

  defp scan_result(%{result: {:pallet, p}} = assigns) do
    assigns = assign(assigns, :p, p)

    ~H"""
    <.td_badge tone="success" label="Pallet" />
    <p>
      Pallet {@p} of {@sim.pallets}: {@sim.cases_per_pallet} cases, {fmt(
        @sim.cases_per_pallet * @sim.units_per_case
      )} units of {@sim.product_name}, batch {@sim.batch}, expiry {TimeFormat.date(@sim.expiry)}.
      <%= if @role == :distributor do %>
        On the Receive screen, this one scan would bring in every serial on the pallet.
      <% else %>
        This is what your distributor sees when the pallet arrives.
      <% end %>
    </p>
    """
  end

  defp scan_result(%{result: {:case, p, c}} = assigns) do
    assigns = assign(assigns, p: p, c: c)

    ~H"""
    <.td_badge tone="success" label="Case" />
    <p>
      Case {@c} on pallet {@p}: {@sim.units_per_case} units, batch {@sim.batch}. Its serials are listed above. A case can be received on its own, or shipped on to a pharmacy unopened.
    </p>
    """
  end

  defp scan_result(%{result: {:unit, p, c, u}} = assigns) do
    assigns = assign(assigns, p: p, c: c, u: u)

    ~H"""
    <.td_badge tone="success" label="Single pack" />
    <p>
      Pack {@u} in case {@c} on pallet {@p}. A pharmacy or patient scanning it sees the product, batch and expiry, and that it came through this chain.
    </p>
    """
  end

  defp scan_result(%{result: {:error, reason}} = assigns) do
    assigns = assign(assigns, :message, scan_error(reason))

    ~H"""
    <.td_badge tone="danger" label="Not recognised" />
    <p>{@message}</p>
    """
  end

  defp scan_error(:empty), do: "Enter or scan a code."

  defp scan_error(:bad_check_digit),
    do: "That SSCC's check digit is wrong. A real scanner would reject it."

  defp scan_error(:not_in_consignment),
    do:
      "That code isn't part of this consignment. In the real system it would be looked up across the platform and GS1 Kenya."

  defp intro(:manufacturer),
    do:
      "See how your products are serialised, packed and labelled, what your distributor sees when they scan, and what it costs, before you use any tokens."

  defp intro(:distributor),
    do:
      "See what an incoming pallet carries, what each scan reveals, how stock moves on to pharmacies, and what it costs, before you use any tokens."

  defp service_label(:both), do: "serialisation and track and trace"
  defp service_label(:serialisation), do: "serialisation only"
  defp service_label(:track_and_trace), do: "track and trace only"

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

  defp fmt(n) when is_integer(n),
    do: n |> Integer.to_string() |> String.replace(~r/\B(?=(\d{3})+\z)/, ",")

  defp money(amount) do
    [whole, cents] =
      amount |> Float.round(2) |> :erlang.float_to_binary(decimals: 2) |> String.split(".")

    fmt(String.to_integer(whole)) <> "." <> cents
  end

  defp rate(r), do: :erlang.float_to_binary(r * 1.0, decimals: 4)
end
