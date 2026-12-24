defmodule ThamaniDawaWeb.SiteLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.ContractManufacturers
  alias ThamaniDawa.Grp
  alias ThamaniDawa.Grp.Licence
  alias ThamaniDawa.GS1.GlnLocation
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.DistributorPagination

  @default_filters %{activities: "", status: ""}

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:search, "")
     |> assign(:filters, @default_filters)
     |> assign(:page, 1)
     |> assign(:page_info, %{page_number: 1, total_pages: 1, total_entries: 0})
     |> assign(:show_onboarding_site_form?, false)
     |> assign(:contract_manufacturer, nil)
     |> assign(:contract_manufacturer_options, [])
     |> assign(:requested_contract_gln, nil)
     |> assign_sites()}
  end

  def handle_params(params, _url, socket) do
    page = String.to_integer(Map.get(params, "page", "1"))
    search = Map.get(params, "search", "")

    socket =
      socket
      |> assign(:page, page)
      |> assign(:search, search)
      |> assign_sites()

    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, params) do
    organization_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(organization_id)

    manufacturer = ContractManufacturers.get(organization_id, params["contract_manufacturer_id"])

    socket
    |> assign(form: to_form(contract_site_changeset(manufacturer), as: :site), site: nil)
    |> assign(:contract_manufacturer, manufacturer)
    |> assign(:requested_contract_gln, params["gln"])
    |> assign(:contract_manufacturer_options, contract_manufacturer_options(organization_id))
    |> assign(:back_path, back_path(params, ~p"/org/sites"))
    |> assign(:gln_check, :idle)
    |> assign(:operating_models, organization.operating_models)
    |> assign(:gs1_company_prefixes, site_prefixes(organization.id, manufacturer))
    |> assign_member_glns(organization)
    |> assign(:canonical_location, nil)
    |> assign(:gln_directory, :not_found)
    |> assign(:onboarding_progress, Organizations.onboarding_progress(organization))
  end

  defp apply_action(socket, :edit, %{"id" => id} = params) do
    organization_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(organization_id)
    site = Sites.get_site!(organization_id, id)

    socket =
      socket
      |> assign(form: to_form(Site.changeset(site, %{}), as: :site), site: site)
      |> assign(
        :contract_manufacturer,
        ContractManufacturers.get(organization_id, site.contract_manufacturer_id)
      )
      |> assign(:back_path, back_path(params, ~p"/org/sites"))
      |> assign(:gln_check, nil)
      |> assign(:operating_models, organization.operating_models)
      |> assign(:gs1_glns, [])
      |> assign(:gs1_glns_loading?, false)
      |> assign(:gs1_glns_error, nil)
      |> assign(:taken_glns, MapSet.new())
      |> assign(:gln_query, "")
      |> assign(:canonical_location, nil)
      |> assign(:gln_directory, :not_found)

    lookup_site_gln(socket, organization, site)
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(form: nil, site: nil, back_path: ~p"/org/sites")
    |> assign(:gln_check, nil)
    |> assign(:operating_models, [])
    |> assign(:gs1_glns, [])
    |> assign(:gs1_glns_loading?, false)
    |> assign(:gs1_glns_error, nil)
    |> assign(:taken_glns, MapSet.new())
    |> assign(:gln_query, "")
    |> assign(:canonical_location, nil)
    |> assign(:gln_directory, :not_found)
  end

  def handle_event("validate", _, %{assigns: %{live_action: :index}} = socket) do
    {:noreply, socket}
  end

  def handle_event("validate", %{"_target" => ["gln_query"], "gln_query" => query}, socket) do
    {:noreply, assign(socket, :gln_query, query)}
  end

  def handle_event(
        "validate",
        %{"_target" => ["site", "contract_manufacturer_id"], "site" => attrs},
        %{assigns: %{live_action: :new}} = socket
      ) do
    organization = Organizations.get_organization!(socket.assigns.current_scope.organization_id)
    manufacturer = ContractManufacturers.get(organization.id, attrs["contract_manufacturer_id"])

    {:noreply,
     socket
     |> assign(:contract_manufacturer, manufacturer)
     |> assign(:requested_contract_gln, nil)
     |> assign(:form, to_form(contract_site_changeset(manufacturer), as: :site))
     |> assign(:gs1_company_prefixes, site_prefixes(organization.id, manufacturer))
     |> assign(:canonical_location, nil)
     |> assign(:gln_check, :idle)
     |> assign_member_glns(organization)}
  end

  def handle_event("validate", %{"site" => attrs} = params, socket) do
    attrs = apply_activity_choice(attrs)
    changeset = Site.changeset(socket.assigns.site || socket.assigns.form.source.data, attrs)

    socket =
      socket
      |> assign(:form, to_form(changeset, as: :site, action: :validate))
      |> maybe_check_gln(params, attrs)

    {:noreply, socket}
  end

  def handle_event(
        "save",
        %{"site" => _attrs},
        %{assigns: %{live_action: :edit, gln_directory: :loading}} = socket
      ) do
    {:noreply,
     put_flash(
       socket,
       :error,
       "Still checking this GLN with the GS1 directory. Press Save again in a moment."
     )}
  end

  def handle_event("save", %{"site" => attrs}, %{assigns: %{live_action: :edit}} = socket) do
    save_site(socket, :edit, apply_activity_choice(attrs))
  end

  def handle_event("save", %{"site" => attrs}, socket) do
    attrs = apply_activity_choice(attrs)

    cond do
      socket.assigns.gln_check == :checking ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Still checking the GLN with the GS1 registry. Press Save again in a moment."
         )}

      socket.assigns.gln_check == :idle ->
        {:noreply,
         socket
         |> check_gln(attrs)
         |> put_flash(
           :error,
           "Checking the GLN with the GS1 registry. Press Save again in a moment."
         )}

      socket.assigns.gln_check == :prefix_mismatch ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This GLN does not belong to your verified GS1 company prefix."
         )}

      match?({:inactive, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This GLN was found in the registry but isn't currently active."
         )}

      match?({:taken, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         put_flash(socket, :error, "This GLN is already registered to another location.")}

      not match?({:matched, _, _}, socket.assigns.gln_check) ->
        {:noreply, put_flash(socket, :error, "Enter a valid, GS1-verified GLN before saving.")}

      true ->
        save_site(socket, :new, attrs)
    end
  end

  def handle_event("pick_gln", %{"gln" => gln}, socket) do
    row = Enum.find(socket.assigns.gs1_glns, &(&1["gln"] == gln))

    if row && gln_pickable?(row, socket.assigns.taken_glns) do
      location = directory_location(row)
      attrs = %{"gln" => location.gln}

      {:noreply,
       socket
       |> assign(
         :form,
         to_form(location_changeset(socket.assigns.form.source, attrs, location), as: :site)
       )
       |> assign(:canonical_location, location)
       |> check_gln(attrs)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("enter_contract_gln", _params, socket) do
    {:noreply,
     socket
     |> assign(:gs1_glns, [])
     |> assign(:canonical_location, nil)
     |> assign(:gln_check, :idle)
     |> assign(
       :form,
       to_form(contract_site_changeset(socket.assigns.contract_manufacturer), as: :site)
     )}
  end

  def handle_event("clear_gln", _params, socket) do
    {:noreply,
     socket
     |> assign(:gln_check, :idle)
     |> assign(:canonical_location, nil)
     |> assign(
       :form,
       to_form(contract_site_changeset(socket.assigns.contract_manufacturer), as: :site)
     )}
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, socket |> assign(search: search, page: 1) |> assign_sites()}
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["activities", "status"] do
    key = String.to_existing_atom(field)

    {:noreply,
     socket |> assign(:filters, %{socket.assigns.filters | key => value}) |> assign_sites()}
  end

  def handle_event("clear_filters", _params, socket) do
    {:noreply, socket |> assign(:filters, @default_filters) |> assign_sites()}
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    site = Sites.get_site!(organization_id, id)

    case Sites.update_site(site, %{is_active: !site.is_active}) do
      {:ok, _updated} ->
        {:noreply, assign_sites(socket)}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Could not update site.")}
    end
  end

  def handle_event("open_onboarding_site", _params, socket) do
    {:noreply, assign(socket, :show_onboarding_site_form?, true)}
  end

  def handle_event("close_onboarding_site", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_onboarding_site_form?, false)
     |> assign(:gln_check, :idle)
     |> assign(:canonical_location, nil)
     |> assign(:form, to_form(Site.changeset(%Site{}, %{}), as: :site))}
  end

  def handle_event("continue_onboarding", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/onboarding?complete=1")}
  end

  def handle_async(:member_glns, {:ok, {:ok, rows}}, socket) do
    socket = put_member_glns(socket, rows)

    requested = socket.assigns.contract_manufacturer && socket.assigns.requested_contract_gln

    cond do
      not is_binary(requested) ->
        {:noreply, socket}

      Enum.any?(socket.assigns.gs1_glns, &(&1["gln"] == requested)) ->
        handle_event("pick_gln", %{"gln" => requested}, socket)

      true ->
        attrs = %{"gln" => requested}

        {:noreply,
         socket
         |> assign(:gs1_glns, [])
         |> assign(
           :form,
           to_form(Site.changeset(socket.assigns.form.source.data, attrs), as: :site)
         )
         |> check_gln(attrs)}
    end
  end

  def handle_async(:member_glns, _result, socket) do
    {:noreply,
     assign(socket,
       gs1_glns_loading?: false,
       gs1_glns_error: "GS1 GLNs could not be loaded. You can enter the GLN manually."
     )}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :verified, licence}}, socket) do
    name = Licence.name(licence)
    address = Licence.address(licence)
    gln = Map.get(licence, "gln")

    if site_gln_taken?(socket, gln) do
      {:noreply, assign(socket, :gln_check, {:taken, name, address})}
    else
      {:noreply,
       socket
       |> assign(:gln_check, {:matched, name, address})
       |> autofill_site_fields(name, address)}
    end
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :inactive, licence}}, socket) do
    {:noreply,
     assign(socket, :gln_check, {:inactive, Licence.name(licence), Licence.address(licence)})}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :not_verified}}, socket) do
    {:noreply, assign(socket, :gln_check, :not_found)}
  end

  def handle_async(:gln_lookup, {:ok, {:error, _reason}}, socket) do
    {:noreply, assign(socket, :gln_check, :unavailable)}
  end

  def handle_async(:gln_lookup, {:exit, _reason}, socket) do
    {:noreply, assign(socket, :gln_check, :unavailable)}
  end

  def handle_async(
        :site_gln_directory,
        {:ok, {:ok, location}},
        %{assigns: %{live_action: :edit}} = socket
      ) do
    {:noreply, apply_directory_location(socket, location)}
  end

  def handle_async(
        :site_gln_directory,
        {:ok, :unavailable},
        %{assigns: %{live_action: :edit}} = socket
      ) do
    {:noreply, assign(socket, :gln_directory, :unavailable)}
  end

  def handle_async(
        :site_gln_directory,
        {:ok, :not_found},
        %{assigns: %{live_action: :edit}} = socket
      ) do
    {:noreply, assign(socket, :gln_directory, :not_found)}
  end

  def handle_async(:site_gln_directory, {:ok, _result}, socket) do
    {:noreply, socket}
  end

  def handle_async(
        :site_gln_directory,
        {:exit, _reason},
        %{assigns: %{live_action: :edit}} = socket
      ) do
    {:noreply, assign(socket, :gln_directory, :unavailable)}
  end

  def handle_async(:site_gln_directory, {:exit, _reason}, socket) do
    {:noreply, socket}
  end

  defp save_site(socket, :new, attrs) do
    organization_id = socket.assigns.current_scope.organization_id

    attrs =
      Map.put(
        attrs,
        "contract_manufacturer_id",
        socket.assigns.contract_manufacturer && socket.assigns.contract_manufacturer.id
      )

    case Sites.create_site(organization_id, attrs) do
      {:ok, _site} ->
        socket = socket |> put_flash(:info, "Site created.") |> assign_sites()

        if socket.assigns.back_path == ~p"/onboarding" do
          {:noreply,
           socket
           |> assign(:show_onboarding_site_form?, false)
           |> assign(:gln_check, :idle)
           |> assign(:form, to_form(Site.changeset(%Site{}, %{}), as: :site))}
        else
          {:noreply, return_after_save(socket)}
        end

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, save_error_message(changeset))
         |> assign(:form, to_form(changeset, as: :site))}
    end
  end

  defp save_site(socket, :edit, attrs) do
    case Sites.update_site(socket.assigns.site, attrs) do
      {:ok, _site} ->
        socket = socket |> put_flash(:info, "Site updated.") |> assign_sites()
        {:noreply, return_after_save(socket)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :site))}
    end
  end

  defp save_error_message(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {k, v}, acc -> String.replace(acc, "%{#{k}}", to_string(v)) end)
    end)
    |> Enum.map_join(". ", fn {field, msgs} ->
      Phoenix.Naming.humanize(field) <> " " <> Enum.join(msgs, ", ")
    end)
    |> case do
      "" -> "Could not save this site."
      msg -> "Could not save this site: " <> msg
    end
  end

  defp lookup_site_gln(socket, organization, %Site{gln: gln}) when is_binary(gln) and gln != "" do
    if Organizations.gs1_api_key(organization) do
      socket
      |> assign(:gln_directory, :loading)
      |> start_async(:site_gln_directory, fn ->
        Organizations.fetch_member_gln_location(organization, gln)
      end)
    else
      socket
    end
  end

  defp lookup_site_gln(socket, _organization, _site), do: socket

  defp directory_location(row) do
    location = GlnLocation.from_row(row)

    %{
      name: location.name,
      address: location.address,
      gln: location.gln,
      lat: location.lat,
      long: location.long
    }
  end

  defp location_changeset(site, attrs, location) do
    site
    |> Site.changeset(attrs)
    |> put_location_change(:name, location.name)
    |> put_location_change(:address, location.address)
    |> put_location_change(:lat, location.lat)
    |> put_location_change(:long, location.long)
  end

  defp apply_directory_location(socket, %GlnLocation{} = location) do
    source = socket.assigns.form.source

    display = %{
      name: location.name || Ecto.Changeset.get_field(source, :name),
      address: location.address || Ecto.Changeset.get_field(source, :address),
      gln: location.gln || Ecto.Changeset.get_field(source, :gln),
      lat: location.lat,
      long: location.long
    }

    changeset =
      source
      |> put_location_change(:name, display.name)
      |> put_location_change(:address, display.address)
      |> put_location_change(:gln, display.gln)
      |> put_location_change(:lat, display.lat)
      |> put_location_change(:long, display.long)

    socket
    |> assign(:form, to_form(changeset, as: :site))
    |> assign(:canonical_location, display)
    |> assign(:gln_directory, :ready)
  end

  defp put_location_change(changeset, _field, nil), do: changeset
  defp put_location_change(changeset, _field, ""), do: changeset

  defp put_location_change(changeset, field, value),
    do: Ecto.Changeset.put_change(changeset, field, value)

  defp coord_text(number) when is_float(number),
    do: :erlang.float_to_binary(number, [:compact, decimals: 10])

  defp coord_text(number) when is_integer(number), do: Integer.to_string(number)

  defp assign_member_glns(socket, organization) do
    load_async? = connected?(socket) and is_binary(Organizations.gs1_api_key(organization))
    manufacturer = socket.assigns.contract_manufacturer

    socket =
      assign(socket,
        gs1_glns: [],
        taken_glns: MapSet.new(),
        gln_query: "",
        gs1_glns_loading?: load_async?,
        gs1_glns_error: nil
      )

    cond do
      manufacturer && manufacturer.gln ->
        use_contract_gln(socket, manufacturer)

      load_async? ->
        start_async(socket, :member_glns, fn -> fetch_site_glns(organization, manufacturer) end)

      true ->
        socket
    end
  end

  # A partner registered by GLN makes its sites at that GLN: prefill and verify it.
  defp use_contract_gln(socket, manufacturer) do
    attrs = %{"gln" => manufacturer.gln, "activities" => ["manufacturing"]}

    socket
    |> assign(:gs1_glns_loading?, false)
    |> assign(
      :form,
      to_form(Site.changeset(%Site{contract_manufacturer_id: manufacturer.id}, attrs), as: :site)
    )
    |> check_gln(attrs)
  end

  defp fetch_site_glns(organization, nil), do: Organizations.fetch_member_gln_rows(organization)

  defp fetch_site_glns(organization, manufacturer),
    do: ContractManufacturers.fetch_glns(organization.id, manufacturer.id)

  defp put_member_glns(socket, rows) do
    taken =
      rows
      |> Enum.map(& &1["gln"])
      |> Enum.filter(&site_gln_taken?(socket, &1))
      |> MapSet.new()

    assign(socket,
      gs1_glns: rows,
      taken_glns: taken,
      gln_query: "",
      gs1_glns_loading?: false,
      gs1_glns_error: nil
    )
  end

  defp gln_active?(row), do: row["status"] in [true, "true", "active", "Active", 1, "1", nil]

  defp gln_pickable?(row, taken),
    do: gln_active?(row) and not MapSet.member?(taken, row["gln"])

  defp gln_name(row) do
    Enum.find_value(["description", "location", "address"], row["gln"], fn key ->
      case row[key] do
        value when is_binary(value) and value != "" -> value
        _ -> nil
      end
    end)
  end

  defp gln_place(row) do
    name = gln_name(row)

    case GlnLocation.address(row) do
      address when is_binary(address) and address != "" and address != name -> address
      _ -> ""
    end
  end

  defp filter_glns(rows, query) do
    case query |> to_string() |> String.trim() |> String.downcase() do
      "" ->
        rows

      q ->
        terms = String.split(q)

        Enum.filter(rows, fn row ->
          haystack =
            ~w(gln description address location company company_name building ward region country)
            |> Enum.map_join(" ", &to_string(row[&1] || ""))
            |> String.downcase()

          Enum.all?(terms, &String.contains?(haystack, &1))
        end)
    end
  end

  defp back_path(%{"return_to" => "onboarding"}, _default), do: ~p"/onboarding"
  defp back_path(%{"return_to" => "dashboard"}, _default), do: ~p"/org/dashboard"
  defp back_path(_params, default), do: default

  defp return_after_save(socket) do
    cond do
      socket.assigns.back_path == ~p"/org/dashboard" ->
        push_navigate(socket, to: ~p"/org/dashboard?tour=1")

      socket.assigns.back_path == ~p"/onboarding" ->
        push_navigate(socket, to: ~p"/onboarding?complete=1")

      true ->
        push_patch(socket, to: socket.assigns.back_path)
    end
  end

  defp assign_sites(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    page = socket.assigns.page

    filtered =
      organization_id
      |> Sites.list_sites()
      |> Enum.sort_by(& &1.id)
      |> filter_by_search(socket.assigns.search)
      |> filter_by_activity(socket.assigns.filters.activities)
      |> filter_by_status(socket.assigns.filters.status)

    page_result = DistributorPagination.page(filtered, page, 8)

    socket
    |> assign(:sites, page_result.entries)
    |> assign(:page_info, page_result)
  end

  defp filter_by_search(sites, ""), do: sites

  defp filter_by_search(sites, search) do
    search = String.downcase(String.trim(search))

    Enum.filter(sites, fn site ->
      [site.name, site.address]
      |> Enum.filter(& &1)
      |> Enum.any?(&String.contains?(String.downcase(&1), search))
    end)
  end

  defp filter_by_activity(sites, ""), do: sites

  defp filter_by_activity(sites, activity) do
    activity = String.to_existing_atom(activity)
    Enum.filter(sites, &(activity in &1.activities))
  end

  defp filter_by_status(sites, ""), do: sites
  defp filter_by_status(sites, "active"), do: Enum.filter(sites, & &1.is_active)
  defp filter_by_status(sites, "inactive"), do: Enum.filter(sites, &(!&1.is_active))

  defp active_filter_count(filters) do
    Enum.count([filters.activities != "", filters.status != ""], & &1)
  end

  defp activity_options do
    [
      {"Pharmacy", "Dispensing & stock", :pharmacy},
      {"Laboratory", "Orders & results", :laboratory},
      {"Distribution", "Stock holding & shipping", :distribution}
    ]
  end

  defp activity_labels(site) do
    Enum.map_join(site.activities, ", ", &Phoenix.Naming.humanize/1)
  end

  defp maybe_check_gln(socket, params, attrs) do
    if socket.assigns.live_action == :new and Map.get(params, "_target") == ["site", "gln"] do
      check_gln(socket, attrs)
    else
      socket
    end
  end

  defp check_gln(socket, attrs) do
    gln = attrs |> Map.get("gln", "") |> to_string() |> String.trim()

    cond do
      not Regex.match?(~r/^\d{13}$/, gln) ->
        assign(socket, :gln_check, :idle)

      not gln_check_digit_valid?(gln) ->
        assign(socket, :gln_check, :invalid_check_digit)

      site_gln_taken?(socket, gln) ->
        assign(socket, :gln_check, {:taken, nil, nil})

      not gln_matches_verified_prefix?(gln, socket.assigns[:gs1_company_prefixes] || []) ->
        assign(socket, :gln_check, :prefix_mismatch)

      true ->
        organization_id = socket.assigns.current_scope.organization_id
        manufacturer = socket.assigns[:contract_manufacturer]

        socket
        |> assign(:gln_check, :checking)
        |> start_async(:gln_lookup, fn ->
          fetch_gln_licence(organization_id, manufacturer, gln)
        end)
    end
  end

  defp fetch_gln_licence(_organization_id, nil, gln), do: Grp.verify_gln(gln)

  defp fetch_gln_licence(organization_id, manufacturer, gln),
    do: ContractManufacturers.lookup_site_gln(organization_id, manufacturer.id, gln)

  defp org_prefixes(organization_id) do
    organization_id |> Organizations.list_gs1_prefixes() |> Enum.map(& &1.prefix)
  end

  defp site_gln_taken?(socket, gln) do
    Sites.gln_taken?(
      gln,
      socket.assigns.current_scope.organization_id,
      not is_nil(socket.assigns[:contract_manufacturer])
    )
  end

  defp site_prefixes(organization_id, nil), do: org_prefixes(organization_id)

  defp site_prefixes(_organization_id, manufacturer),
    do: [manufacturer.gln || manufacturer.gcp]

  defp contract_manufacturer_options(organization_id) do
    [
      {"Our own location", ""}
      | Enum.map(
          ContractManufacturers.list(organization_id),
          &{"#{&1.name} — GLN #{&1.gln || &1.gcp}", &1.id}
        )
    ]
  end

  defp contract_site_changeset(nil), do: Site.changeset(%Site{}, %{})

  defp contract_site_changeset(manufacturer) do
    Site.changeset(%Site{contract_manufacturer_id: manufacturer.id}, %{
      activities: [:manufacturing],
      gln: manufacturer.gln
    })
  end

  # An organization with no GS1 company prefix yet (none added, or none
  # verified) has nothing to mismatch a GLN against, so any GLN passes this
  # gate — the registry lookup below is still the real check.
  defp gln_matches_verified_prefix?(_gln, []), do: true

  defp gln_matches_verified_prefix?(gln, prefixes),
    do: Enum.any?(prefixes, &String.starts_with?(gln, &1))

  defp gln_check_digit_valid?(gln) do
    {payload, check} = String.split_at(gln, -1)
    Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(payload)) == check
  end

  # A directory row for this GLN already supplied the location. GRP's licence
  # address is the company's registered office, shared by every GLN under
  # that name, so it must not overwrite Migori with Nextgen (or the reverse).
  defp autofill_site_fields(%{assigns: %{canonical_location: location}} = socket, _name, _address)
       when not is_nil(location) do
    socket
  end

  defp autofill_site_fields(socket, name, address) do
    changeset =
      socket.assigns.form.source
      |> maybe_put_blank(:name, name)
      |> maybe_put_blank(:address, address)

    assign(socket, :form, to_form(changeset, as: :site))
  end

  defp maybe_put_blank(changeset, field, value) when is_binary(value) and value != "" do
    if blank?(Ecto.Changeset.get_field(changeset, field)) do
      Ecto.Changeset.put_change(changeset, field, value)
    else
      changeset
    end
  end

  defp maybe_put_blank(changeset, _field, _value), do: changeset

  defp blank?(nil), do: true
  defp blank?(value), do: value |> to_string() |> String.trim() == ""

  defp apply_activity_choice(%{"activity_choice" => choice} = attrs) do
    Map.put(attrs, "activities", activities_for_choice(choice))
  end

  defp apply_activity_choice(attrs), do: attrs

  defp activities_for_choice("pharmacy"), do: ["pharmacy"]
  defp activities_for_choice("laboratory"), do: ["laboratory"]
  defp activities_for_choice("pharmacy_laboratory"), do: ["pharmacy", "laboratory"]
  defp activities_for_choice("distribution"), do: ["distribution"]
  defp activities_for_choice("manufacturing"), do: ["manufacturing"]

  defp activities_for_choice(_choice), do: []

  # The four real-world premises types a site can actually be licensed as,
  # filtered to whatever the organization's own operating models (chosen at
  # signup) actually support — mirrors `SignupLive`'s `site_activity_choices/1`.
  defp site_activity_choices(operating_models) do
    allowed =
      operating_models
      |> Enum.flat_map(fn
        :pharmacy -> ["pharmacy"]
        :laboratory -> ["laboratory"]
        :distributor -> ["distribution"]
        :manufacturer -> ["manufacturing"]
        _ -> []
      end)
      |> MapSet.new()

    [
      %{
        key: "pharmacy",
        label: "Retail pharmacy",
        description: "Dispense medicines directly to patients",
        icon: "hero-building-storefront",
        activities: ["pharmacy"]
      },
      %{
        key: "laboratory",
        label: "Diagnostic laboratory",
        description: "Collect specimens and perform diagnostic tests",
        icon: "hero-beaker",
        activities: ["laboratory"]
      },
      %{
        key: "pharmacy_laboratory",
        label: "Retail pharmacy + diagnostic lab",
        description: "Dispense medicines and provide diagnostic testing at the same location",
        icon: "hero-building-storefront",
        activities: ["pharmacy", "laboratory"]
      },
      %{
        key: "distribution",
        label: "Pharmaceutical distributor",
        description: "Supply medicines to pharmacies, hospitals, and other authorized buyers",
        icon: "hero-truck",
        activities: ["distribution"]
      },
      %{
        key: "manufacturing",
        label: "Pharmaceutical manufacturer",
        description: "Produce and serialize medicines for distribution",
        icon: "hero-cog-8-tooth",
        activities: ["manufacturing"]
      }
    ]
    |> Enum.filter(fn choice -> Enum.all?(choice.activities, &(&1 in allowed)) end)
  end

  defp activity_choice_selected?(form, choice) do
    current = form[:activities].value |> List.wrap() |> Enum.map(&to_string/1) |> MapSet.new()
    MapSet.new(choice.activities) == current
  end

  attr :form, :map, required: true
  attr :gln_check, :any, default: nil
  attr :rows, :list, required: true
  attr :taken, :any, required: true
  attr :query, :string, default: ""

  defp gln_picker(assigns) do
    selected = assigns.form[:gln].value |> to_string()
    selected_row = Enum.find(assigns.rows, &(&1["gln"] == selected))
    filtered = filter_glns(assigns.rows, assigns.query)
    available = Enum.count(assigns.rows, &gln_pickable?(&1, assigns.taken))

    assigns =
      assign(assigns,
        selected: selected,
        selected_row: selected_row,
        filtered: filtered,
        available: available
      )

    ~H"""
    <div id="gln-picker" class="mb-1">
      <input type="hidden" name="site[gln]" value={@selected} />
      <div class="mb-2 flex items-baseline justify-between gap-3">
        <span class="thamani-label">
          GS1 Global Location Number (GLN)<span class="text-error">&nbsp;*</span>
        </span>
        <span :if={is_nil(@selected_row)} class="text-xs tabular-nums text-td-ink-3">
          {number(@available)} of {number(length(@rows))} available
        </span>
      </div>

      <%= if @selected_row do %>
        <div
          id="gln-picker-selected"
          class="flex items-start gap-3 rounded-td-card border border-td-border bg-td-wash p-3"
        >
          <span class="mt-0.5 flex size-9 shrink-0 items-center justify-center rounded-lg bg-td-control text-td-ink-2">
            <.icon name="hero-map-pin" class="size-4" />
          </span>
          <div class="min-w-0 flex-1">
            <p class="truncate text-sm font-medium text-td-ink">
              {gln_name(@selected_row)}
            </p>
            <p :if={gln_place(@selected_row) != ""} class="truncate text-xs text-td-ink-3">
              {gln_place(@selected_row)}
            </p>
            <p class="mt-1 font-mono text-xs tabular-nums text-td-ink-2">{@selected}</p>
          </div>
          <button
            type="button"
            id="gln-picker-change"
            phx-click="clear_gln"
            class="shrink-0 rounded-lg px-2.5 py-1.5 text-xs font-medium text-td-ink-2 transition hover:bg-td-hover hover:text-td-ink"
          >
            Change
          </button>
        </div>
      <% else %>
        <.td_search
          id="gln-picker-search"
          name="gln_query"
          value={@query}
          placeholder="Search by name, town, address or GLN"
          autocomplete="off"
          phx-debounce="150"
        />

        <ul
          id="gln-picker-list"
          role="listbox"
          class="mt-2 max-h-80 divide-y divide-td-hairline overflow-y-auto rounded-td-card border border-td-border bg-td-surface"
        >
          <li :if={@filtered == []} class="px-4 py-6 text-center text-sm text-td-ink-3">
            No GLNs match “{@query}”.
          </li>
          <li :for={row <- @filtered} id={"gln-option-#{row["gln"]}"}>
            <% pickable = gln_pickable?(row, @taken) %>
            <button
              type="button"
              phx-click="pick_gln"
              phx-value-gln={row["gln"]}
              disabled={!pickable}
              class={[
                "group flex w-full items-center gap-3 px-3 py-2.5 text-left transition",
                if(pickable,
                  do:
                    "hover:bg-[var(--color-td-hover)] focus-visible:bg-[var(--color-td-hover)] focus-visible:outline-none",
                  else: "cursor-not-allowed opacity-55"
                )
              ]}
            >
              <span class="flex size-8 shrink-0 items-center justify-center rounded-lg bg-[var(--color-td-control)] text-[var(--color-td-ink-2)] transition group-hover:bg-[var(--color-td-accent)] group-hover:text-[var(--color-td-on-accent)] group-disabled:group-hover:bg-[var(--color-td-control)] group-disabled:group-hover:text-[var(--color-td-ink-2)]">
                <.icon name="hero-building-office-2" class="size-4" />
              </span>
              <span class="min-w-0 flex-1">
                <span class="block truncate text-sm font-medium text-td-ink">
                  {gln_name(row)}
                </span>
                <span class="block truncate text-xs text-td-ink-3">
                  <span class="font-mono tabular-nums">{row["gln"]}</span>
                  <span :if={gln_place(row) != ""}> · {gln_place(row)}</span>
                </span>
              </span>
              <%= cond do %>
                <% MapSet.member?(@taken, row["gln"]) -> %>
                  <span class="shrink-0 rounded-full bg-[var(--color-td-control)] px-2 py-0.5 text-[11px] font-semibold text-[var(--color-td-ink-2)]">
                    Already added
                  </span>
                <% not gln_active?(row) -> %>
                  <span class="shrink-0 rounded-full bg-td-warning-tint px-2 py-0.5 text-[11px] font-medium text-td-warning">
                    Inactive
                  </span>
                <% true -> %>
                  <.icon
                    name="hero-chevron-right"
                    class="size-4 shrink-0 text-td-ink-3/60 transition group-hover:translate-x-0.5 group-hover:text-td-ink"
                  />
              <% end %>
            </button>
          </li>
        </ul>
      <% end %>
    </div>
    """
  end

  attr :form, :map, required: true
  attr :gln_check, :any, default: nil
  attr :operating_models, :list, default: []
  attr :gs1_glns, :list, default: []
  attr :taken_glns, :any, default: MapSet.new()
  attr :gln_query, :string, default: ""
  attr :canonical_location, :any, default: nil
  attr :gln_directory, :atom, default: :not_found
  attr :site, :any, default: nil
  attr :gs1_glns_loading?, :boolean, default: false
  attr :gs1_glns_error, :string, default: nil
  attr :contract_manufacturer, :any, default: nil
  attr :contract_manufacturer_options, :list, default: []

  defp site_form(assigns) do
    gln_verified =
      case assigns[:site] do
        %{gln_verified_at: verified_at} when not is_nil(verified_at) -> true
        _ -> false
      end

    assigns = assign(assigns, :gln_verified, gln_verified)

    assigns =
      if assigns.contract_manufacturer,
        do: assign(assigns, :operating_models, [:manufacturer]),
        else: assigns

    ~H"""
    <.form for={@form} id="site-form" phx-submit="save" phx-change="validate" class="td-modal-form">
      <.input
        :if={is_nil(@site) and length(@contract_manufacturer_options) > 1}
        id="site-contract-manufacturer"
        field={@form[:contract_manufacturer_id]}
        type="select"
        label="Location belongs to"
        options={@contract_manufacturer_options}
      />
      <p :if={@contract_manufacturer} id="contract-site-note" class="td-note">
        Manufacturing for your account: {@contract_manufacturer.name}. Staff assigned to this site use your account's product catalogue.
        <%= if @contract_manufacturer.gln do %>
          This site uses their verified GLN.
        <% else %>
          A known overseas GLN can also be entered manually and verified with GS1.
        <% end %>
      </p>
      <.td_button
        :if={@contract_manufacturer && @gs1_glns != []}
        id="enter-contract-gln"
        variant="secondary"
        type="button"
        phx-click="enter_contract_gln"
      >
        Enter another GLN
      </.td_button>
      <%= if @gln_check do %>
        <%= cond do %>
          <% @gs1_glns_loading? -> %>
            <div id="member-glns-loading" class="td-notice" role="status">
              <.icon name="hero-arrow-path" class="size-4 animate-spin" />
              <p class="td-note">Loading registered GLNs from GS1…</p>
            </div>
          <% @gs1_glns != [] -> %>
            <.gln_picker
              form={@form}
              gln_check={@gln_check}
              rows={@gs1_glns}
              taken={@taken_glns}
              query={@gln_query}
            />
          <% true -> %>
            <p
              :if={@gs1_glns_error}
              id="member-glns-error"
              class="td-gln-status is-danger"
            >
              {@gs1_glns_error}
            </p>
            <.td_input
              id="site-gln"
              field={@form[:gln]}
              label="GS1 Global Location Number (GLN)"
              placeholder="13-digit GLN issued by GS1"
              inputmode="numeric"
              phx-debounce="500"
              required
            />
        <% end %>

        <%= case @gln_check do %>
          <% :checking -> %>
            <p class="mb-4 mt-2 inline-flex items-center gap-1.5 text-xs font-medium text-td-ink-3">
              <.icon name="hero-arrow-path" class="size-3.5 motion-safe:animate-spin" />
              Checking with the GS1 registry&hellip;
            </p>
          <% {:matched, _name, _address} -> %>
            <div class="td-gln-status is-success">
              <p class="inline-flex items-center gap-1.5">
                <.icon name="hero-check-circle" class="size-4" /> Verified with GS1
              </p>
            </div>
          <% {:inactive, name, address} when is_binary(name) -> %>
            <div class="td-gln-status is-warning">
              <p class="inline-flex items-center gap-1.5">
                <.icon name="hero-exclamation-triangle" class="size-4" />
                Found · {name} · not currently active in the GS1 registry.
              </p>
              <p :if={address} class="td-gln-status-sub">{address}</p>
            </div>
          <% {:inactive, nil, _address} -> %>
            <p class="td-gln-status is-warning">
              <.icon name="hero-exclamation-triangle" class="size-4" />
              Found in the GS1 registry, but not currently active.
            </p>
          <% {:taken, _name, _address} -> %>
            <p class="td-gln-status is-danger">
              <.icon name="hero-exclamation-triangle" class="size-4" />
              This GLN is already registered to another location. Double-check the number, or use a different GLN.
            </p>
          <% :not_found -> %>
            <p class="td-gln-status is-warning">
              <.icon name="hero-exclamation-triangle" class="size-4" />
              We couldn't find this GLN in the GS1 registry. Double-check the number before continuing.
            </p>
          <% :invalid_check_digit -> %>
          <% :prefix_mismatch -> %>
            <p
              id="site-gln-prefix-mismatch"
              class="td-gln-status is-warning"
            >
              <.icon name="hero-exclamation-triangle" class="size-4" />
              This GLN does not belong to your verified GS1 company prefix.
            </p>
          <% :unavailable -> %>
            <p class="mb-4 mt-2 text-xs text-td-ink-3">
              We couldn't reach the GS1 registry to verify this GLN. Try again in a moment.
            </p>
          <% _ -> %>
            <p class="mb-4 mt-2 text-xs text-td-ink-3">
              We verify this with the GS1 registry as soon as you enter it.
            </p>
        <% end %>

        <input
          :if={not match?({:matched, _, _}, @gln_check)}
          type="hidden"
          name="site[address]"
          value={@form[:address].value}
        />

        <%= if match?({:matched, _, _}, @gln_check) do %>
          <%= if @canonical_location do %>
            <p id="site-canonical-location" class="mb-4 text-xs text-td-ink-3">
              Location details come from the GS1 directory for this GLN.
            </p>
            <input type="hidden" name="site[name]" value={@canonical_location.name} />
            <input type="hidden" name="site[address]" value={@canonical_location.address || ""} />
            <input
              :if={is_number(@canonical_location.lat)}
              type="hidden"
              name="site[lat]"
              value={coord_text(@canonical_location.lat)}
            />
            <input
              :if={is_number(@canonical_location.long)}
              type="hidden"
              name="site[long]"
              value={coord_text(@canonical_location.long)}
            />
          <% else %>
            <div class="td-fgrid is-2">
              <.td_input
                id="site-name"
                field={@form[:name]}
                label="Site name"
                placeholder="e.g. Afya CBD"
                phx-debounce="blur"
                required
              />
              <.td_input
                id="site-address"
                field={@form[:address]}
                label="Address"
                required
              />
            </div>
          <% end %>

          <%= case site_activity_choices(@operating_models) do %>
            <% [] -> %>
              <p class="td-gln-status is-danger">
                No site activities are available for this organization's operating models.
              </p>
            <% [only] -> %>
              <div class="mb-4">
                <.activity_card
                  type="radio"
                  name="site[activity_choice]"
                  value={only.key}
                  label={only.label}
                  description={only.description}
                  icon={only.icon}
                  selected
                  compact
                />
              </div>
            <% choices -> %>
              <fieldset class="mb-4">
                <legend class="mb-2 text-sm font-medium text-td-ink">
                  What happens at this location?<span class="text-error">&nbsp;*</span>
                </legend>
                <div class="grid grid-cols-1 gap-2">
                  <.activity_card
                    :for={choice <- choices}
                    type="radio"
                    name="site[activity_choice]"
                    value={choice.key}
                    label={choice.label}
                    description={choice.description}
                    icon={choice.icon}
                    selected={activity_choice_selected?(@form, choice)}
                    compact
                  />
                </div>
                <p :for={error <- @form[:activities].errors} class="mt-2 text-xs text-red-700">
                  {translate_error(error)}
                </p>
              </fieldset>
          <% end %>
        <% end %>
      <% else %>
        <%= cond do %>
          <% @canonical_location -> %>
            <.canonical_location_fields location={@canonical_location} />
          <% @gln_directory == :loading or @gln_verified -> %>
            <.stored_location_fields form={@form} />
          <% true -> %>
            <div class="td-fgrid is-2">
              <.td_input id="site-name" field={@form[:name]} label="Name" required />
              <.td_input
                id="site-gln"
                field={@form[:gln]}
                label="GS1 Global Location Number (GLN)"
                placeholder="13-digit GLN issued by GS1"
                inputmode="numeric"
                required
              />
            </div>
        <% end %>
        <p
          :if={@gln_directory == :loading}
          id="site-gln-directory-loading"
          class="mb-4 text-xs text-td-ink-3"
        >
          Checking this GLN in the GS1 directory…
        </p>
        <p
          :if={@gln_directory == :unavailable}
          id="site-gln-directory-unavailable"
          class="mb-4 text-xs text-td-ink-3"
        >
          The GS1 directory didn't respond. The saved address is unchanged.
        </p>
        <%= case site_activity_choices(@operating_models) do %>
          <% [] -> %>
            <p class="mb-4 text-xs text-red-700">
              No site activities are available for this organization's operating models.
            </p>
          <% [only] -> %>
            <div class="mb-4">
              <.activity_card
                type="radio"
                name="site[activity_choice]"
                value={only.key}
                label={only.label}
                description={only.description}
                icon={only.icon}
                selected
                compact
              />
            </div>
          <% choices -> %>
            <fieldset class="mb-4">
              <legend class="mb-2 text-sm font-medium text-td-ink">
                What happens at this location?<span class="text-error">&nbsp;*</span>
              </legend>
              <div class="grid grid-cols-1 gap-2">
                <.activity_card
                  :for={choice <- choices}
                  type="radio"
                  name="site[activity_choice]"
                  value={choice.key}
                  label={choice.label}
                  description={choice.description}
                  icon={choice.icon}
                  selected={activity_choice_selected?(@form, choice)}
                  compact
                />
              </div>
              <p :for={error <- @form[:activities].errors} class="mt-2 text-xs text-red-700">
                {translate_error(error)}
              </p>
            </fieldset>
        <% end %>
        <.td_textarea
          :if={is_nil(@canonical_location) and @gln_directory != :loading and not @gln_verified}
          id="site-address"
          field={@form[:address]}
          label="Address"
          rows="2"
          required
        />
      <% end %>
    </.form>
    """
  end

  attr :location, :map, required: true

  defp canonical_location_fields(assigns) do
    ~H"""
    <div id="site-canonical-location" class="mb-4 rounded-xl border border-thamani-stone px-4 py-3">
      <p class="text-sm font-medium text-thamani-forest">{@location.name}</p>
      <p
        :if={@location.address not in [nil, ""]}
        class="mt-1 text-sm leading-5 text-td-ink-3"
      >
        {@location.address}
      </p>
      <p class="mt-2 font-mono text-xs tabular-nums text-td-ink-3">{@location.gln}</p>
      <p class="mt-2 text-xs text-td-ink-3">GS1 location directory</p>
    </div>
    <input type="hidden" name="site[name]" value={@location.name} />
    <input type="hidden" name="site[gln]" value={@location.gln} />
    <input type="hidden" name="site[address]" value={@location.address || ""} />
    <input
      :if={is_number(@location.lat)}
      type="hidden"
      name="site[lat]"
      value={coord_text(@location.lat)}
    />
    <input
      :if={is_number(@location.long)}
      type="hidden"
      name="site[long]"
      value={coord_text(@location.long)}
    />
    """
  end

  attr :form, :map, required: true

  defp stored_location_fields(assigns) do
    ~H"""
    <div id="site-stored-location" class="mb-4 rounded-xl border border-thamani-stone px-4 py-3">
      <p class="text-sm font-medium text-thamani-forest">{@form[:name].value}</p>
      <p
        :if={@form[:address].value not in [nil, ""]}
        class="mt-1 text-sm leading-5 text-td-ink-3"
      >
        {@form[:address].value}
      </p>
      <p class="mt-2 font-mono text-xs tabular-nums text-td-ink-3">{@form[:gln].value}</p>
    </div>
    <input type="hidden" name="site[name]" value={@form[:name].value} />
    <input type="hidden" name="site[gln]" value={@form[:gln].value} />
    <input type="hidden" name="site[address]" value={@form[:address].value} />
    """
  end

  defp site_modal_cancel(back_path) do
    if back_path in [~p"/org/dashboard", ~p"/onboarding"] do
      JS.navigate(back_path)
    else
      JS.patch(back_path)
    end
  end

  def render(assigns) do
    if assigns.live_action == :new and assigns.back_path == ~p"/onboarding" do
      render_onboarding(assigns)
    else
      render_index(assigns)
    end
  end

  defp render_onboarding(assigns) do
    ~H"""
    <.onboarding_task_shell
      flash={@flash}
      current_scope={@current_scope}
      icon="hero-building-office-2"
      title="Manage your branches"
      description="Register another location once you're ready to operate from more than one."
      progress_current={elem(@onboarding_progress, 0)}
      progress_total={elem(@onboarding_progress, 1)}
    >
      <:right>
        <div class="flex items-start justify-between gap-5">
          <div>
            <h2 class="text-2xl font-medium tracking-tight text-thamani-forest">Branches</h2>
            <p class="mt-2 text-sm leading-6 text-td-ink-3">
              Locations registered for this organization so far.
            </p>
          </div>
          <button
            id="onboarding-open-site"
            type="button"
            phx-click="open_onboarding_site"
            class="inline-flex min-h-11 shrink-0 items-center justify-center rounded-full bg-thamani-forest px-5 py-2.5 text-sm font-medium text-thamani-on-accent transition-all duration-200 hover:-translate-y-0.5 hover:shadow-md"
          >
            <.icon name="hero-plus" class="mr-2 size-4" /> Add a branch
          </button>
        </div>

        <div
          :if={@sites == []}
          id="onboarding-sites-empty"
          class="mt-8 flex min-h-52 flex-col items-center justify-center rounded-2xl border border-dashed border-[var(--thamani-stone)] bg-transparent px-6 text-center"
        >
          <span class="flex size-12 items-center justify-center rounded-2xl bg-td-surface text-[var(--thamani-forest)] shadow-sm ring-1 ring-black/[0.04]">
            <.icon name="hero-building-office-2" class="size-6" />
          </span>
          <h3 class="mt-4 text-base font-semibold text-thamani-forest">No branches yet</h3>
          <p class="mt-1 max-w-xs text-sm leading-6 text-td-ink-3">
            Your primary location is already set up — add another when you're ready.
          </p>
        </div>

        <div :if={@sites != []} id="onboarding-sites-list" class="mt-8">
          <h3 class="mb-3 text-sm font-semibold text-thamani-forest">
            Branches ({number(length(@sites))})
          </h3>

          <div class="overflow-hidden rounded-2xl border border-[var(--thamani-stone)]">
            <div class="grid grid-cols-[1fr_auto_auto] gap-4 bg-[color-mix(in_srgb,var(--thamani-stone)_35%,white)] px-4 py-2.5 text-xs font-medium text-td-ink-3">
              <span>Name</span>
              <span class="w-40">Activities</span>
              <span class="w-20 text-right">Status</span>
            </div>

            <div class="divide-y divide-[var(--thamani-stone)]">
              <div
                :for={site <- @sites}
                id={"onboarding-site-#{site.id}"}
                class="grid grid-cols-[1fr_auto_auto] items-center gap-4 px-4 py-3"
              >
                <span class="min-w-0 truncate text-sm text-thamani-forest">{site.name}</span>
                <span class="w-40 truncate text-sm text-td-ink-3">
                  {activity_labels(site)}
                </span>
                <span class="flex w-20 justify-end">
                  <.status_badge status={if site.is_active, do: :active, else: :inactive} />
                </span>
              </div>
            </div>
          </div>
        </div>
      </:right>

      <:footer>
        <div class="flex items-center gap-4">
          <.link
            id="onboarding-site-back"
            navigate={~p"/onboarding"}
            class="inline-flex min-h-11 items-center rounded-full px-2 text-sm font-medium text-[var(--thamani-pewter)] transition-colors hover:text-[var(--thamani-forest)]"
          >
            <.icon name="hero-arrow-left" class="mr-2 size-4" /> Back
          </.link>
          <.link
            id="onboarding-site-skip"
            navigate={~p"/onboarding?skip=add_branch"}
            class="inline-flex min-h-11 items-center rounded-full px-2 text-sm font-medium text-[var(--thamani-pewter)] underline decoration-[color-mix(in_srgb,var(--thamani-pewter)_45%,transparent)] underline-offset-4 transition-colors hover:text-[var(--thamani-forest)]"
          >
            Skip this step
          </.link>
        </div>
        <button
          id="onboarding-site-continue"
          type="button"
          phx-click="continue_onboarding"
          class="inline-flex min-h-12 items-center justify-center rounded-full bg-thamani-forest px-7 py-3 text-[15px] font-medium text-thamani-on-accent transition-all duration-200 hover:-translate-y-0.5 hover:shadow-lg"
        >
          Continue <.icon name="hero-arrow-right" class="ml-3 size-4" />
        </button>
      </:footer>
    </.onboarding_task_shell>

    <.td_modal
      :if={@show_onboarding_site_form?}
      id="onboarding-site-modal"
      show
      width={600}
      title="Add a branch"
      subtitle="Register another location once you're ready to operate from more than one."
      on_cancel={JS.push("close_onboarding_site")}
    >
      <:body>
        <.site_form
          form={@form}
          gln_check={@gln_check}
          operating_models={@operating_models}
          gs1_glns={@gs1_glns}
          taken_glns={@taken_glns}
          gln_query={@gln_query}
          canonical_location={@canonical_location}
          gln_directory={@gln_directory}
          site={@site}
          gs1_glns_loading?={@gs1_glns_loading?}
          gs1_glns_error={@gs1_glns_error}
          contract_manufacturer={@contract_manufacturer}
          contract_manufacturer_options={@contract_manufacturer_options}
        />
      </:body>
      <:footer>
        <.td_button
          type="button"
          variant="secondary"
          label="Cancel"
          phx-click={JS.push("close_onboarding_site")}
        />
        <.td_button
          type="submit"
          variant="primary"
          label="Save site"
          glyph="check"
          form="site-form"
        />
      </:footer>
    </.td_modal>
    """
  end

  defp render_index(assigns) do
    ~H"""
    <Layouts.org_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/org/sites"}
    >
      <.td_list_page title="Sites" subtitle="Search, filter, and manage your sites.">
        <:actions>
          <.td_button variant="primary" label="Add site" glyph="plus" patch={~p"/org/sites/new"} />
        </:actions>
        <:filters>
          <.td_table_search
            id="site-table-search"
            value={@search}
            placeholder="Search name or address"
          />
          <.td_filter_menu
            id="sites"
            field="activities"
            label="Activity"
            value={@filters.activities}
            options={[
              {"", "Any"}
              | Enum.map(activity_options(), fn {label, _desc, value} -> {to_string(value), label} end)
            ]}
          />
          <.td_filter_menu
            id="sites"
            field="status"
            label="Status"
            value={@filters.status}
            options={[{"", "Any"}, {"active", "Active"}, {"inactive", "Inactive"}]}
          />
        </:filters>

        <.td_modal
          :if={@live_action in [:new, :edit]}
          id="site-modal"
          show
          width={600}
          title={if @live_action == :new, do: "Add a site", else: "Edit site"}
          subtitle="Configure the location identity and activities."
          on_cancel={site_modal_cancel(@back_path)}
        >
          <:body>
            <.site_form
              form={@form}
              gln_check={@gln_check}
              operating_models={@operating_models}
              gs1_glns={@gs1_glns}
              taken_glns={@taken_glns}
              gln_query={@gln_query}
              canonical_location={@canonical_location}
              gln_directory={@gln_directory}
              site={@site}
              gs1_glns_loading?={@gs1_glns_loading?}
              gs1_glns_error={@gs1_glns_error}
              contract_manufacturer={@contract_manufacturer}
              contract_manufacturer_options={@contract_manufacturer_options}
            />
          </:body>
          <:footer>
            <.td_button
              type="button"
              variant="secondary"
              label="Cancel"
              phx-click={site_modal_cancel(@back_path)}
            />
            <.td_button
              type="submit"
              variant="primary"
              label="Save site"
              glyph="check"
              form="site-form"
            />
          </:footer>
        </.td_modal>

        <section id="sites" aria-label="Sites" class="space-y-3 sm:hidden">
          <article
            :for={site <- @sites}
            id={"site-card-#{site.id}"}
            class="group overflow-hidden rounded-2xl border border-thamani-stone bg-thamani-surface shadow-[0_1px_3px_rgba(28,58,19,0.08)] transition-all duration-200"
          >
            <div class="p-4">
              <div class="flex items-start gap-3.5">
                <div class="flex size-12 shrink-0 items-center justify-center rounded-xl bg-thamani-canvas text-thamani-forest ring-1 ring-thamani-stone transition-colors duration-200 group-hover:bg-td-accent-tint">
                  <.icon name="hero-building-office-2" class="size-6" />
                </div>
                <div class="min-w-0 flex-1 pt-0.5">
                  <h2 class="truncate text-base font-semibold leading-6 text-thamani-forest">
                    {site.name}
                  </h2>
                  <p class="mt-0.5 text-sm text-td-ink-3">
                    {activity_labels(site)}
                  </p>
                  <.td_badge
                    :if={site.contract_manufacturer}
                    tone="info"
                    label={"Contract: #{site.contract_manufacturer.name}"}
                  />
                  <.td_badge
                    :if={site.contract_manufacturer && is_nil(site.gs1_registered_at)}
                    tone="warning"
                    label="Not registered with GS1"
                  />
                </div>
                <.status_badge
                  status={if site.is_active, do: :active, else: :inactive}
                  class="shrink-0"
                />
              </div>

              <dl class="mt-4 grid grid-cols-2 border-t border-thamani-stone/80 pt-4">
                <div class="min-w-0 pr-4">
                  <dt class="text-sm text-td-ink-3">GLN</dt>
                  <dd class="mt-1 truncate text-sm font-medium tabular-nums text-td-ink">
                    {site.gln}
                  </dd>
                </div>
                <div class="min-w-0 border-l border-thamani-stone/80 pl-4">
                  <dt class="text-sm text-td-ink-3">Address</dt>
                  <dd class="mt-1 line-clamp-2 text-sm font-medium leading-5 text-td-ink">
                    {site.address}
                  </dd>
                </div>
              </dl>
            </div>

            <div class="flex gap-2 border-t border-thamani-stone bg-thamani-canvas/60 p-3">
              <.button
                variant="ghost-edit"
                patch={~p"/org/sites/#{site.id}/edit"}
                class="min-h-10 flex-1 gap-2 px-4 py-2 text-sm"
                id={"btn-edit-site-#{site.id}"}
              >
                <.icon name="hero-pencil-square" class="size-4" /> Edit
              </.button>
              <.button
                type="button"
                phx-click="toggle_active"
                phx-value-id={site.id}
                class="min-h-10 flex-1 px-4 py-2 text-sm"
                variant={if site.is_active, do: "destructive", else: "ghost"}
                id={"btn-toggle-site-#{site.id}"}
              >
                {if site.is_active, do: "Deactivate", else: "Reactivate"}
              </.button>
            </div>
          </article>

          <div :if={@sites == []} id="sites-empty">
            <.blank_state
              icon="hero-building-office-2"
              title={
                if @search != "" or active_filter_count(@filters) > 0,
                  do: "No sites match your search or filters",
                  else: "No sites yet"
              }
            >
              {if @search != "" or active_filter_count(@filters) > 0,
                do: "Try a different search term, or clear the applied filters.",
                else: "Sites you add to your organization will appear here."}
            </.blank_state>
          </div>
        </section>

        <div class="hidden sm:block">
          <.table
            id="sites-table"
            rows={@sites}
            row_id={fn site -> "site-row-#{site.id}" end}
            row_click={fn site -> JS.navigate(~p"/org/sites/#{site.id}") end}
          >
            <:col :let={site} label="Name">{site.name}</:col>
            <:col :let={site} label="Activities">{activity_labels(site)}</:col>
            <:col :let={site} label="GLN"><span class="tabular-nums">{site.gln}</span></:col>
            <:col :let={site} label="Address">{site.address}</:col>
            <:col :let={site} label="Status" mobile="aside">
              <.status_badge status={if site.is_active, do: :active, else: :inactive} />
              <.td_badge
                :if={site.contract_manufacturer_id && is_nil(site.gs1_registered_at)}
                tone="warning"
                label="Not registered with GS1"
              />
            </:col>
            <:action :let={site}>
              <.button
                variant="ghost-edit"
                patch={~p"/org/sites/#{site.id}/edit"}
                class="min-h-10 gap-2 px-4 py-2 text-sm"
                id={"btn-edit-site-desktop-#{site.id}"}
              >
                <.icon name="hero-pencil-square" class="size-4" /> Edit
              </.button>
            </:action>
            <:action :let={site}>
              <.button
                type="button"
                phx-click="toggle_active"
                phx-value-id={site.id}
                class="px-3 py-1.5 text-xs"
                variant={if site.is_active, do: "destructive", else: "ghost"}
                id={"btn-toggle-site-desktop-#{site.id}"}
              >
                {if site.is_active, do: "Deactivate", else: "Reactivate"}
              </.button>
            </:action>
            <:empty_state>
              <.blank_state
                icon="hero-building-office-2"
                title={
                  if @search != "" or active_filter_count(@filters) > 0,
                    do: "No sites match your search or filters",
                    else: "No sites yet"
                }
              >
                {if @search != "" or active_filter_count(@filters) > 0,
                  do: "Try a different search term, or clear the applied filters.",
                  else: "Sites you add to your organization will appear here."}
              </.blank_state>
            </:empty_state>
          </.table>
        </div>

        <.td_pagination page={@page_info} path={~p"/org/sites?#{%{search: @search}}"} patch />
      </.td_list_page>
    </Layouts.org_shell>
    """
  end
end
