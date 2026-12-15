defmodule ThamaniDawa.Authorization.CatalogIntegrityTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Authorization.Catalog

  test "every catalogue entry is complete, unique and internally consistent" do
    entries = Catalog.all()
    keys = Enum.map(entries, & &1.key)

    assert length(keys) == length(Enum.uniq(keys))

    for entry <- entries do
      assert is_atom(entry.key)
      assert is_binary(entry.label) and entry.label != ""
      assert is_binary(entry.group) and entry.group != ""
      assert entry.module in [:manufacturer, :distributor, :org, :integrations]
      assert is_boolean(entry.sensitive)
      assert is_list(entry.implies)

      for implied <- entry.implies do
        assert Catalog.known?(implied)
        refute implied == entry.key
      end
    end
  end

  test "every stored dotted string round-trips to its catalogue atom" do
    for key <- Catalog.keys() do
      stored = Catalog.key_string(key)

      assert String.contains?(stored, ".") or String.contains?(key |> Atom.to_string(), "_")
      assert Catalog.normalize(stored) == key
      assert Catalog.normalize(key) == key
      assert Catalog.get(key).key == key
    end
  end

  test "unknown atoms, strings and values normalize to nil" do
    refute Catalog.normalize(:not_a_capability)
    refute Catalog.normalize("not.a.capability")
    refute Catalog.normalize(123)
  end

  test "implied reads are included and preserve catalogue keys" do
    for entry <- Catalog.all() do
      expanded = Catalog.expand([entry.key])

      assert entry.key in expanded

      for implied <- entry.implies do
        assert implied in expanded
      end

      assert Enum.all?(expanded, &Catalog.known?/1)
    end

    assert MapSet.new(Catalog.expand([:mfg_shipment_dispatch, :dist_shipment_dispatch])) ==
             MapSet.new(Catalog.expand([:dist_shipment_dispatch, :mfg_shipment_dispatch]))
  end

  test "module filtering and admin capabilities follow operating models" do
    manufacturer = Catalog.entries_for_models([:manufacturer])
    distributor = Catalog.entries_for_models([:distributor])
    both = Catalog.entries_for_models([:manufacturer, :distributor])

    assert Enum.all?(manufacturer, &(&1.module in [:manufacturer, :org, :integrations]))
    assert Enum.all?(distributor, &(&1.module in [:distributor, :org, :integrations]))
    assert length(both) > length(manufacturer)
    assert length(both) > length(distributor)

    assert Catalog.admin_capabilities([:manufacturer]) ==
             Catalog.expand(Enum.map(Catalog.entries_for_models([:manufacturer]), & &1.key))

    assert MapSet.new(Catalog.admin_capabilities([:pharmacy, :laboratory])) ==
             MapSet.new(
               Catalog.expand(
                 Enum.map(Catalog.entries_for_models([:pharmacy, :laboratory]), & &1.key)
               )
             )
  end

  test "every seeded preset has a label, modules and valid capabilities" do
    for preset <- Catalog.preset_keys_for([:manufacturer, :distributor]) do
      assert is_binary(Catalog.preset_label(preset))
      assert Catalog.preset_capabilities(preset, [:manufacturer, :distributor]) != []
      assert Catalog.preset_capabilities(preset, []) != nil

      assert Enum.all?(
               Catalog.preset_capabilities(preset, [:manufacturer, :distributor]),
               &Catalog.known?/1
             )
    end
  end

  test "packer presets bypass operating-model filtering" do
    assert Catalog.preset_capabilities(:packer_full, []) ==
             Catalog.preset_capabilities(:packer_full, [:manufacturer])

    assert :mfg_batch_parties_edit in Catalog.preset_capabilities(:packer_full, [])
    refute :mfg_batch_complete in Catalog.preset_capabilities(:packer_full, [])

    assert :packer_full not in Catalog.preset_keys_for([:manufacturer, :distributor])
  end

  test "mobile permissions expose task capabilities and their dependencies" do
    manufacturer_keys =
      [:manufacturer]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(& &1.key)

    distributor_keys =
      [:distributor]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(& &1.key)

    assert :mfg_shippers_generate in manufacturer_keys
    assert :mfg_aggregate_pallet in manufacturer_keys
    assert :dist_receive in distributor_keys
    assert :dist_returns in distributor_keys
    assert :dist_pack_shipper in distributor_keys
    assert :dist_aggregate_pallet in distributor_keys
    refute :org_roles_manage in manufacturer_keys
    refute :dist_billing in distributor_keys

    assert MapSet.new(Catalog.expand([:dist_aggregate_pallet])) ==
             MapSet.new([:dist_view, :dist_pack_shipper, :dist_aggregate_pallet])
  end

  test "admin and legacy presets preserve their intended boundaries" do
    assert MapSet.new(
             Catalog.preset_capabilities(:organization_admin, [:manufacturer, :distributor])
           ) ==
             MapSet.new(Catalog.keys())

    legacy = Catalog.preset_capabilities(:operator_legacy, [:manufacturer, :distributor])

    refute :mfg_batch_complete in legacy
    refute :org_roles_manage in legacy
    refute :org_settings in legacy
    refute :dist_billing in legacy
    refute :integrations_manage in legacy
    assert :mfg_view in legacy
    assert :dist_view in legacy
  end

  test "grouped entries preserve every entry exactly once" do
    entries = Catalog.entries_for_models([:manufacturer, :distributor])

    grouped =
      Enum.flat_map(Catalog.grouped(entries), fn {_group, group_entries} -> group_entries end)

    assert length(grouped) == length(entries)
    assert MapSet.new(grouped) == MapSet.new(entries)
  end
end
