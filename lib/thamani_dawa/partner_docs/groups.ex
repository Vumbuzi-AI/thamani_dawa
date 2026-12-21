defmodule ThamaniDawa.PartnerDocs.Groups do
  @moduledoc """
  The seven resource groups the public docs present the Partner API in: the
  home page cards, the sidebar and the reference breadcrumbs.

  Each group lists its operations by `operationId` in reading order, live ones
  first. Every operation in `ThamaniDawa.PartnerDocs.Spec` belongs to exactly
  one group, and a test holds the two together, so adding an operation to the
  yaml without placing it here fails the build's tests.

  Group names and summaries are the copy deck's ("Resource group summaries",
  8 December 2026).
  """

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @groups [
    %{
      id: "account",
      title: "Account and master data",
      summary:
        "Read your integration's organisation, role, grants and sites, check GTINs and GLNs against GS1, search GS1 Kenya for GLNs and company prefixes, and turn a raw scanner read into its GTIN, serial, lot, expiry and SSCC. Manufacturers can also look up products by GTIN and manage contract manufacturers and their factory sites.",
      operation_ids:
        ~w(getMe listLocations listProducts getProduct lookupGtin lookupGln parseScan searchGlns
           listMemberGlns lookupGcp listContractManufacturers getContractManufacturer
           createContractManufacturer createContractSite)
    },
    %{
      id: "serialisation",
      title: "Serialisation and packing",
      summary:
        "Manufacturers request serials for a production lot, then pack those serials into shippers and shippers into pallets.",
      operation_ids:
        ~w(createSerialBatch getSerialBatch listSerials packLogisticUnit getLogisticUnit pushSerials decommissionSerials unpackLogisticUnit pushHierarchy getLogisticUnitLabel)
    },
    %{
      id: "orders",
      title: "Orders, shipments and dispatch",
      summary:
        "Create orders with expected quantities, attach a shipment manifest, record dispatch, cancel a shipment before dispatch, or import many distributor orders and shipments from CSV or JSON.",
      operation_ids:
        ~w(createOrder lookupOrder getOrder createShipment lookupShipment getShipment dispatchShipment cancelShipment listOutboundShipments getOutboundShipment createImport)
    },
    %{
      id: "receiving",
      title: "Receiving, stock and write-offs",
      summary:
        "Distributors list incoming consignments, receive deliveries by SSCC, read stock on hand, look up what a scan is at a site, and request an expiry write-off or supplier return.",
      operation_ids:
        ~w(listIncomingReceipts createReceipt getReceipt listStock resolveStock createDisposal getDisposal)
    },
    %{
      id: "events",
      title: "Events and jobs",
      summary:
        "Read the EPCIS events recorded for your sites and their reporting state, and check the state and results of long-running jobs.",
      operation_ids:
        ~w(listEvents getEvent getJob listJobResults pushEvent retryEvent traceIdentifier listRecalls)
    },
    %{
      id: "gs1",
      title: "GS1 Kenya account",
      summary:
        "Manufacturers and distributors read their GS1 Kenya serialisation balance. Manufacturers also read what GS1 holds inside an SSCC they minted.",
      operation_ids: ~w(getSerialisationBalance getSsccContents)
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
