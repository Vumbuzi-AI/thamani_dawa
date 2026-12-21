defmodule ThamaniDawa.PartnerDocs.Groups do
  @moduledoc """
  The resource groups the docs present the Partner API in: the home page
  cards, the sidebar and the reference breadcrumbs. Groups are small and named
  after what a developer is looking for, so an endpoint such as GLN search is
  findable from the sidebar alone.

  Each group lists its operations by `operationId` in reading order, live ones
  first. Every operation in `ThamaniDawa.PartnerDocs.Spec` belongs to exactly
  one group, and a test holds the two together, so adding an operation to the
  yaml without placing it here fails the build's tests.
  """

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @groups [
    %{
      id: "account",
      title: "Your account",
      summary: "Read your integration's organisation, role, grants and sites.",
      operation_ids: ~w(getMe listLocations)
    },
    %{
      id: "products",
      title: "Products",
      summary: "List your products and look one up by GTIN.",
      operation_ids: ~w(listProducts getProduct)
    },
    %{
      id: "gs1",
      title: "GS1 lookups and GLN search",
      summary:
        "Verify GTINs and GLNs, search GS1 Kenya for GLNs, list your own GLNs, look up a company prefix, parse a raw scanner read, read your serialisation balance and read what GS1 holds inside an SSCC.",
      operation_ids:
        ~w(searchGlns lookupGln listMemberGlns lookupGtin lookupGcp parseScan getSerialisationBalance getSsccContents)
    },
    %{
      id: "contract-manufacturers",
      title: "Contract manufacturers",
      summary: "Manufacturers add and read contract manufacturers and their factory sites.",
      operation_ids:
        ~w(listContractManufacturers getContractManufacturer createContractManufacturer createContractSite)
    },
    %{
      id: "serialisation",
      title: "Serials",
      summary:
        "Manufacturers request serials for a production lot, push their own, and decommission serials.",
      operation_ids:
        ~w(createSerialBatch getSerialBatch listSerials pushSerials decommissionSerials)
    },
    %{
      id: "packing",
      title: "Packing and logistic units",
      summary:
        "Pack serials into shippers and shippers into pallets, unpack them, push a hierarchy and print labels.",
      operation_ids:
        ~w(packLogisticUnit getLogisticUnit unpackLogisticUnit pushHierarchy getLogisticUnitLabel)
    },
    %{
      id: "orders",
      title: "Orders and bulk import",
      summary:
        "Create orders with expected quantities, look them up, or import many orders and shipments from CSV or JSON.",
      operation_ids: ~w(createOrder lookupOrder getOrder createImport)
    },
    %{
      id: "shipments",
      title: "Shipments and dispatch",
      summary:
        "Attach a shipment manifest to an order, record dispatch, cancel before dispatch, and read portal and mobile shipments.",
      operation_ids:
        ~w(createShipment lookupShipment getShipment dispatchShipment cancelShipment listOutboundShipments getOutboundShipment)
    },
    %{
      id: "receiving",
      title: "Receiving",
      summary: "Distributors list incoming consignments and receive deliveries by SSCC.",
      operation_ids: ~w(listIncomingReceipts createReceipt getReceipt)
    },
    %{
      id: "stock",
      title: "Stock and write-offs",
      summary:
        "Read stock on hand, look up what a scan is at a site, and request an expiry write-off or supplier return.",
      operation_ids: ~w(listStock resolveStock createDisposal getDisposal)
    },
    %{
      id: "events",
      title: "EPCIS events and tracing",
      summary:
        "Read and push the EPCIS events recorded for your sites, retry rejected ones, trace an identifier and list active recalls.",
      operation_ids: ~w(listEvents getEvent pushEvent retryEvent traceIdentifier listRecalls)
    },
    %{
      id: "jobs",
      title: "Jobs",
      summary: "Check the state and results of long-running jobs.",
      operation_ids: ~w(getJob listJobResults)
    },
    %{
      id: "webhooks",
      title: "Webhooks",
      summary:
        "Register and manage webhook endpoints, see the delivery log and redeliver a failed delivery.",
      operation_ids:
        ~w(listWebhooks createWebhook getWebhook updateWebhook rotateWebhookSecret sendWebhookTest deleteWebhook listWebhookDeliveries redeliverWebhook)
    }
  ]

  @type group :: %{
          id: String.t(),
          number: String.t(),
          title: String.t(),
          summary: String.t(),
          operations: [Operation.t()],
          live: non_neg_integer(),
          planned: non_neg_integer()
        }

  @doc "The groups in order, each with its operations resolved from the spec and its counts."
  @spec all() :: [group()]
  def all do
    @groups
    |> Enum.with_index(1)
    |> Enum.map(fn {group, index} ->
      operations =
        Enum.map(group.operation_ids, fn id ->
          {:ok, op} = Spec.operation(id)
          op
        end)

      group
      |> Map.delete(:operation_ids)
      |> Map.merge(%{
        number: index |> Integer.to_string() |> String.pad_leading(2, "0"),
        operations: operations,
        live: Enum.count(operations, &Operation.live?/1),
        planned: Enum.count(operations, &(not Operation.live?(&1)))
      })
    end)
  end

  @doc "Every operation id the groups list, in group order."
  def operation_ids, do: Enum.flat_map(@groups, & &1.operation_ids)

  @doc "The group an operation belongs to."
  @spec for_operation(String.t()) :: {:ok, group()} | :error
  def for_operation(operation_id) do
    case Enum.find(all(), fn group -> Enum.any?(group.operations, &(&1.id == operation_id)) end) do
      nil -> :error
      group -> {:ok, group}
    end
  end

  @doc "Totals across the groups: `%{groups:, live:, planned:}`."
  def totals do
    groups = all()

    %{
      groups: length(groups),
      live: Enum.sum_by(groups, & &1.live),
      planned: Enum.sum_by(groups, & &1.planned)
    }
  end
end
