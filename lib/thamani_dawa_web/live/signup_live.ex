defmodule ThamaniDawaWeb.SignupLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Grp
  alias ThamaniDawa.Grp.Licence
  alias ThamaniDawa.GS1.GlnLocation
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Gs1Sso
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Organizations.OrganizationGs1Prefix
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site

  @steps [:operating_model, :gs1_key, :main_location, :administrator]
  @operating_models ~w(pharmacy laboratory distributor manufacturer)
  @step_labels %{
    operating_model: "Organization",
    gs1_key: "GS1 account",
    main_location: "Main site",
    administrator: "Administrator"
  }

  def mount(_params, session, socket) do
    identity = Gs1Sso.open(session["gs1_sso_pending"])

    socket =
      socket
      |> assign(:gs1_identity, identity)
      |> assign(:gs1_sso?, Gs1Sso.enabled?())
      |> assign(
        :org_form,
        to_form(
          Organization.changeset(%Organization{operating_models: []}, %{}),
          as: :organization
        )
      )
      |> assign(:site_form, to_form(Site.signup_changeset(%Site{}, %{}), as: :site))
      |> assign(:gs1_form, to_form(%{"api_key" => ""}, as: :gs1))
      |> assign(
        :admin_form,
        to_form(
          admin_changeset(identity, %{}),
          as: :user
        )
      )
      |> assign(:step, :operating_model)
      |> assign(:organization_params, nil)
      |> assign(:site_params, nil)
      |> assign(:gs1_key, nil)
      |> assign(:gs1_sector, nil)
      |> assign(:gs1_prefixes, [])
      |> assign(:gs1_glns, [])
      |> assign(:gs1_company_name, "")
      |> assign(:primary_prefix, nil)
      |> assign(:gs1_key_check, :idle)
      |> assign(:gln_verification_source, nil)
      |> assign(:gln_check, :idle)
      |> assign(:admin_first_name, if(identity, do: identity.given_name, else: ""))
      |> assign(:admin_last_name, if(identity, do: identity.family_name, else: ""))
      |> assign(:trigger_login, false)

    socket =
      if identity && Organizations.gs1_operating_model(Map.get(identity, :sector)),
        do: assign(socket, :step, :gs1_key),
        else: socket

    {:ok, if(identity && connected?(socket), do: check_gs1_key(socket), else: socket)}
  end

  # With GS1 sign-in on, organizations register only through GS1 Kenya: the
  # wizard starts once GS1 has handed back the member's identity and API key.
  def handle_event(_event, _params, %{assigns: %{gs1_sso?: true, gs1_identity: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("validate_operating_model", params, socket) do
    org_params = params |> Map.get("organization", %{}) |> normalize_operating_models()

    org_changeset =
      socket
      |> organization_base()
      |> Organization.changeset(org_params)
      |> Map.put(:action, :validate)

    site_form =
      if Map.get(params, "_target") == ["organization", "operating_models"] do
        site_changeset =
          socket
          |> site_base()
          |> Site.signup_changeset(%{"activities" => suggested_site_activities(org_params)})
          |> Map.put(:action, :validate)

        to_form(site_changeset, as: :site)
      else
        socket.assigns.site_form
      end

    {:noreply,
     socket
     |> assign(:org_form, to_form(org_changeset, as: :organization))
     |> assign(:site_form, site_form)}
  end

  def handle_event("restore_signup_draft", _draft, %{assigns: %{gs1_sector: sector}} = socket)
      when sector in ["Healthcare Manufacturer", "Healthcare Distributor"] do
    {:reply, %{restored: false}, socket}
  end

  def handle_event("restore_signup_draft", draft, socket) do
    organization_params = restore_organization_params(Map.get(draft, "organization", %{}))

    site_params =
      draft
      |> Map.get("site", %{})
      |> restore_site_params()
      |> apply_activity_choice(organization_params)

    # Credentials and verification state are never persisted in the browser draft,
    # so restoring always starts at the first safe step.
    step = :operating_model

    org_changeset = Organization.signup_changeset(%Organization{}, organization_params)
    site_changeset = Site.signup_changeset(%Site{}, site_params)

    socket =
      socket
      |> assign(:step, step)
      |> assign(:organization_params, organization_params)
      |> assign(:site_params, nil)
      |> assign(:org_form, to_form(org_changeset, as: :organization))
      |> assign(:site_form, to_form(site_changeset, as: :site))

    {:reply, %{restored: true}, socket}
  end

  def handle_event("continue_operating_model", %{"organization" => org_params}, socket) do
    org_params = normalize_operating_models(org_params)

    org_params =
      case Organizations.gs1_operating_model(socket.assigns.gs1_sector) do
        nil -> org_params
        model -> Map.put(org_params, "operating_models", [to_string(model)])
      end

    org_changeset =
      socket
      |> organization_base()
      |> Organization.changeset(org_params)
      |> Map.put(:action, :validate)

    if Enum.empty?(Map.get(org_params, "operating_models", [])) do
      {:noreply, assign(socket, :org_form, to_form(org_changeset, as: :organization))}
    else
      site_changeset =
        socket
        |> site_base()
        |> Site.signup_changeset(%{
          "activities" => preserved_or_suggested_site_activities(socket, org_params)
        })
        |> Map.put(:action, :validate)

      {:noreply,
       socket
       |> assign(:step, :gs1_key)
       |> assign(:organization_params, org_params)
       |> assign(:org_form, to_form(org_changeset, as: :organization))
       |> assign(:site_form, to_form(site_changeset, as: :site))
       |> skip_gs1_key_step()}
    end
  end

  def handle_event("retry_gs1_connection", _params, %{assigns: %{gs1_identity: %{}}} = socket),
    do: {:noreply, check_gs1_key(socket)}

  def handle_event("verify_gs1_key", _params, %{assigns: %{gs1_identity: %{}}} = socket),
    do: {:noreply, socket}

  def handle_event("verify_gs1_key", %{"gs1" => %{"api_key" => key}}, socket) do
    key = key |> to_string() |> String.trim()

    if blank?(key) do
      {:noreply,
       socket
       |> assign(:gs1_key_check, :idle)
       |> assign(:gs1_form, to_form(%{"api_key" => key}, as: :gs1))}
    else
      {:noreply,
       socket
       |> assign(:gs1_key_check, :checking)
       |> assign(:gs1_form, to_form(%{"api_key" => key}, as: :gs1))
       |> start_gs1_key_check(key)}
    end
  end

  def handle_event("continue_gs1_key", _params, socket) do
    case socket.assigns.gs1_key_check do
      {:verified, company_name, prefixes, _glns}
      when is_binary(company_name) and company_name != "" ->
        organization_params = Map.put(socket.assigns.organization_params, "name", company_name)

        if prefixes != [] and blank?(socket.assigns.primary_prefix) do
          {:noreply, assign(socket, :gs1_key_check, {:missing_primary, company_name, prefixes})}
        else
          {:noreply,
           socket
           |> assign(:organization_params, organization_params)
           |> assign(
             :org_form,
             to_form(Organization.signup_changeset(%Organization{}, organization_params),
               as: :organization
             )
           )
           |> assign(:step, :main_location)}
        end

      {:verified, _company_name, _prefixes, _glns} ->
        {:noreply, assign(socket, :gs1_key_check, :name_not_found)}

      _ ->
        {:noreply, assign(socket, :gs1_key_check, :required)}
    end
  end

  def handle_event("validate_site", params, socket) do
    site_params =
      params
      |> Map.get("site", %{})
      |> apply_activity_choice(socket.assigns.organization_params)

    site_params = member_gln_site_params(socket, site_params)

    site_changeset =
      %Site{}
      |> Site.signup_changeset(site_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:site_form, to_form(site_changeset, as: :site))
     |> assign(:site_params, site_params)
     |> select_member_gln(params, site_params)}
  end

  def handle_event("continue_site", %{"site" => site_params} = params, socket) do
    site_params =
      socket
      |> member_gln_site_params(
        apply_activity_choice(site_params, socket.assigns.organization_params)
      )

    socket = verify_member_gln(socket, site_params)

    site_changeset = Site.signup_changeset(%Site{}, site_params)
    socket = assign(socket, :site_form, to_form(site_changeset, as: :site))

    cond do
      not gln_present?(site_params) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "A GLN is required for your main site. Enter one above, or get one from GS1 Kenya first."
         )}

      socket.assigns.gln_check == :checking ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Still checking the site GLN with the GS1 registry. Press Continue again in a moment."
         )}

      socket.assigns.gln_check == :idle ->
        {:noreply,
         socket
         |> maybe_check_gln(Map.put(params, "_target", ["site", "gln"]), site_params)
         |> put_flash(
           :error,
           "Checking the site GLN with the GS1 registry. Press Continue again in a moment."
         )}

      match?({:inactive, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This GLN was found in the registry but isn't currently active. Please check its status with GS1 Kenya before continuing."
         )}

      match?({:taken, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This GLN is already registered to another location on Thamani Dawa. Double-check the number, or use a different GLN for this location."
         )}

      not match?({:matched, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "We couldn't find this GLN in the GS1 registry. Get one from GS1 Kenya, then try again."
         )}

      not site_changeset.valid? ->
        {:noreply,
         assign(socket, :site_form, to_form(%{site_changeset | action: :validate}, as: :site))}

      true ->
        {:noreply,
         socket
         |> assign(:step, :administrator)
         |> assign(:site_params, site_params)
         |> assign(:site_form, to_form(site_changeset, as: :site))}
    end
  end

  def handle_event("validate_administrator", %{"user" => admin_params}, socket) do
    admin_params = compose_admin_name(admin_params)

    changeset =
      socket.assigns.gs1_identity
      |> admin_changeset(admin_params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:admin_form, to_form(changeset, as: :user))
     |> assign(:admin_first_name, Map.get(admin_params, "first_name", ""))
     |> assign(:admin_last_name, Map.get(admin_params, "last_name", ""))}
  end

  def handle_event("back", %{"from" => from}, socket) do
    steps = steps(socket.assigns.gs1_identity)
    index = Enum.find_index(steps, &(Atom.to_string(&1) == from))
    previous = if index && index > 0, do: Enum.at(steps, index - 1), else: hd(steps)
    {:noreply, assign(socket, :step, previous)}
  end

  def handle_event("save", %{"user" => admin_params}, socket) do
    admin_params = compose_admin_name(admin_params)

    cond do
      not match?({:verified, _, _, _}, socket.assigns.gs1_key_check) ->
        {:noreply,
         socket
         |> assign(:step, :gs1_key)
         |> put_flash(:error, "We need to check your GS1 account again before continuing.")}

      socket.assigns.gln_check == :checking ->
        {:noreply,
         put_flash(socket, :error, "We’re rechecking your GS1 details. Try again in a moment.")}

      not match?({:matched, _, _}, socket.assigns.gln_check) ->
        {:noreply,
         socket
         |> assign(:step, :main_location)
         |> put_flash(:error, "Please verify your location GLN again before continuing.")}

      true ->
        complete_signup(socket, admin_params)
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp admin_changeset(nil, params),
    do:
      User.registration_changeset(%User{}, params,
        hash_password: false,
        require_legal_consent: true
      )

  defp admin_changeset(identity, params),
    do: User.gs1_registration_changeset(%User{}, params, identity)

  # Registering with GS1 Kenya brings the key along; nobody types one.
  defp check_gs1_key(socket) do
    key = socket.assigns.gs1_identity.api_key
    socket |> assign(:gs1_key_check, :checking) |> start_gs1_key_check(key)
  end

  defp start_gs1_key_check(socket, key) do
    start_async(socket, :gs1_key_check, fn ->
      with {:ok, profile} <- MemberApi.get_company_profile(api_token: key),
           {:ok, glns} <- MemberApi.list_glns(api_token: key) do
        {:ok, key, profile, glns}
      end
    end)
  end

  # With GS1 Kenya the key step only shows while we wait, or if it failed.
  defp apply_gs1_model(socket, nil), do: socket

  defp apply_gs1_model(socket, model) do
    params = %{"operating_models" => [to_string(model)]}

    socket
    |> assign(:organization_params, params)
    |> assign(
      :org_form,
      to_form(Organization.signup_changeset(%Organization{}, params), as: :organization)
    )
    |> assign(
      :site_form,
      to_form(
        Site.signup_changeset(%Site{}, %{"activities" => suggested_site_activities(params)}),
        as: :site
      )
    )
  end

  defp advance_gs1_model(socket, nil), do: socket

  defp advance_gs1_model(socket, _model) do
    params = Map.put(socket.assigns.organization_params, "name", socket.assigns.gs1_company_name)

    socket
    |> assign(:organization_params, params)
    |> assign(
      :org_form,
      to_form(Organization.signup_changeset(%Organization{}, params), as: :organization)
    )
    |> assign(:step, :main_location)
    |> maybe_select_only_gs1_site()
  end

  defp maybe_select_only_gs1_site(socket) do
    case socket.assigns.gs1_glns do
      [row] ->
        params = %{
          "gln" => row["gln"],
          "activities" => suggested_site_activities(socket.assigns.organization_params)
        }

        params = member_gln_site_params(socket, params)
        changeset = Site.signup_changeset(%Site{}, params)
        socket = verify_member_gln(socket, params)

        if changeset.valid? and match?({:matched, _, _}, socket.assigns.gln_check) do
          socket
          |> assign(:site_params, params)
          |> assign(:site_form, to_form(changeset, as: :site))
          |> assign(:step, :administrator)
        else
          assign(socket, :site_form, to_form(changeset, as: :site))
        end

      _ ->
        socket
    end
  end

  defp skip_gs1_key_step(%{assigns: %{gs1_identity: %{}, step: :gs1_key}} = socket) do
    case socket.assigns.gs1_key_check do
      {:verified, company, _prefixes, _glns} ->
        params = Map.put(socket.assigns.organization_params, "name", company)

        socket
        |> assign(:organization_params, params)
        |> assign(
          :org_form,
          to_form(Organization.signup_changeset(%Organization{}, params), as: :organization)
        )
        |> assign(:step, :main_location)

      _ ->
        socket
    end
  end

  defp skip_gs1_key_step(socket), do: socket

  defp complete_signup(socket, admin_params) do
    case Organizations.signup(
           socket.assigns.organization_params,
           socket.assigns.site_params,
           admin_params,
           gs1: %{
             sector: socket.assigns.gs1_sector,
             api_key: socket.assigns.gs1_key,
             prefixes: socket.assigns.gs1_prefixes,
             primary_prefix: socket.assigns.primary_prefix
           },
           gs1_identity: socket.assigns.gs1_identity
         ) do
      {:ok, result} ->
        unless result.user.confirmed_at do
          Accounts.deliver_user_confirmation_instructions(result.user, fn token ->
            url(~p"/confirm/#{token}")
          end)
        end

        {:noreply,
         socket
         |> push_event("clear_signup_draft", %{})
         |> assign(:trigger_login, true)}

      {:error, :member_taken} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Your company is already on Thamani Dawa. Ask your administrator to invite you."
         )}

      {:error, %Ecto.Changeset{data: %Organization{}} = changeset} ->
        {:noreply,
         socket
         |> assign(:step, :gs1_key)
         |> assign(:org_form, to_form(changeset, as: :organization))
         |> put_flash(:error, changeset_error_flash(changeset, "organization"))}

      {:error, %Ecto.Changeset{data: %Site{}} = changeset} ->
        {:noreply,
         socket
         |> assign(:step, :main_location)
         |> assign(:site_form, to_form(changeset, as: :site))
         |> put_flash(:error, changeset_error_flash(changeset, "location"))}

      {:error, %Ecto.Changeset{data: %User{}} = changeset} ->
        {:noreply, assign(socket, :admin_form, to_form(changeset, as: :user))}

      {:error, %Ecto.Changeset{data: %OrganizationGs1Prefix{}} = changeset} ->
        {:noreply,
         put_flash(socket, :error, changeset_error_flash(changeset, "GS1 company prefix"))}

      {:error, _changeset} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Something went wrong setting up your organization. Please try again."
         )}
    end
  end

  # Surfaces *why* the final submit bounced the user back a step — without
  # this, a DB-level failure caught only at insert time (e.g. the
  # organization name/slug or site GLN already being taken by an earlier
  # attempt) silently sent them back with no explanation and no way to
  # tell what to fix, since some of the offending fields (e.g. the
  # organization name) aren't even visible as inputs on the step they land
  # back on.
  defp changeset_error_flash(changeset, subject) do
    errors =
      changeset
      |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
        Enum.reduce(opts, msg, fn {key, value}, acc ->
          String.replace(acc, "%{#{key}}", to_string(value))
        end)
      end)
      |> Enum.flat_map(fn {field, messages} ->
        Enum.map(messages, &format_field_error(field, &1))
      end)

    case errors do
      [] ->
        "We couldn't save your #{subject} details. Please review and try again."

      messages ->
        "We couldn't save your #{subject} details: #{Enum.join(messages, "; ")}."
    end
  end

  # Ecto's own generated messages ("can't be blank", "has already been
  # taken") are short lowercase fragments that need the field name for
  # context; this app's custom messages ("An organization with this name
  # already exists") are already full sentences and read oddly with a
  # field name glued on front.
  defp format_field_error(field, message) do
    if message =~ ~r/^[A-Z]/ do
      message
    else
      "#{humanize_field(field)} #{message}"
    end
  end

  defp humanize_field(field),
    do: field |> to_string() |> String.replace("_", " ")

  def handle_async(:gln_lookup, {:ok, {:ok, :verified, licence}}, socket) do
    name = licensee_name(licence)
    address = licensee_address(licence)
    gln = Map.get(licence, "gln")

    if is_binary(gln) and gln != "" and Sites.gln_taken?(gln) do
      {:noreply, socket |> clear_flash(:error) |> assign(:gln_check, {:taken, name, address})}
    else
      {:noreply,
       socket
       |> clear_flash(:error)
       |> assign(:gln_check, {:matched, name, address})
       |> maybe_autofill_site_fields(licence)}
    end
  end

  def handle_async(:gs1_key_check, {:ok, {:ok, key, profile, glns}}, socket) do
    sector =
      (socket.assigns.gs1_identity && Map.get(socket.assigns.gs1_identity, :sector)) ||
        profile["sector"]

    model = Organizations.gs1_operating_model(sector)
    socket = socket |> assign(:gs1_sector, sector) |> apply_gs1_model(model)
    company_name = profile["company"] || company_name(socket.assigns.gs1_identity, glns)
    prefixes = profile["company_prefixes"]
    prefixes = prefixes |> Enum.map(&to_string/1) |> Enum.reject(&blank?/1) |> Enum.uniq()

    {:noreply,
     socket
     |> assign(:gs1_key, key)
     |> assign(:gs1_prefixes, prefixes)
     |> assign(:gs1_glns, glns)
     |> assign(:gs1_company_name, company_name)
     |> assign(:primary_prefix, List.first(prefixes))
     |> assign(:gs1_key_check, {:verified, company_name, prefixes, glns})
     |> skip_gs1_key_step()
     |> advance_gs1_model(model)}
  end

  def handle_async(:gs1_key_check, {:ok, {:error, reason}}, socket)
      when reason in [:unauthorized, :forbidden] do
    {:noreply, assign(socket, :gs1_key_check, :invalid)}
  end

  def handle_async(:gs1_key_check, _result, socket) do
    {:noreply, assign(socket, :gs1_key_check, :unavailable)}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :inactive, licence}}, socket) do
    {:noreply,
     socket
     |> clear_flash(:error)
     |> assign(:gln_check, {:inactive, licensee_name(licence), licensee_address(licence)})}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :not_verified}}, socket) do
    {:noreply, socket |> clear_flash(:error) |> assign(:gln_check, :not_found)}
  end

  def handle_async(:gln_lookup, {:ok, {:error, _reason}}, socket) do
    {:noreply, socket |> clear_flash(:error) |> assign(:gln_check, :unavailable)}
  end

  def handle_async(:gln_lookup, {:exit, _reason}, socket) do
    {:noreply, socket |> clear_flash(:error) |> assign(:gln_check, :unavailable)}
  end

  # Step 1's form only submits operating_models and name, so rebasing on a
  # bare %Organization{} here would silently drop whichever of those two
  # fields isn't present in the params currently being validated.
  defp organization_base(socket) do
    Ecto.Changeset.apply_changes(socket.assigns.org_form.source)
  end

  # Steps 1 and 2's "continue" handlers rebuild the suggested site
  # activities from the org's operating models each time they're submitted
  # — including a second time, if the user goes back and continues again
  # without changing anything. Rebasing on a bare %Site{} would silently
  # wipe out the GLN, licence fields, or any manually-adjusted activities
  # already entered on step 3.
  defp site_base(socket) do
    Ecto.Changeset.apply_changes(socket.assigns.site_form.source)
  end

  defp normalize_operating_models(params) do
    Map.update(params, "operating_models", [], fn models ->
      Enum.reject(models, &(&1 in [nil, ""]))
    end)
  end

  defp restore_organization_params(params) when is_map(params) do
    %{
      "operating_models" =>
        params
        |> Map.get("operating_models", [])
        |> List.wrap()
        |> Enum.filter(&(&1 in @operating_models)),
      "name" => restored_string(params, "name", 200)
    }
  end

  defp restore_organization_params(_params), do: restore_organization_params(%{})

  @site_activity_choices ~w(pharmacy laboratory pharmacy_laboratory distribution manufacturing)

  defp restore_site_params(params) when is_map(params) do
    %{
      "activity_choice" => restored_activity_choice(params),
      "gln" => restored_string(params, "gln", 13),
      # Registry-owned location details are deliberately re-derived too.
      "name" => "",
      "address" => ""
    }
  end

  defp restore_site_params(_params), do: restore_site_params(%{})

  defp restored_activity_choice(params) do
    case Map.get(params, "activity_choice") do
      choice when choice in @site_activity_choices -> choice
      _choice -> nil
    end
  end

  defp restored_string(params, key, max_length) do
    params
    |> Map.get(key, "")
    |> to_string()
    |> String.trim()
    |> String.slice(0, max_length)
  end

  defp compose_admin_name(admin_params) do
    first = admin_params |> Map.get("first_name", "") |> to_string() |> String.trim()
    last = admin_params |> Map.get("last_name", "") |> to_string() |> String.trim()
    name = [first, last] |> Enum.reject(&(&1 == "")) |> Enum.join(" ")

    Map.put(admin_params, "name", name)
  end

  # The site-activity picker offers the supported premises types
  # (see `site_activity_choices/1`) instead of free-form checkboxes, so a
  # single radio value unambiguously determines the underlying `:activities`
  # list — no client-side conflict resolution needed. When only one choice
  # is valid for the org's operating models, the template renders no radio
  # at all (just a fixed summary), so `activity_choice` won't be present;
  # fall back to that one forced choice in that case.
  defp apply_activity_choice(site_params, org_params) do
    activities =
      case site_activity_choices(org_params) do
        [only] -> only.activities
        _choices -> activities_for_choice(Map.get(site_params, "activity_choice"))
      end

    Map.put(site_params, "activities", activities)
  end

  defp activities_for_choice("pharmacy"), do: ["pharmacy"]
  defp activities_for_choice("laboratory"), do: ["laboratory"]
  defp activities_for_choice("pharmacy_laboratory"), do: ["pharmacy", "laboratory"]
  defp activities_for_choice("distribution"), do: ["distribution"]
  defp activities_for_choice("manufacturing"), do: ["manufacturing"]

  defp activities_for_choice(_choice), do: []

  defp licensee_name(licence), do: Licence.name(licence)
  defp licensee_address(licence), do: Licence.address(licence)

  defp maybe_autofill_site_fields(socket, licence) do
    socket
    |> autofill_field(:site_form, :site, :name, licensee_name(licence))
    |> autofill_field(:site_form, :site, :address, licensee_address(licence))
  end

  defp autofill_field(socket, assign_key, form_as, field, value)
       when is_binary(value) and value != "" do
    changeset = Map.fetch!(socket.assigns, assign_key).source

    if blank?(Ecto.Changeset.get_field(changeset, field)) do
      assign(
        socket,
        assign_key,
        changeset |> Ecto.Changeset.put_change(field, value) |> to_form(as: form_as)
      )
    else
      socket
    end
  end

  defp autofill_field(socket, _assign_key, _form_as, _field, _value), do: socket

  defp gs1_gln_registration_url, do: "https://gs1kenya.org/membership"

  defp gs1_key_verified?(gs1_key_check) do
    match?({:verified, _, _, _}, gs1_key_check) or
      match?({:missing_primary, _, _}, gs1_key_check) or
      gs1_key_check == :name_not_found
  end

  defp blank?(nil), do: true
  defp blank?(value), do: value |> to_string() |> String.trim() == ""

  defp member_gln_site_params(socket, site_params) do
    gln = Map.get(site_params, "gln", "")

    case Enum.find(socket.assigns.gs1_glns, &GlnLocation.same_gln?(Map.get(&1, "gln"), gln)) do
      nil ->
        site_params

      row ->
        location = GlnLocation.from_row(row)

        site_params
        |> Map.put("name", location.name || member_gln_description(row))
        |> Map.put("address", location.address || "")
        |> put_coord("lat", location.lat)
        |> put_coord("long", location.long)
    end
  end

  defp put_coord(params, _key, nil), do: params
  defp put_coord(params, key, value), do: Map.put(params, key, value)

  defp select_member_gln(socket, params, site_params) do
    if Map.get(params, "_target") == ["site", "gln"] do
      verify_member_gln(socket, site_params)
    else
      socket
    end
  end

  defp verify_member_gln(socket, site_params) do
    gln = Map.get(site_params, "gln", "")

    case Enum.find(socket.assigns.gs1_glns, &GlnLocation.same_gln?(Map.get(&1, "gln"), gln)) do
      nil ->
        assign(socket, :gln_check, :idle)

      row ->
        name = member_gln_description(row)
        address = GlnLocation.address(row)

        socket
        |> assign(:gln_verification_source, "gs1_member")
        |> assign(
          :gln_check,
          if(Sites.gln_taken?(gln), do: {:taken, name, address}, else: {:matched, name, address})
        )
    end
  end

  defp member_gln_description(row) do
    Enum.find_value(["description", "location", "address"], "", fn key ->
      value = Map.get(row, key, "")
      if blank?(value), do: nil, else: value
    end)
  end

  defp member_gln_option_label(row) do
    [member_gln_description(row), GlnLocation.address(row), Map.get(row, "gln")]
    |> Enum.reject(&blank?/1)
    |> Enum.join(" · ")
  end

  defp company_name(%{company: company}, _glns) when company not in [nil, ""], do: company
  defp company_name(_identity, glns), do: company_name_from_glns(glns)

  defp company_name_from_glns(glns) do
    glns
    |> Enum.map(&Map.get(&1, "company", ""))
    |> Enum.find("", &(not blank?(&1)))
  end

  defp maybe_check_gln(socket, params, site_params) do
    if Map.get(params, "_target") == ["site", "gln"] do
      check_gln(socket, site_params)
    else
      socket
    end
  end

  defp check_gln(socket, site_params) do
    gln = site_params |> Map.get("gln", "") |> to_string() |> String.trim()

    cond do
      not Regex.match?(~r/^\d{13}$/, gln) ->
        assign(socket, :gln_check, :idle)

      not gln_check_digit_valid?(gln) ->
        assign(socket, :gln_check, :invalid_check_digit)

      true ->
        socket
        |> assign(:gln_check, :checking)
        |> start_async(:gln_lookup, fn -> Grp.verify_gln(gln) end)
    end
  end

  defp gln_check_digit_valid?(gln) do
    {payload, check} = String.split_at(gln, -1)
    Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(payload)) == check
  end

  defp gln_present?(site_params) do
    site_params |> Map.get("gln", "") |> to_string() |> String.trim() != ""
  end

  defp suggested_site_activities(org_params) do
    org_params
    |> Map.get("operating_models", [])
    |> Enum.flat_map(fn
      "pharmacy" -> ["pharmacy"]
      "laboratory" -> ["laboratory"]
      "distributor" -> ["distribution"]
      "manufacturer" -> ["manufacturing"]
      _ -> []
    end)
  end

  # `continue_operating_model` rebuilds the
  # site changeset every time it runs — including a second time, if the
  # user goes back and continues again without changing anything upstream.
  # Unconditionally defaulting to `suggested_site_activities/1` there would
  # silently discard whatever the user explicitly picked on the site-setup
  # step's activity-choice radio (e.g. "Retail pharmacy + diagnostic lab"
  # when the plain default would only suggest the first one). Only fall
  # back to a single forced choice when nothing is selected, or what's
  # selected is no longer one of the valid choices for the current
  # operating models (e.g. the user went back and removed a model).
  defp preserved_or_suggested_site_activities(socket, org_params) do
    current =
      socket
      |> site_base()
      |> then(& &1.activities)
      |> List.wrap()
      |> Enum.map(&to_string/1)

    valid_choices = org_params |> site_activity_choices() |> Enum.map(&MapSet.new(&1.activities))

    if current != [] and MapSet.new(current) in valid_choices do
      current
    else
      case site_activity_choices(org_params) do
        [only] -> only.activities
        _choices -> []
      end
    end
  end

  defp operating_model_options do
    [
      {"pharmacy", "Retail pharmacy", "Dispense medicines directly to patients.",
       "hero-building-storefront"},
      {"laboratory", "Diagnostic laboratory", "Collect specimens and run diagnostic tests.",
       "hero-beaker"},
      {"distributor", "Pharmaceutical distributor",
       "Supply medicines to pharmacies, hospitals and other buyers.", "hero-truck"},
      {"manufacturer", "Pharmaceutical manufacturer",
       "Produce and serialize medicines for distribution.", "hero-cog-8-tooth"}
    ]
  end

  # The supported premises types a site can be licensed as.
  # Retail and wholesale are deliberately never offered together — PPB
  # licenses them on separate premises (see `Site.validate_activity_exclusivity/1`)
  # — and wholesale + lab is left out for now pending confirmation with
  # PPB/KMLTTB on whether that combination is actually valid.
  defp site_activity_choices(org_params) do
    allowed = MapSet.new(suggested_site_activities(org_params))

    [
      %{
        key: "pharmacy",
        label: "Retail pharmacy",
        description: "Dispense medicines directly to patients.",
        icon: "hero-building-storefront",
        activities: ["pharmacy"]
      },
      %{
        key: "laboratory",
        label: "Diagnostic laboratory",
        description: "Collect specimens and run diagnostic tests.",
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
        description: "Supply medicines to pharmacies, hospitals and other buyers.",
        icon: "hero-truck",
        activities: ["distribution"]
      },
      %{
        key: "manufacturing",
        label: "Pharmaceutical manufacturer",
        description: "Produce and serialize medicines for distribution.",
        icon: "hero-cog-8-tooth",
        activities: ["manufacturing"]
      }
    ]
    |> Enum.filter(fn choice -> Enum.all?(choice.activities, &(&1 in allowed)) end)
  end

  defp operating_model_values(form) do
    form[:operating_models].value |> List.wrap() |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp operating_model_selected?(form, value) do
    form |> operating_model_values() |> Enum.map(&to_string/1) |> Enum.member?(value)
  end

  defp selected_operating_model_count(form), do: form |> operating_model_values() |> length()

  defp activity_choice_selected?(form, choice) do
    current = form[:activities].value |> List.wrap() |> Enum.map(&to_string/1) |> MapSet.new()
    MapSet.new(choice.activities) == current
  end

  # Registering with GS1 Kenya has no key step; while we wait for GS1 the
  # wizard still counts as being on the first one.
  defp step_index(:gs1_key, %{}), do: 1

  defp step_index(step, identity),
    do: Enum.find_index(steps(identity), &(&1 == step)) + 1

  defp gs1_gate?(assigns), do: assigns.gs1_sso? and is_nil(assigns.gs1_identity)

  defp step_label(step), do: Map.fetch!(@step_labels, step)
  defp steps(nil), do: @steps
  defp steps(_identity), do: @steps -- [:gs1_key]

  defp step_state(current, step, identity) do
    current = step_index(current, identity)

    cond do
      step_index(step, identity) < current -> "done"
      step_index(step, identity) == current -> "current"
      true -> "upcoming"
    end
  end

  defp signup_title(:operating_model), do: "Tell us about your organization"
  defp signup_title(:gs1_key), do: "Connect your GS1 account"
  defp signup_title(:main_location), do: "Set up your main site"
  defp signup_title(:administrator), do: "Create your administrator"

  defp signup_subtitle(:operating_model),
    do:
      "Select all the services your organization operates. You can select both manufacturer and distributor."

  defp signup_subtitle(:gs1_key),
    do: "We use your GS1 member account to set up your organization and locations."

  defp signup_subtitle(:main_location),
    do:
      "Choose your main site from your GS1 account and select its activity. You can add other sites after signup."

  defp signup_subtitle(:administrator),
    do: "Add the administrator who will manage your sites, team, and organization settings."

  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :label, :string, required: true
  attr :description, :string, default: nil
  attr :selected, :boolean, default: false
  attr :type, :string, default: "checkbox"

  defp signup_option_card(assigns) do
    ~H"""
    <label class={["td-option", @selected && "is-selected"]}>
      <input type={@type} name={@name} value={@value} checked={@selected} />
      <span class="td-oc-rd" aria-hidden="true"></span>
      <span class="td-oc-tx">
        <span class="td-option-title">{@label}</span>
        <span :if={@description} class="td-note">{@description}</span>
      </span>
    </label>
    """
  end

  def render(assigns) do
    ~H"""
    <div
      id="signup-onboarding"
      class="td-auth is-wide"
      data-step={@step}
      data-signup-complete={to_string(@trigger_login)}
      phx-hook=".SignupDraft"
    >
      <script :type={Phoenix.LiveView.ColocatedHook} name=".SignupDraft">
        const storageKey = "thamani-dawa:signup-draft:v2"
        const draftVersion = 2
        const lifetime = 12 * 60 * 60 * 1000

        export default {
          mounted() {
            this.draft = this.readDraft()
            this.capture = () => this.captureVisibleFields()
            this.el.addEventListener("input", this.capture)
            this.el.addEventListener("change", this.capture)
            this.handleEvent("clear_signup_draft", () => this.clearDraft())

            if (this.draft) {
              this.showRestoring()
              this.restoreTimeout = setTimeout(() => this.finishRestoring(), 2000)
              this.pushEvent("restore_signup_draft", this.draft, () => this.finishRestoring())
            }
          },

          updated() {
            if (this.el.dataset.signupComplete === "true") {
              this.clearDraft()
              return
            }

            this.captureVisibleFields()
          },

          destroyed() {
            clearTimeout(this.restoreTimeout)
            this.el.removeEventListener("input", this.capture)
            this.el.removeEventListener("change", this.capture)
          },

          readDraft() {
            try {
              const draft = JSON.parse(localStorage.getItem(storageKey))
              if (!draft || draft.version !== draftVersion || draft.expiresAt <= Date.now()) {
                localStorage.removeItem(storageKey)
                return null
              }
              return draft
            } catch (_error) {
              localStorage.removeItem(storageKey)
              return null
            }
          },

          captureVisibleFields() {
            const draft = this.draft || {
              version: draftVersion,
              organization: {},
              site: {}
            }

            draft.step = this.el.dataset.step
            draft.expiresAt = Date.now() + lifetime
            draft.organization = this.formValues("organization", [
              "operating_models",
              "name"
            ], draft.organization)
            draft.site = this.formValues("site", [
              "activity_choice",
              "gln",
              "name",
              "address"
            ], draft.site)

            this.draft = draft
            try { localStorage.setItem(storageKey, JSON.stringify(draft)) } catch (_error) {}
          },

          formValues(scope, fields, previous) {
            const values = {...(previous || {})}

            fields.forEach(field => {
              const inputs = [...this.el.querySelectorAll(`[name="${scope}[${field}]"], [name="${scope}[${field}][]"]`)]
              if (!inputs.length) return

              const multiple = inputs.some(input => input.name.endsWith("[]"))
              const isRadioGroup = inputs.every(input => input.type === "radio")

              if (multiple || inputs.some(input => input.type === "checkbox")) {
                values[field] = inputs
                  .filter(input => input.value && (input.type !== "checkbox" || input.checked))
                  .map(input => input.value)
              } else if (isRadioGroup) {
                // Several radios share this name; the last one in the DOM
                // isn't necessarily the checked one, unlike a plain text/
                // hidden input, so it must be found explicitly.
                const checked = inputs.find(input => input.checked)
                values[field] = checked ? checked.value : ""
              } else {
                values[field] = inputs[inputs.length - 1].value
              }
            })

            return values
          },

          clearDraft() {
            this.draft = null
            try { localStorage.removeItem(storageKey) } catch (_error) {}
          },

          showRestoring() {
            const restoring = this.el.querySelector("#signup-restoring")
            if (restoring) {
              restoring.hidden = false
              restoring.classList.remove("hidden")
            }
          },

          finishRestoring() {
            clearTimeout(this.restoreTimeout)
            const restoring = this.el.querySelector("#signup-restoring")
            if (restoring) {
              restoring.hidden = true
              restoring.classList.add("hidden")
            }
          }
        }
      </script>

      <div
        id="signup-restoring"
        role="status"
        aria-live="polite"
        phx-update="ignore"
        hidden
        class="hidden fixed inset-0 z-[100] flex items-center justify-center bg-[var(--thamani-surface)]"
      >
        <div class="flex flex-col items-center px-6 text-center">
          <span class="flex size-12 items-center justify-center rounded-full bg-td-accent-tint text-[var(--thamani-forest)]">
            <.td_icon name="arrows-clockwise" class="size-6 animate-spin" />
          </span>
          <p class="mt-4 text-base font-semibold text-[var(--thamani-forest)]">
            Restoring your progress&hellip;
          </p>
          <p class="mt-1 text-sm text-[var(--thamani-pewter)]">
            Taking you back to where you left off.
          </p>
        </div>
      </div>

      <div class="td-auth-corner">
        <.td_button variant="secondary" label="Log in" navigate={~p"/login"} />
      </div>

      <div class="td-auth-col">
        <a href="/" aria-label="Thamani Dawa home" class="td-auth-logo">
          <img src="/images/logo-transparent.png" alt="Thamani Dawa" />
        </a>

        <ThamaniDawaWeb.Layouts.flash_group flash={@flash} />

        <.td_auth_card
          :if={gs1_gate?(assigns)}
          title="Register with GS1 Kenya"
          subtitle="Organizations register with their GS1 Kenya member login. We connect your API key, prefixes and GLNs for you."
        >
          <div id="gs1-register" class="td-auth-gs1">
            <.td_button
              id="gs1-register-button"
              variant="primary"
              size="lg"
              label="Continue with GS1 Kenya"
              href={~p"/auth/gs1"}
            />
            <p class="td-note">
              Only someone who manages your company's GS1 Kenya account can register it. Team members are invited by an administrator after registration.
            </p>
          </div>
        </.td_auth_card>

        <.td_auth_card
          :if={!gs1_gate?(assigns)}
          title={signup_title(@step)}
          subtitle={signup_subtitle(@step)}
        >
          <:steps>
            <.td_step
              :for={step <- steps(@gs1_identity)}
              number={step_index(step, @gs1_identity)}
              label={step_label(step)}
              state={step_state(@step, step, @gs1_identity)}
            />
          </:steps>

          <div :if={@gs1_identity} id="gs1-identity" class="td-org-badge mb-6">
            <.td_icon name="check-circle" class="size-5 shrink-0" />
            <span class="min-w-0 grow">
              <span>Registering with GS1 Kenya</span>
              <b>{@gs1_identity.company || @gs1_identity.email}</b>
            </span>
            <.link
              id="gs1-identity-cancel"
              href={~p"/auth/gs1/pending"}
              method="delete"
              class="shrink-0 text-xs font-semibold underline underline-offset-4"
            >
              Not you?
            </.link>
          </div>

          <div id={"step-panel-#{@step}"} class="thamani-step-enter">
            <%= case @step do %>
              <% :operating_model -> %>
                <.form
                  for={@org_form}
                  id="organization-setup-form"
                  class="td-stack"
                  phx-change="validate_operating_model"
                  phx-submit="continue_operating_model"
                >
                  <fieldset class="td-oc-set">
                    <legend class="sr-only">Organization services</legend>
                    <div class="td-oc-hrow">
                      <span>Select all that apply</span>
                      <%= if selected_operating_model_count(@org_form) > 0 do %>
                        <span id="operating-model-selection-count">
                          <span class="td-oc-cnt">{number(selected_operating_model_count(@org_form))}</span>
                          selected
                        </span>
                      <% end %>
                    </div>
                    <input type="hidden" name="organization[operating_models][]" value="" />
                    <div class="td-mode-grid">
                      <%= for {value, label, description, _icon} <- operating_model_options() do %>
                        <.signup_option_card
                          name="organization[operating_models][]"
                          value={value}
                          label={label}
                          description={description}
                          selected={operating_model_selected?(@org_form, value)}
                        />
                      <% end %>
                    </div>
                    <%= for error <- @org_form[:operating_models].errors do %>
                      <p class="mt-2 text-xs text-red-700">{translate_error(error)}</p>
                    <% end %>
                  </fieldset>

                  <.td_button
                    id="onboarding-continue"
                    type="submit"
                    variant="primary"
                    size="lg"
                    label="Continue"
                  />
                </.form>
              <% :gs1_key when not is_nil(@gs1_identity) -> %>
                <div id="gs1-connecting" class="td-stack">
                  <%= if @gs1_key_check == :checking do %>
                    <p class="inline-flex items-center gap-2 text-sm">
                      <.td_icon name="arrows-clockwise" class="size-4 animate-spin" />
                      Connecting to your GS1 Kenya account
                    </p>
                  <% else %>
                    <p class="text-sm" style="color: var(--color-td-danger)">
                      We couldn't read your GS1 Kenya account. Try again in a moment.
                    </p>
                    <.td_button
                      id="gs1-connect-retry"
                      type="button"
                      variant="primary"
                      size="lg"
                      label="Try again"
                      phx-click="retry_gs1_connection"
                    />
                  <% end %>
                </div>
              <% :gs1_key -> %>
                <.form for={@gs1_form} id="gs1-key-form" phx-submit="verify_gs1_key">
                  <div class="mb-8">
                    <.thamani_input
                      field={@gs1_form[:api_key]}
                      type="text"
                      label="GS1 API key"
                      autocomplete="off"
                      sensitive
                      required
                    >
                      <:badge :if={gs1_key_verified?(@gs1_key_check)}>
                        <span
                          id="gs1-key-verified-badge"
                          class="inline-flex items-center gap-1 rounded-full bg-td-accent-tint px-2.5 py-1 text-xs font-semibold text-[var(--thamani-forest)]"
                        >
                          <.td_icon name="check-circle" class="size-3.5" /> Verified
                        </span>
                      </:badge>
                    </.thamani_input>
                    <p class="-mt-3 mb-2 text-xs text-[var(--thamani-pewter)]">
                      We verify this with GS1 as soon as you enter it
                    </p>
                    <%= case @gs1_key_check do %>
                      <% :checking -> %>
                        <p class="mb-2 inline-flex items-center gap-1.5 text-xs font-medium text-[var(--thamani-pewter)]">
                          <.td_icon name="arrows-clockwise" class="size-3.5 animate-spin" />
                          Verifying with GS1
                        </p>
                      <% :invalid -> %>
                        <p class="mb-2 text-xs" style="color: var(--color-td-danger)">
                          This key was not accepted by GS1. Check it and try again.
                        </p>
                      <% :unavailable -> %>
                        <p class="mb-2 text-xs" style="color: var(--color-td-ink-2)">
                          We could not reach GS1. Try again in a moment.
                        </p>
                      <% _ -> %>
                    <% end %>
                    <aside
                      :if={@gs1_key_check == :idle}
                      class="mt-5 rounded-xl border border-td-hairline bg-td-accent-tint px-5 py-5"
                    >
                      <div class="flex items-start gap-4">
                        <.td_icon name="info" class="mt-0.5 size-5 shrink-0" />
                        <div>
                          <p class="text-sm font-semibold text-[var(--thamani-forest)]">
                            Not sure what this is?
                          </p>
                          <p class="mt-1.5 max-w-2xl text-xs leading-5 text-[var(--thamani-pewter)]">
                            Your GS1 API key lets us securely retrieve the company prefixes and GLNs assigned to your membership.
                          </p>
                          <a
                            id="gs1-membership-link"
                            href={gs1_gln_registration_url()}
                            target="_blank"
                            rel="noopener noreferrer"
                            class="mt-3 inline-flex items-center gap-1 text-xs font-semibold text-[var(--thamani-forest)] underline decoration-[color-mix(in_srgb,var(--thamani-forest)_35%,transparent)] underline-offset-4 transition hover:decoration-[var(--thamani-forest)]"
                          >
                            Get one from GS1 Kenya <.td_icon name="arrow-up-right" class="size-3.5" />
                          </a>
                        </div>
                      </div>
                    </aside>
                  </div>
                  <.td_button
                    :if={!gs1_key_verified?(@gs1_key_check)}
                    id="verify-gs1-key"
                    type="submit"
                    variant="primary"
                    size="lg"
                    label="Verify"
                    disabled={@gs1_key_check == :checking}
                  />
                </.form>

                <%= if gs1_key_verified?(@gs1_key_check) do %>
                  <div class="mt-6">
                    <div
                      :if={!blank?(@gs1_company_name)}
                      id="gs1-organization-badge"
                      class="td-org-badge"
                    >
                      <.td_icon name="buildings" class="size-5 shrink-0" />
                      <span class="min-w-0 grow">
                        <span>Verified organization</span>
                        <b>{@gs1_company_name}</b>
                      </span>
                      <.td_icon name="check-circle" class="size-5 shrink-0" />
                    </div>
                    <p
                      :if={blank?(@gs1_company_name) or @gs1_key_check == :name_not_found}
                      class="mb-4 text-xs"
                      style="color: var(--color-td-danger)"
                    >
                      Check the company details on your GS1 Kenya account, then verify again.
                    </p>
                    <.form for={@gs1_form} id="gs1-continue-form" phx-submit="continue_gs1_key">
                      <div class="td-header-actions">
                        <.td_button
                          id="gs1-key-back"
                          type="button"
                          variant="secondary"
                          label="Back"
                          phx-click="back"
                          phx-value-from="gs1_key"
                        />
                        <.td_button
                          id="gs1-key-continue"
                          type="submit"
                          variant="primary"
                          size="lg"
                          label="Continue"
                        />
                      </div>
                    </.form>
                  </div>
                <% end %>
              <% :main_location -> %>
                <.form
                  for={@site_form}
                  id="site-setup-form"
                  phx-change="validate_site"
                  phx-submit="continue_site"
                >
                  <input
                    :if={not match?({:matched, nil, _}, @gln_check)}
                    type="hidden"
                    name="site[name]"
                    value={@site_form[:name].value}
                  />
                  <input type="hidden" name="site[address]" value={@site_form[:address].value} />

                  <div class="mb-8">
                    <.input
                      field={@site_form[:gln]}
                      type="combobox"
                      placeholder="Select a GLN from your GS1 account"
                      options={
                        Enum.map(@gs1_glns, fn row ->
                          {member_gln_option_label(row), Map.get(row, "gln")}
                        end)
                      }
                      label="Main site GLN"
                      required
                    />
                    <%= case @gln_check do %>
                      <% :checking -> %>
                        <p class="-mt-4 inline-flex items-center gap-1.5 text-xs font-medium text-[var(--thamani-pewter)]">
                          <.td_icon name="arrows-clockwise" class="size-3.5 animate-spin" />
                          Checking with the GS1 registry&hellip;
                        </p>
                      <% {:matched, name, address} when is_binary(name) -> %>
                        <div class="-mt-4 mb-2 rounded-lg bg-td-accent-tint px-3 py-2.5 text-xs font-semibold text-[var(--thamani-forest)]">
                          <p class="inline-flex items-center gap-1.5">
                            <.td_icon name="check-circle" class="size-4" /> Verified · {name}
                          </p>
                          <p :if={address} class="mt-1 font-normal text-[var(--thamani-pewter)]">
                            {address}
                          </p>
                        </div>
                      <% {:matched, nil, address} -> %>
                        <div class="-mt-4 mb-2 rounded-lg bg-td-accent-tint px-3 py-2.5 text-xs font-semibold text-[var(--thamani-forest)]">
                          <p class="inline-flex items-center gap-1.5">
                            <.td_icon name="check-circle" class="size-4" /> Verified with GS1
                          </p>
                          <p :if={address} class="mt-1 font-normal text-[var(--thamani-pewter)]">
                            {address}
                          </p>
                        </div>
                        <.td_input
                          field={@site_form[:name]}
                          label="Main site name"
                          placeholder="e.g. Afya CBD"
                          phx-debounce="blur"
                          required
                        />
                      <% {:inactive, name, address} when is_binary(name) -> %>
                        <div class="-mt-4 mb-2 rounded-lg bg-td-warning-tint px-3 py-2.5 text-xs font-semibold text-td-warning">
                          <p class="inline-flex items-center gap-1.5">
                            <.td_icon name="warning" class="size-4" />
                            Found · {name} · not currently active in the GS1 registry.
                          </p>
                          <p :if={address} class="mt-1 font-normal text-td-warning">
                            {address}
                          </p>
                        </div>
                      <% {:inactive, nil, _address} -> %>
                        <p class="-mt-4 inline-flex items-center gap-1.5 rounded-lg bg-td-warning-tint px-3 py-2 text-xs font-semibold text-td-warning">
                          <.td_icon name="warning" class="size-4" />
                          Found in the GS1 registry, but not currently active.
                        </p>
                      <% {:taken, _name, _address} -> %>
                        <p class="-mt-4 inline-flex items-center gap-1.5 rounded-lg bg-td-danger-tint px-3 py-2 text-xs font-semibold text-td-danger">
                          <.td_icon name="warning" class="size-4" />
                          This GLN is already registered to another location on Thamani Dawa. Choose another GLN.
                        </p>
                      <% :not_found -> %>
                        <p class="-mt-4 inline-flex items-center gap-1.5 rounded-lg bg-td-warning-tint px-3 py-2 text-xs font-semibold text-td-warning">
                          <.td_icon name="warning" class="size-4" />
                          We could not find this GLN in the GS1 registry. Double-check the number before continuing.
                        </p>
                      <% :invalid_check_digit -> %>
                        <p class="-mt-4 inline-flex items-center gap-1.5 rounded-lg bg-td-warning-tint px-3 py-2 text-xs font-semibold text-td-warning">
                          <.td_icon name="warning" class="size-4" />
                          That does not look like a valid GLN. Double-check the digits.
                        </p>
                      <% :unavailable -> %>
                        <p class="-mt-4 text-xs text-[var(--thamani-pewter)]">
                          We could not reach the GS1 registry to verify this GLN. Try again in a
                          moment.
                        </p>
                      <% _ -> %>
                        <p class="mb-2 -mt-4 text-xs text-[var(--thamani-pewter)]">
                          We verify this with the GS1 registry as soon as you enter it.
                        </p>
                    <% end %>
                  </div>

                  <%= if match?({:matched, _, _}, @gln_check) do %>
                    <%= case site_activity_choices(@organization_params) do %>
                      <% [only] -> %>
                        <input type="hidden" name="site[activity_choice]" value={only.key} />
                      <% choices -> %>
                        <fieldset class="mb-7">
                          <legend class="text-sm font-medium text-[var(--thamani-forest)]">
                            What happens at your main site?<span class="text-td-danger">&nbsp;*</span>
                          </legend>
                          <p class="mb-3 mt-1 max-w-2xl text-xs leading-5 text-[var(--thamani-pewter)]">
                            Choose the activity for this main site. Manufacturing and distribution
                            need separate sites. You can create your other sites after signup.
                          </p>
                          <div class="grid grid-cols-1 gap-2">
                            <%= for choice <- choices do %>
                              <.signup_option_card
                                type="radio"
                                name="site[activity_choice]"
                                value={choice.key}
                                label={choice.label}
                                description={choice.description}
                                selected={activity_choice_selected?(@site_form, choice)}
                              />
                            <% end %>
                          </div>
                          <%= for error <- @site_form[:activities].errors do %>
                            <p class="mt-2 text-xs text-red-700">{translate_error(error)}</p>
                          <% end %>
                        </fieldset>
                    <% end %>
                  <% end %>

                  <div class="td-header-actions">
                    <.td_button
                      id="main-location-back"
                      type="button"
                      variant="secondary"
                      label="Back"
                      phx-click="back"
                      phx-value-from="main_location"
                    />
                    <.td_button
                      id="main-location-continue"
                      type="submit"
                      variant="primary"
                      size="lg"
                      label={
                        if @gln_check == :checking, do: "Checking GS1 registry…", else: "Continue"
                      }
                      disabled={not match?({:matched, _, _}, @gln_check)}
                    />
                  </div>
                </.form>
              <% :administrator -> %>
                <.form
                  for={@admin_form}
                  phx-submit="save"
                  phx-change="validate_administrator"
                  phx-trigger-action={@trigger_login}
                  action={if @gs1_identity, do: ~p"/auth/gs1/complete", else: ~p"/login"}
                  method="post"
                  id="signup-form"
                >
                  <input type="hidden" name="start_tour" value="true" />
                  <div class="td-mode-grid" style="margin-bottom: 16px">
                    <.td_input
                      id="user_first_name"
                      name="user[first_name]"
                      value={@admin_first_name}
                      label="First name"
                      placeholder="Jane"
                      autocomplete="given-name"
                      phx-debounce="blur"
                      required
                    />
                    <.td_input
                      id="user_last_name"
                      name="user[last_name]"
                      value={@admin_last_name}
                      label="Last name"
                      placeholder="Mwangi"
                      autocomplete="family-name"
                      phx-debounce="blur"
                      required
                    />
                  </div>
                  <p
                    :for={error <- @admin_form[:name].errors}
                    class="-mt-3 mb-5 text-[13px] text-thamani-error"
                  >
                    {translate_error(error)}
                  </p>

                  <.td_input
                    :if={@gs1_identity}
                    id="user_gs1_email"
                    name="gs1_email"
                    value={@gs1_identity.email}
                    label="Email address"
                    hint="From your GS1 Kenya account. You will sign in with GS1 Kenya."
                    errors={Enum.map(@admin_form[:email].errors, &translate_error/1)}
                    readonly
                  />

                  <.td_input
                    :if={is_nil(@gs1_identity)}
                    field={@admin_form[:email]}
                    type="email"
                    label="Email address"
                    placeholder="you@organization.com"
                    autocomplete="email"
                    phx-debounce="blur"
                    required
                  />

                  <.td_input
                    :if={is_nil(@gs1_identity)}
                    field={@admin_form[:password]}
                    type="password"
                    label="Password"
                    hint="At least 6 characters"
                    placeholder="••••••••"
                    autocomplete="new-password"
                    phx-debounce="blur"
                    required
                  />

                  <.td_input
                    :if={is_nil(@gs1_identity)}
                    field={@admin_form[:password_confirmation]}
                    type="password"
                    label="Confirm password"
                    placeholder="••••••••"
                    autocomplete="new-password"
                    phx-debounce="blur"
                    required
                  />

                  <div class="mb-7">
                    <label class="flex cursor-pointer items-start gap-3">
                      <input
                        type="hidden"
                        name={@admin_form[:accepted_legal_terms].name}
                        value="false"
                      />
                      <input
                        id={@admin_form[:accepted_legal_terms].id}
                        type="checkbox"
                        name={@admin_form[:accepted_legal_terms].name}
                        value="true"
                        checked={@admin_form[:accepted_legal_terms].value in [true, "true"]}
                        required
                        class="mt-0.5 size-4 shrink-0 rounded border-[var(--thamani-stone)] bg-transparent text-[var(--thamani-forest)] accent-[var(--thamani-forest)] focus:ring-2 focus:ring-[var(--color-td-accent-tint)]"
                      />
                      <span class="text-xs leading-5 text-[var(--thamani-pewter)]">
                        I agree to the
                        <a
                          href={~p"/terms"}
                          target="_blank"
                          rel="noopener noreferrer"
                          class="font-semibold text-[var(--thamani-forest)] underline underline-offset-2"
                        >Terms of Service</a>
                        and acknowledge the <a
                          href={~p"/privacy"}
                          target="_blank"
                          rel="noopener noreferrer"
                          class="font-semibold text-[var(--thamani-forest)] underline underline-offset-2"
                        >Privacy Policy</a>.
                      </span>
                    </label>
                    <%= for error <- @admin_form[:accepted_legal_terms].errors do %>
                      <p class="mt-1.5 pl-7 text-xs text-red-700">{translate_error(error)}</p>
                    <% end %>
                  </div>

                  <div class="td-header-actions">
                    <.td_button
                      id="onboarding-back"
                      type="button"
                      variant="secondary"
                      label="Back"
                      phx-click="back"
                      phx-value-from="administrator"
                    />
                    <.td_button
                      id="signup-submit"
                      type="submit"
                      variant="primary"
                      size="lg"
                      label="Create account"
                    />
                  </div>
                </.form>
            <% end %>
          </div>

          <:footer>
            <p class="td-auth-switch">
              Already have an account? <.link navigate={~p"/login"}>Log in</.link>
            </p>
          </:footer>
        </.td_auth_card>
      </div>
      <nav class="td-auth-legal" aria-label="Legal">
        <.link href={~p"/privacy"}>Privacy</.link>
        <.link href={~p"/terms"}>Terms</.link>
        <.link href={~p"/contact"}>Help</.link>
      </nav>
    </div>
    """
  end
end
