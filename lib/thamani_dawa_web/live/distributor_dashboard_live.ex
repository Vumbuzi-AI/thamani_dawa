defmodule ThamaniDawaWeb.DistributorDashboardLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Inventory
  alias ThamaniDawa.Distributor.Reports
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawaWeb.SerialisationBalance
  alias ThamaniDawaWeb.SiteScoping

  def mount(params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    if connected?(socket) do
      Distributor.subscribe(organization_id)
      GoodsReceipts.subscribe(organization_id)
    end

    {:ok,
     socket
     |> assign(:auto_start_tour?, params["tour"] == "1")
     |> assign(:near_expiry_days, Inventory.near_days())
     |> SerialisationBalance.assign_defaults()
     |> SerialisationBalance.load_async()
     |> assign_analytics()
     |> assign_stock()}
  end

  def handle_info({:distributor_shipment, _event, _shipment_id}, socket),
    do: {:noreply, socket |> assign_analytics() |> assign_stock()}

  def handle_info({:goods_receipt, _event}, socket), do: {:noreply, assign_stock(socket)}

  defp assign_analytics(socket) do
    scope = socket.assigns.current_scope

    analytics =
      Reports.shipment_analytics(scope.organization_id, SiteScoping.default_site_id(scope))

    activity =
      Reports.daily_activity(scope.organization_id, SiteScoping.default_site_id(scope))

    socket
    |> assign(:analytics, analytics)
    |> assign(:activity_chart, activity_chart(activity))
    |> assign_pipeline(analytics)
  end

  defp assign_stock(socket) do
    scope = socket.assigns.current_scope
    organization_id = scope.organization_id
    site_id = scope.current_site_id
    counts = Inventory.counts(organization_id, site_id)
    top_products = Inventory.top_products(organization_id, site_id)

    socket
    |> assign(:stock_counts, counts)
    |> assign(:products_in_stock_count, Inventory.product_count(organization_id, site_id))
    |> assign(:receipts_to_review, GoodsReceipts.count_receipts_to_review(organization_id))
    |> assign(:top_products, top_products)
  end

  def handle_async(:serialisation_balance, result, socket),
    do: {:noreply, SerialisationBalance.assign_result(socket, result)}

  defp assign_pipeline(socket, %{status_counts: counts}) do
    scope = socket.assigns.current_scope

    dispatched =
      Distributor.dispatched_count(scope.organization_id, SiteScoping.default_site_id(scope))

    socket
    |> assign(:pipeline_total, counts |> Map.values() |> Enum.sum())
    |> assign(:pipeline_stages, [
      %{
        status: "draft",
        label: "Draft",
        caption: "Being packed",
        tone: "neutral",
        count: counts["draft"] || 0
      },
      %{
        status: "submitted",
        label: "Submitted",
        caption: "Awaiting review",
        tone: "warning",
        count: counts["submitted"] || 0
      },
      %{
        status: "awaiting_dispatch",
        label: "Awaiting dispatch",
        caption: "Approved, SSCCs issued",
        tone: "info",
        count: max((counts["approved"] || 0) - dispatched, 0)
      },
      %{
        status: "dispatched",
        label: "Dispatched",
        caption: "Left the warehouse",
        tone: "success",
        count: dispatched
      },
      %{
        status: "rejected",
        label: "Rejected",
        caption: "Returned for changes",
        tone: "danger",
        count: counts["rejected"] || 0
      }
    ])
  end

  @chart_green "#698E79"
  @chart_green_muted "#C9D8CF"
  @chart_amber "#C8963E"
  @chart_red "#B5523B"
  @chart_grey "#A3A3A3"

  defp activity_chart(activity) do
    %{
      labels: Enum.map(activity, &Calendar.strftime(&1.date, "%-d %b")),
      datasets: [
        %{
          type: "bar",
          label: "Units received",
          data: Enum.map(activity, & &1.received),
          backgroundColor: @chart_green_muted,
          borderRadius: 4,
          yAxisID: "y"
        },
        %{
          type: "line",
          label: "Shipments approved",
          data: Enum.map(activity, & &1.shipped),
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
        y: %{beginAtZero: true, title: %{display: true, text: "Units"}, ticks: %{precision: 0}},
        y1: %{
          beginAtZero: true,
          position: "right",
          grid: %{drawOnChartArea: false},
          title: %{display: true, text: "Shipments"},
          ticks: %{precision: 0}
        }
      }
    }
  end

  defp pipeline_chart(stages) do
    %{
      labels: Enum.map(stages, & &1.label),
      datasets: [
        %{
          data: Enum.map(stages, & &1.count),
          backgroundColor: [
            @chart_grey,
            @chart_amber,
            @chart_green_muted,
            @chart_green,
            @chart_red
          ],
          borderWidth: 0
        }
      ]
    }
  end

  defp pipeline_options do
    %{
      maintainAspectRatio: false,
      cutout: "68%",
      plugins: %{legend: %{position: "right", labels: %{boxWidth: 10, usePointStyle: true}}}
    }
  end

  defp stock_chart(top_products) do
    %{
      labels: Enum.map(top_products, fn {product, _} -> product_name(product) end),
      datasets: [
        %{
          label: "Units on hand",
          data: Enum.map(top_products, &elem(&1, 1)),
          backgroundColor: @chart_green,
          borderRadius: 4,
          maxBarThickness: 22
        }
      ]
    }
  end

  defp stock_options do
    %{
      indexAxis: "y",
      maintainAspectRatio: false,
      plugins: %{legend: %{display: false}},
      scales: %{
        x: %{beginAtZero: true, ticks: %{precision: 0}},
        y: %{grid: %{display: false}}
      }
    }
  end

  defp product_tour_steps do
    [
      %{
        selector: ~s([data-tour-target="/distributor"]),
        title: "See what needs attention",
        description:
          "Start here for shipments awaiting review, serialisation activity, and warehouse stock health."
      },
      %{
        selector: ~s([data-tour-target="/distributor/shipments"]),
        title: "Approve ready shipments",
        description:
          "Review submitted shipments, return incomplete ones, and track packing drafts."
      },
      %{
        selector: ~s([data-tour-target="/distributor/mobile-users"]),
        title: "Set up mobile packers",
        description: "Add the people who scan, pack, and submit shipments from the mobile app."
      },
      %{
        selector: ~s([data-tour-target="/distributor/receiving"]),
        title: "Receive deliveries",
        description:
          "Record supplier deliveries before their stock becomes available in the warehouse."
      },
      %{
        selector: ~s([data-tour-target="/distributor/products"]),
        title: "Review inventory",
        description:
          "Register the GTINs you distribute, and see the batches, holds, and short-dated stock on hand."
      },
      %{
        selector: ~s([data-tour-target="/org/sites"]),
        title: "Manage warehouse locations",
        description: "Set up the sites where stock is received, stored, and dispatched."
      },
      %{
        selector: ~s([data-tour-target="/distributor/epcis"]),
        title: "Monitor TNT reporting",
        description:
          "Check whether reportable events reached PPB and resolve anything that needs resubmission."
      },
      %{
        selector: ~s([data-tour-target="/distributor/settings"]),
        title: "Keep shipments funded",
        description:
          "Org settings → Billing shows your GS1 Kenya SSCC balance and links to invoices."
      }
    ]
  end

  defp product_name(product), do: product.generic_name || product.brand_name || "Unnamed product"

  defp attention_tone(count, tone) when is_integer(count) and count > 0, do: tone
  defp attention_tone(_count, _tone), do: "neutral"

  defp shipment_tone("submitted"), do: "warning"
  defp shipment_tone("approved"), do: "success"
  defp shipment_tone("rejected"), do: "danger"
  defp shipment_tone(_status), do: "neutral"

  defp shipment_label(nil), do: "Unknown"
  defp shipment_label(status), do: status |> to_string() |> Phoenix.Naming.humanize()

  def render(assigns) do
    assigns =
      assign(
        assigns,
        :pipeline_max,
        assigns.pipeline_stages |> Enum.map(fn stage -> stage.count end) |> Enum.max(fn -> 0 end)
      )

    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor"}
      crumb="Dashboard"
    >
      <.td_dashboard
        id="distributor-dashboard"
        title="Distributor dashboard"
        subtitle="Shipments awaiting review, SSCC issuance, and inventory health across your organization."
      >
        <:actions>
          <.td_button
            id="distributor-dashboard-simulator"
            glyph="play"
            label="Try the simulator"
            tip="Walk through a sample shipment, with voice. Nothing is saved or charged."
            navigate={~p"/distributor/simulator"}
          />
        </:actions>
        <:strip id="distributor-attention">
          <.td_glance_cell
            id="stat-shipments-submitted"
            navigate={~p"/distributor/shipments?#{%{status: "submitted"}}"}
            tone={attention_tone(@analytics.status_counts["submitted"], "warning")}
            value={number(@analytics.status_counts["submitted"] || 0)}
            caption="Awaiting review"
          >
            <:icon><.td_icon name="hourglass" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-shipments-draft"
            navigate={~p"/distributor/shipments?#{%{status: "draft"}}"}
            tone="neutral"
            value={number(@analytics.status_counts["draft"] || 0)}
            caption="Drafts on mobile"
          >
            <:icon><.td_icon name="package" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-near-expiry-link"
            navigate={~p"/distributor/inventory?filter=near"}
            tone={attention_tone(@stock_counts.near, "expiry")}
            value={number(@stock_counts.near || 0)}
            caption={"Expiring within #{@near_expiry_days} days"}
          >
            <:icon><.td_icon name="calendar-x" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-below-reorder"
            navigate={~p"/distributor/inventory?filter=low"}
            tone={attention_tone(@stock_counts.low, "danger")}
            value={number(@stock_counts.low || 0)}
            caption="Below reorder"
          >
            <:icon><.td_icon name="trend-down" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-receipts-to-review"
            navigate={~p"/distributor/receiving?#{%{tab: "review"}}"}
            tone={attention_tone(@receipts_to_review, "warning")}
            value={number(@receipts_to_review || 0)}
            caption="Receipts to review"
          >
            <:icon><.td_icon name="tray-arrow-down" class="size-[18px]" /></:icon>
          </.td_glance_cell>
        </:strip>
        <:strip id="distributor-overview">
          <.td_glance_cell
            id="stat-shipments-approved-month"
            tone="success"
            value={number(@analytics.approved_this_month)}
            caption={"Approved this month · #{number(@analytics.ssccs_issued)} SSCCs"}
          >
            <:icon><.td_icon name="check-circle" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-products-in-stock"
            navigate={~p"/distributor/inventory"}
            tone="neutral"
            value={number(@products_in_stock_count)}
            caption="Products in stock"
          >
            <:icon><.td_icon name="pill" class="size-[18px]" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="stat-active-batches"
            navigate={~p"/distributor/inventory"}
            tone="neutral"
            value={number(@stock_counts.all)}
            caption="Batches in stock"
          >
            <:icon><.td_icon name="stack" class="size-[18px]" /></:icon>
          </.td_glance_cell>
        </:strip>
        <:strip id="distributor-balance">
          <.td_glance_cell
            id="stat-ssccs-issued"
            navigate={
              if(SerialisationBalance.link?(@current_scope),
                do: ~p"/distributor/settings?#{%{tab: "billing"}}"
              )
            }
            tone="info"
            value={SerialisationBalance.summary(@balance)}
            caption={SerialisationBalance.caption(@balance)}
          >
            <:icon><.td_icon name="barcode" class="size-[18px]" /></:icon>
          </.td_glance_cell>
        </:strip>

        <.td_dash_row>
          <.td_dash_card
            id="distributor-activity"
            title="Activity, last 30 days"
            subtitle="Units received into stock and shipments approved per day"
          >
            <div class="dashboard-chart-canvas-wrap">
              <canvas
                id="distributor-activity-chart"
                phx-hook="Chart"
                data-chart-type="bar"
                data-chart-data={Jason.encode!(@activity_chart)}
                data-chart-options={Jason.encode!(activity_options())}
              />
            </div>
          </.td_dash_card>
        </.td_dash_row>

        <.td_dash_row>
          <.td_dash_card
            id="distributor-recent-shipments"
            title="Recent shipments"
            subtitle="Latest activity across all statuses"
          >
            <:actions>
              <.link
                id="distributor-recent-view-all"
                class="td-link"
                navigate={~p"/distributor/shipments"}
              >
                View all
              </.link>
            </:actions>
            <table :if={@analytics.recent_shipments != []} class="td-rows is-fixed">
              <thead>
                <tr>
                  <th class="td-col-order">Order</th>
                  <th class="td-col-status">Status</th>
                  <th>To</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={shipment <- @analytics.recent_shipments}
                  id={"recent-shipment-#{shipment.id}"}
                  class="is-link"
                  phx-click={
                    JS.navigate(
                      ~p"/distributor/shipments/#{shipment.id}?#{%{return_to: "/distributor"}}"
                    )
                  }
                >
                  <td class="td-mono" title={shipment.order_number || shipment.reference}>
                    {shipment.order_number || shipment.reference}
                  </td>
                  <td>
                    <.td_badge
                      tone={shipment_tone(shipment.status)}
                      label={shipment_label(shipment.status)}
                    />
                  </td>
                  <td title={shipment.destination_company}>{shipment.destination_company}</td>
                </tr>
              </tbody>
            </table>
            <p :if={@analytics.recent_shipments == []} class="td-dash-empty">No shipments yet.</p>
          </.td_dash_card>

          <.td_dash_card
            id="distributor-shipment-pipeline"
            title="Shipment pipeline"
            subtitle="Shipments by their current lifecycle stage"
          >
            <div :if={@pipeline_total > 0} class="dashboard-chart-canvas-wrap is-short">
              <canvas
                id="distributor-pipeline-chart"
                phx-hook="Chart"
                data-chart-type="doughnut"
                data-chart-data={Jason.encode!(pipeline_chart(@pipeline_stages))}
                data-chart-options={Jason.encode!(pipeline_options())}
              />
            </div>
            <.td_tick_row
              :for={stage <- @pipeline_stages}
              label={stage.label}
              caption={stage.caption}
              count={stage.count}
              max={@pipeline_max}
              tone={stage.tone}
              navigate={~p"/distributor/shipments?#{%{status: stage.status}}"}
            />
          </.td_dash_card>
        </.td_dash_row>

        <.td_dash_row>
          <.td_dash_card
            id="distributor-stock-by-product"
            title="Stock by product"
            subtitle="Top products by current units on hand"
          >
            <div :if={@top_products != []} class="dashboard-chart-canvas-wrap">
              <canvas
                id="distributor-stock-chart"
                phx-hook="Chart"
                data-chart-type="bar"
                data-chart-data={Jason.encode!(stock_chart(@top_products))}
                data-chart-options={Jason.encode!(stock_options())}
              />
            </div>
            <p :if={@top_products == []} class="td-dash-empty">No stock on hand yet.</p>
          </.td_dash_card>
        </.td_dash_row>
      </.td_dashboard>

      <Layouts.product_tour
        id="distributor-product-tour"
        tour_key={"thamani-distributor-tour-v1-#{@current_scope.user.id}"}
        auto_start={@auto_start_tour?}
        steps={product_tour_steps()}
      />
    </Layouts.distributor_shell>
    """
  end
end
