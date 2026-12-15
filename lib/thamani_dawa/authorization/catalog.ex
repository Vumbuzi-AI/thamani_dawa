defmodule ThamaniDawa.Authorization.Catalog do
  @moduledoc """
  The single catalogue of capability keys. Every key that can be granted,
  checked or stored lives here; unknown keys are always denied.
  """

  @type entry :: %{
          key: atom(),
          label: String.t(),
          group: String.t(),
          module: :manufacturer | :distributor | :org | :integrations,
          sensitive: boolean(),
          implies: [atom()]
        }

  @entries [
    %{
      key: :mfg_view,
      label: "View manufacturing operations",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: false,
      implies: []
    },
    %{
      key: :mfg_serials_generate,
      label: "Generate serial numbers",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_labels_print,
      label: "Print, reprint and export labels",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_shippers_generate,
      label: "Create shipper SSCCs manually",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_aggregate_shipper,
      label: "Aggregate shipper cartons",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_aggregate_pallet,
      label: "Aggregate pallets",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_reconcile,
      label: "Declare damaged or unused serials and reconcile",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_batch_complete,
      label: "Complete a batch",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_batch_parties_edit,
      label: "Edit batch parties on the packing app",
      group: "Packing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_shipment_prepare,
      label: "Prepare shipments",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view]
    },
    %{
      key: :mfg_shipment_dispatch,
      label: "Confirm dispatch",
      group: "Manufacturing",
      module: :manufacturer,
      sensitive: true,
      implies: [:mfg_view, :mfg_shipment_prepare]
    },
    %{
      key: :dist_view,
      label: "View distribution operations",
      group: "Distribution",
      module: :distributor,
      sensitive: false,
      implies: []
    },
    %{
      key: :dist_receive,
      label: "Receive stock",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_shipment_prepare,
      label: "Create and prepare shipment orders",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_pack_shipper,
      label: "Pack stock into shippers",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_aggregate_pallet,
      label: "Aggregate shippers onto pallets",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view, :dist_pack_shipper]
    },
    %{
      key: :dist_shipment_dispatch,
      label: "Confirm dispatch",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view, :dist_shipment_prepare]
    },
    %{
      key: :dist_returns,
      label: "Manage returns",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_disposals,
      label: "Manage disposals",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_stock_take,
      label: "Record stock takes",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_customers_manage,
      label: "Manage customers",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :dist_billing,
      label: "Manage billing",
      group: "Distribution",
      module: :distributor,
      sensitive: true,
      implies: [:dist_view]
    },
    %{
      key: :integrations_view,
      label: "View integrations",
      group: "Integrations",
      module: :integrations,
      sensitive: false,
      implies: []
    },
    %{
      key: :integrations_retry,
      label: "Retry EPCIS submissions",
      group: "Integrations",
      module: :integrations,
      sensitive: true,
      implies: [:integrations_view]
    },
    %{
      key: :integrations_manage,
      label: "Manage API keys, settings and credentials",
      group: "Integrations",
      module: :integrations,
      sensitive: true,
      implies: [:integrations_view]
    },
    %{
      key: :org_team_view,
      label: "View the team",
      group: "Organization",
      module: :org,
      sensitive: false,
      implies: []
    },
    %{
      key: :org_team_manage,
      label: "Manage the team",
      group: "Organization",
      module: :org,
      sensitive: true,
      implies: [:org_team_view]
    },
    %{
      key: :org_roles_manage,
      label: "Manage roles and permissions",
      group: "Organization",
      module: :org,
      sensitive: true,
      implies: [:org_team_view]
    },
    %{
      key: :org_settings,
      label: "Manage organization settings",
      group: "Organization",
      module: :org,
      sensitive: true,
      implies: []
    }
  ]

  @by_key Map.new(@entries, &{&1.key, &1})

  @mobile_keys [
    :mfg_view,
    :mfg_shippers_generate,
    :mfg_aggregate_shipper,
    :mfg_aggregate_pallet,
    :mfg_batch_parties_edit,
    :mfg_shipment_prepare,
    :mfg_shipment_dispatch,
    :dist_view,
    :dist_receive,
    :dist_shipment_prepare,
    :dist_pack_shipper,
    :dist_aggregate_pallet,
    :dist_shipment_dispatch,
    :dist_returns
  ]

  @presets %{
    printing_operator: [:mfg_view, :mfg_labels_print],
    aggregation_operator: [:mfg_view, :mfg_aggregate_shipper, :mfg_aggregate_pallet],
    production_supervisor: [
      :mfg_view,
      :mfg_batch_complete,
      :mfg_batch_parties_edit,
      :mfg_reconcile,
      :mfg_shipment_prepare
    ],
    dispatch_officer: [:mfg_view, :mfg_shipment_prepare, :mfg_shipment_dispatch],
    receiving_officer: [:dist_view, :dist_receive],
    returns_officer: [:dist_view, :dist_returns],
    distributor_packer: [:dist_view, :dist_pack_shipper],
    distributor_pallet_operator: [:dist_view, :dist_pack_shipper, :dist_aggregate_pallet],
    warehouse_dispatch_officer: [:dist_view, :dist_shipment_prepare, :dist_shipment_dispatch],
    inventory_manager: [
      :dist_view,
      :dist_receive,
      :dist_returns,
      :dist_disposals,
      :dist_stock_take
    ],
    organization_admin: @entries |> Enum.map(& &1.key),
    operator_legacy:
      @entries
      |> Enum.reject(fn entry ->
        entry.key in [
          :mfg_batch_complete,
          :org_team_view,
          :org_team_manage,
          :org_roles_manage,
          :org_settings,
          :dist_billing,
          :integrations_manage
        ]
      end)
      |> Enum.map(& &1.key),
    packer_full: [
      :mfg_view,
      :mfg_aggregate_shipper,
      :mfg_aggregate_pallet,
      :mfg_batch_parties_edit
    ]
  }

  @preset_labels %{
    printing_operator: "Printing Operator",
    aggregation_operator: "Aggregation Operator",
    production_supervisor: "Production Supervisor",
    dispatch_officer: "Dispatch Officer",
    receiving_officer: "Receiving Officer",
    returns_officer: "Returns Officer",
    distributor_packer: "Shipper Packing Operator",
    distributor_pallet_operator: "Pallet Aggregation Operator",
    warehouse_dispatch_officer: "Warehouse/Dispatch Officer",
    inventory_manager: "Inventory Manager",
    organization_admin: "Organization Admin",
    operator_legacy: "Operator (legacy)"
  }

  @preset_modules %{
    printing_operator: [:manufacturer],
    aggregation_operator: [:manufacturer],
    production_supervisor: [:manufacturer],
    dispatch_officer: [:manufacturer],
    receiving_officer: [:distributor],
    returns_officer: [:distributor],
    distributor_packer: [:distributor],
    distributor_pallet_operator: [:distributor],
    warehouse_dispatch_officer: [:distributor],
    inventory_manager: [:distributor],
    organization_admin: [:manufacturer, :distributor, :org, :integrations],
    operator_legacy: [:manufacturer, :distributor, :integrations],
    packer_full: [:manufacturer]
  }

  @doc "Normalizes a stored string or atom into a catalogue atom."
  def normalize(key) when is_atom(key), do: if(known?(key), do: key, else: nil)

  def normalize(key) when is_binary(key) do
    atom =
      key
      |> String.replace(".", "_")
      |> String.to_existing_atom()

    if known?(atom), do: atom, else: nil
  rescue
    ArgumentError -> nil
  end

  def normalize(_key), do: nil

  @doc "The dotted string form used for stored capabilities."
  def key_string(key) when is_atom(key), do: key |> Atom.to_string() |> String.replace("_", ".")
  def key_string(key) when is_binary(key), do: key

  @doc "Every catalogue entry."
  def all, do: @entries

  @doc "All valid capability atoms."
  def keys, do: Enum.map(@entries, & &1.key)

  @doc "Looks up one catalogue entry."
  def get(key), do: Map.get(@by_key, key)

  @doc "Whether a key belongs to the catalogue."
  def known?(key), do: is_map(Map.get(@by_key, key))

  @doc "Catalogue entries relevant to an organization's operating models."
  def entries_for_models(operating_models) do
    model_atoms =
      Enum.map(operating_models, fn
        model when is_atom(model) -> model
        model when is_binary(model) -> String.to_existing_atom(model)
      end)

    Enum.filter(@entries, fn entry ->
      entry.module in [:org, :integrations] or entry.module in model_atoms
    end)
  end

  @doc "Capabilities that may be assigned to a mobile packing user."
  def mobile_capability_entries(operating_models) do
    entries = entries_for_models(operating_models)
    Enum.filter(entries, &(&1.key in @mobile_keys))
  end

  @doc """
  Every currently supported mobile permission for one portal side.
  """
  def default_mobile_capabilities(module) when module in [:manufacturer, :distributor] do
    module
    |> List.wrap()
    |> mobile_capability_entries()
    |> Enum.map(&key_string(&1.key))
    |> Enum.sort()
  end

  @doc """
  True when a mobile user's stored capabilities include at least one
  catalogue entry for the given operating module (`:manufacturer` or
  `:distributor`).
  """
  def mobile_user_matches_module?(capabilities, module)
      when module in [:manufacturer, :distributor] and is_list(capabilities) do
    Enum.any?(capabilities, fn cap ->
      case normalize(cap) do
        nil -> false
        key -> get(key).module == module
      end
    end)
  end

  @doc "Groups an entry list for display, preserving catalogue order."
  def grouped(entries) when is_list(entries) do
    entries
    |> Enum.group_by(& &1.group)
    |> Enum.sort_by(fn {group, _entries} -> group end)
  end

  @doc "Capabilities for a preset, restricted to the modules an organization runs."
  def preset_capabilities(preset_key, operating_models \\ [])

  def preset_capabilities(:packer_full, _operating_models) do
    expand(@presets.packer_full)
  end

  def preset_capabilities(preset_key, operating_models) do
    model_atoms =
      Enum.map(operating_models, fn
        model when is_atom(model) -> model
        model when is_binary(model) -> String.to_existing_atom(model)
      end)

    modules =
      Map.get(@preset_modules, preset_key, []) ++
        case preset_key do
          :organization_admin -> [:org, :integrations]
          _ -> []
        end

    mapped_modules =
      Enum.map(modules, fn
        :manufacturer -> if :manufacturer in model_atoms, do: :manufacturer, else: nil
        :distributor -> if :distributor in model_atoms, do: :distributor, else: nil
        other -> other
      end)

    allowed_modules = Enum.reject(mapped_modules, &is_nil/1)

    keys = Map.get(@presets, preset_key, [])

    filtered =
      Enum.filter(keys, fn key ->
        key
        |> get()
        |> Map.fetch!(:module)
        |> then(&(&1 in allowed_modules))
      end)

    expand(filtered)
  end

  @doc "Presets that may be seeded for an organization's operating models."
  def preset_keys_for(operating_models) do
    model_atoms =
      Enum.map(operating_models, fn
        model when is_atom(model) -> model
        model when is_binary(model) -> String.to_existing_atom(model)
      end)

    @preset_modules
    |> Enum.filter(fn {_preset, modules} ->
      Enum.any?(modules, fn
        :manufacturer -> :manufacturer in model_atoms
        :distributor -> :distributor in model_atoms
        other -> other in [:org, :integrations]
      end)
    end)
    |> Enum.map(fn {preset, _modules} -> preset end)
    |> Enum.reject(&(&1 == :packer_full))
  end

  @doc "The business label of a preset."
  def preset_label(preset_key), do: Map.get(@preset_labels, preset_key)

  @doc "The capabilities implied by granting a key, including the key itself."
  def expand([key | rest]) when is_atom(key) do
    ([key | Map.get(@by_key, key, %{implies: []}).implies] ++ expand(rest))
    |> Enum.uniq()
  end

  def expand(_), do: []

  @doc "Capabilities for an organization admin on the given modules."
  def admin_capabilities(operating_models) do
    model_atoms =
      Enum.map(operating_models, fn
        model when is_atom(model) -> model
        model when is_binary(model) -> String.to_existing_atom(model)
      end)

    modules =
      [:org, :integrations] ++
        Enum.filter([:manufacturer, :distributor], &(&1 in model_atoms))

    @entries
    |> Enum.filter(&(&1.module in modules))
    |> Enum.map(& &1.key)
    |> expand()
  end
end
