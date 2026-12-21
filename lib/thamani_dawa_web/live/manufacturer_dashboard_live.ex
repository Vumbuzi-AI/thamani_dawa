defmodule ThamaniDawaWeb.ManufacturerDashboardLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.SerialisationBalance

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:ok,
     socket
     |> assign(:page_title, "Manufacturer dashboard")
     |> SerialisationBalance.assign_defaults()
     |> assign(:balance_cycle, nil)
     |> assign(:cycle_issued, nil)
     |> SerialisationBalance.load_async()
     |> assign(:counts, Manufacturing.dashboard_counts(organization_id))
     |> assign(:summary, Manufacturing.dashboard_summary(organization_id))
     |> assign(:trends, Manufacturing.dashboard_trends(organization_id))}
  end

  def handle_async(:serialisation_balance, result, socket) do
    socket = SerialisationBalance.assign_result(socket, result)
    cycle = SerialisationBalance.cycle(socket.assigns.balance, Date.utc_today())

    issued =
      case cycle do
        {first, _last} ->
          Manufacturing.count_serials_issued_since(
            socket.assigns.current_scope.organization_id,
            first
          )

        nil ->
          nil
      end

    {:noreply, assign(socket, balance_cycle: cycle, cycle_issued: issued)}
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer"}
      crumb="Dashboard"
    >
      <.td_dashboard
        id="manufacturer-dashboard"
        title="Manufacturer dashboard"
        subtitle="Products, serialisation activity, and SSCC issuance across your organization."
      >
        <:actions>
          <.td_button
            id="manufacturer-dashboard-simulator"
            glyph="play"
            label="Try the simulator"
            tip="Walk through a sample shipment, with voice. Nothing is saved or charged."
            navigate={~p"/manufacturer/simulator"}
          />
        </:actions>
        <:strip id="manufacturer-glances">
          <.td_glance_cell
            id="stat-manufacturer-products"
            navigate={~p"/manufacturer/products"}
            tone="neutral"
            value={phrase(@counts.products, "GTIN registered", "GTINs registered")}
            caption="Products in this organization"
          >
            <:icon><.td_icon name="package" class="size-[18px]" /></:icon>
          </.td_glance_cell>

          <.td_glance_cell
            id="stat-manufacturer-batches"
            navigate={~p"/manufacturer/inventory"}
            tone="info"
            value={phrase(@counts.batches, "production batch", "production batches")}
            caption="Batches recorded"
          >
            <:icon><.td_icon name="stack" class="size-[18px]" /></:icon>
          </.td_glance_cell>

          <.td_glance_cell
            id="stat-manufacturer-serials"
            navigate={~p"/manufacturer/products"}
            tone="success"
            value={phrase(@counts.serials, "serial issued", "serials issued")}
            caption="All time, issued in Thamani Dawa"
          >
            <:icon><.td_icon name="grid-four" class="size-[18px]" /></:icon>
          </.td_glance_cell>

          <.td_glance_cell
            id="stat-manufacturer-ssccs"
            navigate={~p"/manufacturer/inventory?tab=shippers"}
            tone="warning"
            value={phrase(@counts.ssccs, "SSCC issued", "SSCCs issued")}
            caption="All time, created in Thamani Dawa"
          >
            <:icon><.td_icon name="archive" class="size-[18px]" /></:icon>
          </.td_glance_cell>
        </:strip>

        <:strip id="manufacturer-balance">
          <.td_glance_cell
            id="stat-manufacturer-balance"
            navigate={
              if(SerialisationBalance.link?(@current_scope),
                do: ~p"/manufacturer/settings?#{%{tab: "billing"}}"
              )
            }
            tone={SerialisationBalance.tone(@balance)}
            value={SerialisationBalance.billing_value(@balance)}
            caption={SerialisationBalance.billing_caption(@balance, @balance_cycle, @cycle_issued)}
          >
            <:icon><.td_icon name="barcode" class="size-[18px]" /></:icon>
          </.td_glance_cell>
        </:strip>

        <.td_dash_row>
          <.td_dash_card
            id="manufacturer-activity"
            title="Activity, last 30 days"
            subtitle="Serials issued per day, with SSCCs created and shipments dispatched"
          >
            <div class="dashboard-chart-canvas-wrap">
              <canvas
                id="manufacturer-activity-chart"
                phx-hook="Chart"
                data-chart-type="bar"
                data-chart-data={Jason.encode!(activity_chart(@trends.daily))}
                data-chart-options={Jason.encode!(activity_options())}
              />
            </div>
          </.td_dash_card>
        </.td_dash_row>

        <.td_dash_row>
          <.td_dash_card
            id="manufacturer-serials-by-product"
            title="Serials by product"
            subtitle="Products with the most serials issued, all time"
          >
            <div :if={@trends.top_products != []} class="dashboard-chart-canvas-wrap">
              <canvas
                id="manufacturer-products-chart"
                phx-hook="Chart"
                data-chart-type="bar"
                data-chart-data={Jason.encode!(products_chart(@trends.top_products))}
                data-chart-options={Jason.encode!(products_options())}
              />
            </div>
            <p :if={@trends.top_products == []} class="td-dash-empty">No serials issued yet.</p>
          </.td_dash_card>

          <.td_dash_card
            id="manufacturer-shipment-status"
            title="Shipments by status"
            subtitle="Every shipment by its current stage"
            width={340}
          >
            <div
              :if={map_size(@trends.shipment_statuses) > 0}
              class="dashboard-chart-canvas-wrap is-short"
            >
              <canvas
                id="manufacturer-status-chart"
                phx-hook="Chart"
                data-chart-type="doughnut"
                data-chart-data={Jason.encode!(status_chart(@trends.shipment_statuses))}
                data-chart-options={Jason.encode!(status_options())}
              />
            </div>
            <p :if={map_size(@trends.shipment_statuses) == 0} class="td-dash-empty">
              No shipments yet.
            </p>
          </.td_dash_card>
        </.td_dash_row>

        <.td_dash_row>
          <.td_dash_card
            id="manufacturer-recent-serial-jobs"
            title="Recent batches"
            subtitle="Latest DataMatrix issuance by batch"
          >
            <:actions>
              <.td_button
                id="manufacturer-view-all-batches"
                label="View all batches"
                navigate={~p"/manufacturer/batches"}
              />
            </:actions>

            <table :if={@summary.recent_jobs != []} class="td-rows">
              <thead>
                <tr>
                  <th>Product</th>

                  <th>Batch</th>

                  <th class="is-num">Serials</th>

                  <th>Status</th>
                </tr>
              </thead>

              <tbody>
                <tr
                  :for={job <- @summary.recent_jobs}
                  id={"serial-job-#{job.batch_id}"}
                  class="is-link"
                  phx-click={
                    JS.navigate(
                      ~p"/manufacturer/products/#{job.gtin}/serials?#{%{batch: job.batch_no}}"
                    )
                  }
                >
                  <td>
                    {job.product_name} <span class="td-mono td-sub">{job.gtin}</span>
                  </td>

                  <td class="td-mono">{job.batch_no}</td>

                  <td class="is-num">{number(job.serials)}</td>

                  <td>
                    <.td_badge
                      tone={if job.serials > 0, do: "success", else: "neutral"}
                      label={if job.serials > 0, do: "Issued", else: "No serials yet"}
                    />
                  </td>
                </tr>
              </tbody>
            </table>

            <p :if={@summary.recent_jobs == []} id="manufacturer-no-serial-jobs" class="td-dash-empty">
              No serial jobs yet. Add a product and record a batch to issue serials.
            </p>
          </.td_dash_card>

          <.td_dash_card
            id="manufacturer-aggregation-pipeline"
            title="Packing and shipping"
            width={340}
          >
            <.td_tick_row
              id="pipeline-open-packing"
              label="Open packing"
              caption={"#{number(@summary.open_packing)} of #{number(@summary.packing_total)} packing jobs open or finished in 7 days"}
              count={@summary.open_packing}
              max={@summary.packing_total}
              tone="warning"
              navigate={~p"/manufacturer/aggregations"}
            />
            <.td_tick_row
              id="pipeline-ready-to-ship"
              label="Ready to ship"
              caption={"#{phrase(@summary.ready_pallets, "pallet", "pallets")} · #{phrase(@summary.ready_shippers, "loose shipper", "loose shippers")}, of #{number(@summary.unshipped_units)} unshipped"}
              count={@summary.ready_pallets + @summary.ready_shippers}
              max={@summary.unshipped_units}
              tone="success"
              navigate={~p"/manufacturer/shipments/new"}
            />
            <.td_tick_row
              id="pipeline-shipped"
              label="Shipped in last 7 days"
              caption={"#{number(@summary.shipped_last_7_days)} of #{number(@summary.dispatch_total)} recently shipped or awaiting dispatch"}
              count={@summary.shipped_last_7_days}
              max={@summary.dispatch_total}
              tone="success"
              navigate={~p"/manufacturer/shipments?shipped=7d"}
            />
          </.td_dash_card>
        </.td_dash_row>
      </.td_dashboard>
    </Layouts.manufacturer_shell>
    """
  end

  @chart_green "#698E79"
  @chart_green_muted "#C9D8CF"
  @chart_amber "#C8963E"
  @chart_red "#B5523B"
  @chart_grey "#A3A3A3"

  defp activity_chart(daily) do
    %{
      labels: Enum.map(daily, &Calendar.strftime(&1.date, "%-d %b")),
      datasets: [
        %{
          type: "bar",
          label: "Serials issued",
          data: Enum.map(daily, & &1.serials),
          backgroundColor: @chart_green_muted,
          borderRadius: 4,
          yAxisID: "y"
        },
        %{
          type: "line",
          label: "SSCCs created",
          data: Enum.map(daily, & &1.ssccs),
          borderColor: @chart_amber,
          backgroundColor: @chart_amber,
          tension: 0.35,
          pointRadius: 0,
          pointHoverRadius: 4,
          yAxisID: "y1"
        },
        %{
          type: "line",
          label: "Shipments dispatched",
          data: Enum.map(daily, & &1.shipped),
          borderColor: @chart_green,
          backgroundColor: @chart_green,
          tension: 0.35,
          pointRadius: 0,
          pointHoverRadius: 4,
          yAxisID: "y1"
        }
      ]
    }
  end

  defp activity_options do
    %{
      maintainAspectRatio: false,
      interaction: %{mode: "index", intersect: false},
      plugins: %{legend: %{position: "bottom", labels: %{boxWidth: 10, usePointStyle: true}}},
      scales: %{
        x: %{grid: %{display: false}, ticks: %{maxTicksLimit: 8}},
        y: %{beginAtZero: true, title: %{display: true, text: "Serials"}, ticks: %{precision: 0}},
        y1: %{
          beginAtZero: true,
          position: "right",
          grid: %{drawOnChartArea: false},
          title: %{display: true, text: "SSCCs / shipments"},
          ticks: %{precision: 0}
        }
      }
    }
  end

  defp products_chart(products) do
    %{
      labels: Enum.map(products, &(&1.name || &1.gtin)),
      datasets: [
        %{
          label: "Serials issued",
          data: Enum.map(products, & &1.serials),
          backgroundColor: @chart_green,
          borderRadius: 4,
          maxBarThickness: 22
        }
      ]
    }
  end

  defp products_options do
    %{
      indexAxis: "y",
      maintainAspectRatio: false,
      plugins: %{legend: %{display: false}},
      scales: %{x: %{beginAtZero: true, ticks: %{precision: 0}}, y: %{grid: %{display: false}}}
    }
  end

  @statuses [
    {"draft", "Draft", @chart_grey},
    {"submitted", "Submitted", @chart_amber},
    {"approved", "Approved", @chart_green},
    {"rejected", "Rejected", @chart_red},
    {"cancelled", "Cancelled", @chart_green_muted}
  ]

  defp status_chart(counts) do
    present = Enum.filter(@statuses, fn {key, _, _} -> Map.get(counts, key, 0) > 0 end)

    %{
      labels: Enum.map(present, &elem(&1, 1)),
      datasets: [
        %{
          data: Enum.map(present, fn {key, _, _} -> Map.fetch!(counts, key) end),
          backgroundColor: Enum.map(present, &elem(&1, 2)),
          borderWidth: 0
        }
      ]
    }
  end

  defp status_options do
    %{
      maintainAspectRatio: false,
      cutout: "68%",
      plugins: %{legend: %{position: "bottom", labels: %{boxWidth: 10, usePointStyle: true}}}
    }
  end

  defp phrase(count, singular, plural),
    do: "#{number(count)} #{if count == 1, do: singular, else: plural}"
end
