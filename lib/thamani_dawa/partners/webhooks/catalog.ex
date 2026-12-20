defmodule ThamaniDawa.Partners.Webhooks.Catalog do
  @moduledoc """
  Every webhook event Thamani Dawa sends, grouped for the portal and the docs.

  Each event names the integration roles it reaches, a one-line description,
  and a sample `data` object. Subscribing to `"*"` (`all/0`) receives every
  event the integration's role can get, including ones added later.
  """

  @all "*"

  @groups [
    %{
      key: "orders",
      title: "Orders",
      description:
        "Partner orders your integration created through the API, a CSV import or the MCP.",
      events: [
        %{
          type: "order.created",
          roles: [:manufacturer, :distributor],
          description: "A new order was accepted. Retries of the same order do not repeat it.",
          sample: :order
        },
        %{
          type: "order.updated",
          roles: [:manufacturer, :distributor],
          description:
            "The order's state changed: a shipment against it was created, dispatched or cancelled.",
          sample: :order
        }
      ]
    },
    %{
      key: "partner_shipments",
      title: "Partner API shipments",
      description: "Shipments your integration created against its orders through the API.",
      events: [
        %{
          type: "shipment.created",
          roles: [:manufacturer, :distributor],
          description: "A shipment was created against one of your orders.",
          sample: :partner_shipment
        },
        %{
          type: "shipment.dispatched",
          roles: [:manufacturer, :distributor],
          description:
            "A shipment left the site and its shipping event was queued for the PPB Hub.",
          sample: :partner_shipment
        },
        %{
          type: "shipment.cancelled",
          roles: [:manufacturer, :distributor],
          description: "A shipment was cancelled before dispatch.",
          sample: :partner_shipment
        }
      ]
    },
    %{
      key: "outbound_shipments",
      title: "Portal and mobile shipments",
      description:
        "Shipments your team prepares in the portal or the mobile app, at the sites this integration may act from.",
      events: [
        %{
          type: "outbound_shipment.created",
          roles: [:manufacturer, :distributor],
          description: "A shipment or supplier return was started.",
          sample: :outbound_shipment
        },
        %{
          type: "outbound_shipment.submitted",
          roles: [:manufacturer, :distributor],
          description: "A shipment was submitted for approval.",
          sample: :outbound_shipment
        },
        %{
          type: "outbound_shipment.approved",
          roles: [:distributor],
          description: "A submitted shipment was approved and can be shipped.",
          sample: :outbound_shipment
        },
        %{
          type: "outbound_shipment.rejected",
          roles: [:distributor],
          description: "A submitted shipment was sent back, with the reason.",
          sample: :outbound_shipment
        },
        %{
          type: "outbound_shipment.dispatched",
          roles: [:manufacturer, :distributor],
          description: "A shipment was dispatched. The payload lists its SSCCs and lines.",
          sample: :outbound_shipment
        },
        %{
          type: "outbound_shipment.cancelled",
          roles: [:manufacturer, :distributor],
          description: "A shipment was cancelled, or a draft with nothing picked was deleted.",
          sample: :outbound_shipment
        }
      ]
    },
    %{
      key: "receipts",
      title: "Goods receipts",
      description:
        "Stock received at your sites from any source: the portal, the mobile app or the API.",
      events: [
        %{
          type: "receipt.created",
          roles: [:distributor],
          description: "Stock was received and posted. The payload lists what arrived.",
          sample: :receipt
        },
        %{
          type: "receipt.reviewed",
          roles: [:distributor],
          description: "A receipt flagged for review was marked reviewed.",
          sample: :receipt
        }
      ]
    },
    %{
      key: "batches",
      title: "Serial batches and SSCCs",
      description:
        "Manufacturing batches, their serial numbers, and the shippers and pallets packed from them.",
      events: [
        %{
          type: "batch.created",
          roles: [:manufacturer],
          description: "A batch was created for a product.",
          sample: :batch
        },
        %{
          type: "batch.serials_generated",
          roles: [:manufacturer],
          description: "A serial generation run finished for a batch.",
          sample: :batch_generation
        },
        %{
          type: "batch.packing_confirmed",
          roles: [:manufacturer],
          description: "Packing was confirmed for a print-now batch.",
          sample: :batch
        },
        %{
          type: "batch.completed",
          roles: [:manufacturer],
          description: "Manufacturing was completed for a batch.",
          sample: :batch
        },
        %{
          type: "logistic_unit.packed",
          roles: [:manufacturer],
          description:
            "A shipper or pallet SSCC was packed and its packing event queued for the PPB Hub, from the portal, the mobile app or the API.",
          sample: :logistic_unit
        }
      ]
    },
    %{
      key: "jobs",
      title: "Jobs",
      description: "Long-running API work such as imports and serial allocation.",
      events: [
        %{
          type: "job.completed",
          roles: [:manufacturer, :distributor],
          description: "A job finished successfully.",
          sample: :job
        },
        %{
          type: "job.failed",
          roles: [:manufacturer, :distributor],
          description: "A job stopped with an error.",
          sample: :job
        }
      ]
    },
    %{
      key: "reporting",
      title: "PPB Hub reporting",
      description: "EPCIS events Thamani Dawa reported to the PPB Hub on your behalf.",
      events: [
        %{
          type: "event.confirmed",
          roles: [:manufacturer, :distributor],
          description: "The Hub accepted an event.",
          sample: :epcis
        },
        %{
          type: "event.rejected",
          roles: [:manufacturer, :distributor],
          description: "The Hub, or Thamani Dawa's checks, rejected an event.",
          sample: :epcis
        },
        %{
          type: "event.unknown",
          roles: [:manufacturer, :distributor],
          description:
            "The Hub's answer could not be confirmed. Check the event before resending.",
          sample: :epcis
        }
      ]
    }
  ]

  @events Enum.flat_map(@groups, fn group ->
            Enum.map(group.events, &Map.put(&1, :group, group.key))
          end)

  @types Enum.map(@events, & &1.type)

  @doc "The subscription value that means every event, now and later."
  def all, do: @all

  @doc "Every event type that can be subscribed to, in catalogue order."
  def types, do: @types

  @doc "Event types plus the all-events value: what an endpoint may store."
  def subscribable, do: [@all | @types]

  @doc "Groups with their events, limited to those `role` receives (all roles when nil)."
  def groups(role \\ nil) do
    for group <- @groups,
        events = Enum.filter(group.events, &for_role?(&1, role)),
        events != [],
        do: %{group | events: events}
  end

  @doc "Event types `role` receives."
  def types_for(role), do: for(event <- @events, for_role?(event, role), do: event.type)

  def fetch(type) do
    case Enum.find(@events, &(&1.type == type)) do
      nil -> :error
      event -> {:ok, event}
    end
  end

  def description(type) do
    case fetch(type) do
      {:ok, event} -> event.description
      :error -> nil
    end
  end

  defp for_role?(_event, nil), do: true
  defp for_role?(event, role), do: role in event.roles

  @doc "A full sample envelope for `type`, as an endpoint would receive it."
  def sample_envelope(type) do
    data =
      case fetch(type) do
        {:ok, event} -> sample(event.sample)
        :error -> sample(:test)
      end

    %{
      "id" => "6f1c2a9e-7d3b-4c55-9a0e-2b8f4d1e7c10",
      "type" => type,
      "created_at" => "2026-12-20T09:30:00Z",
      "data" => data
    }
  end

  @doc "The `data` of a test delivery."
  def test_data(endpoint_id) do
    %{
      "message" => "Test delivery from Thamani Dawa. No action is needed.",
      "endpoint_id" => endpoint_id
    }
  end

  defp sample(:order) do
    %{
      "id" => "0b6a8f4e-3c21-4d7a-9e55-1f2b3c4d5e6f",
      "external_order_id" => "PO-2026-0142",
      "ship_from_gln" => "6160000000017",
      "destination_gln" => "6160000000024",
      "lines" => [%{"gtin" => "06160000000031", "quantity" => 120}],
      "state" => "open",
      "created_at" => "2026-12-20T09:30:00Z",
      "updated_at" => "2026-12-20T09:30:00Z"
    }
  end

  defp sample(:partner_shipment) do
    %{
      "id" => "5d2e7a10-8b4f-4c3e-a1d2-6e7f8a9b0c1d",
      "order_id" => "0b6a8f4e-3c21-4d7a-9e55-1f2b3c4d5e6f",
      "external_shipment_id" => "DN-88231",
      "allocation_state" => "confirmed",
      "physical_state" => "dispatched",
      "event_time" => "2026-12-20T11:05:00Z",
      "ssccs" => ["161600000000000018"],
      "epcis_state" => "queued",
      "created_at" => "2026-12-20T09:30:00Z",
      "updated_at" => "2026-12-20T11:05:00Z"
    }
  end

  defp sample(:outbound_shipment) do
    %{
      "id" => "distributor-4182",
      "source" => "distributor",
      "kind" => "shipment",
      "transfer_kind" => nil,
      "reference" => "SHP-2026-004182",
      "order_number" => "SO-7781",
      "status" => "shipped",
      "origin" => %{
        "gln" => "6160000000017",
        "company" => "Mombasa Road Warehouse",
        "site_id" => 12
      },
      "destination" => %{
        "gln" => "6160000000024",
        "company" => "Westlands Pharmacy",
        "city" => "Nairobi",
        "country" => "KE"
      },
      "rejection_reason" => nil,
      "ssccs" => ["161600000000000018"],
      "pallet_ssccs" => [],
      "lines" => [
        %{
          "gtin" => "06160000000031",
          "lot" => "L2412",
          "expiry_date" => "2028-06-30",
          "quantity" => 120
        }
      ],
      "submitted_at" => "2026-12-20T08:10:00Z",
      "approved_at" => "2026-12-20T08:40:00Z",
      "shipped_at" => "2026-12-20T09:30:00Z",
      "cancelled_at" => nil,
      "created_at" => "2026-12-19T16:02:00Z",
      "updated_at" => "2026-12-20T09:30:00Z"
    }
  end

  defp sample(:receipt) do
    %{
      "id" => 9120,
      "number" => "GRN-2026-009120",
      "received_at" => "2026-12-20T09:30:00Z",
      "origin_gln" => "6160000000017",
      "origin_company" => "Acme Pharmaceuticals",
      "needs_review" => false,
      "site_ids" => [12],
      "lines" => [
        %{
          "gtin" => "06160000000031",
          "lot" => "L2412",
          "expiry_date" => "2028-06-30",
          "sscc" => "161600000000000018",
          "quantity" => 120
        }
      ],
      "missing" => []
    }
  end

  defp sample(:batch) do
    %{
      "id" => 771,
      "gtin" => "06160000000031",
      "product_name" => "Amoxicillin 500 mg capsules",
      "lot" => "L2412",
      "status" => "prepared",
      "production_date" => "2026-12-01",
      "expiry_date" => "2028-06-30",
      "serials_generated" => 1200,
      "serials_packed" => 0,
      "packing_confirmed_at" => nil,
      "completed_at" => nil,
      "created_at" => "2026-12-20T09:30:00Z"
    }
  end

  defp sample(:batch_generation) do
    Map.put(sample(:batch), "generation", %{
      "id" => 3301,
      "status" => "completed",
      "serials_requested" => 1200,
      "serials_confirmed" => 1200,
      "shippers_confirmed" => 10,
      "completed_at" => "2026-12-20T09:30:00Z"
    })
  end

  defp sample(:logistic_unit) do
    %{
      "id" => 5520,
      "sscc" => "161600000000000018",
      "kind" => "shipper",
      "children" => [],
      "lines" => [
        %{
          "gtin" => "06160000000031",
          "lot" => "L2412",
          "expiry_date" => "2028-06-30",
          "quantity" => 120
        }
      ],
      "serials" => ["A1B2C3D4E5", "A1B2C3D4E6"],
      "packed_at" => "2026-12-20T09:30:00Z"
    }
  end

  defp sample(:job) do
    %{
      "id" => "a3c9e1f2-4b5d-4e6f-8a7b-9c0d1e2f3a4b",
      "kind" => "import",
      "state" => "succeeded",
      "shipment_id" => nil,
      "created_at" => "2026-12-20T09:28:00Z",
      "updated_at" => "2026-12-20T09:30:00Z"
    }
  end

  defp sample(:epcis) do
    %{
      "id" => "e2b7c4d1-9f3a-4c8e-b5d6-7a1f2e3c4b5a",
      "type" => "shipping",
      "occurred_at" => "2026-12-20T09:30:00Z",
      "epcis_state" => "confirmed",
      "attempts" => 1,
      "rejection" => nil
    }
  end

  defp sample(:test), do: test_data("8c4f0e2a-1b3d-4a5c-9e7f-0a1b2c3d4e5f")
end
