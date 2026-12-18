defmodule ThamaniDawa.Organizations do
  @moduledoc """
  The tenant boundary. Every other context scopes its queries by the
  `organization_id` returned from here.
  """

  import Ecto.Query, warn: false
  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Grp.GlnVerificationWorker
  alias ThamaniDawa.Grp.PrefixVerificationWorker
  alias ThamaniDawa.GS1.GlnLocation
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Kmlttb.VerificationWorker, as: KmlttbVerificationWorker
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Organizations.OrganizationGs1Prefix
  alias ThamaniDawa.Ppb.VerificationWorker, as: PpbVerificationWorker
  alias ThamaniDawa.Products
  alias ThamaniDawa.RegistryCache
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site

  @doc "Maps only GS1's explicit healthcare sectors to portal operating models."
  def gs1_operating_model("Healthcare Manufacturer"), do: :manufacturer
  def gs1_operating_model("Healthcare Distributor"), do: :distributor
  def gs1_operating_model(_sector), do: nil

  @doc "Changes a healthcare organization and one of its sites; platform superadmins and the personal GS1 operator account only."
  def set_healthcare_role(scope, organization_id, site_id, role) do
    with true <-
           ThamaniDawa.Accounts.Scope.healthcare_type_editor?(scope) and
             role in ["manufacturer", "distributor"],
         {:ok, site_id} <- Ecto.Type.cast(:id, site_id),
         %Site{contract_manufacturer_id: nil} = site <-
           Repo.get_by(Site, organization_id: organization_id, id: site_id) do
      organization = get_organization!(organization_id)
      model = if role == "manufacturer", do: :manufacturer, else: :distributor

      actor = %{user_id: scope.user.id, organization_id: organization.id}

      Repo.with_audit_actor(actor, fn ->
        persist_healthcare_role(organization, site, model)
      end)
    else
      false -> {:error, :unauthorized}
      _ -> {:error, :invalid_site}
    end
  end

  defp persist_healthcare_role(organization, site, model) do
    Repo.transaction(fn -> update_healthcare_role!(organization, site, model) end)
  end

  defp update_healthcare_role!(organization, site, model) do
    activity = healthcare_activity(model)

    site
    |> Site.default_changeset(%{activities: [activity]}, licences: :optional)
    |> Repo.audited_update!()

    # Other owned locations keep their activities and must remain accessible.
    models =
      organization.id
      |> Sites.list_sites()
      |> Enum.filter(&is_nil(&1.contract_manufacturer_id))
      |> Enum.flat_map(& &1.activities)
      |> Enum.map(fn
        :manufacturing -> :manufacturer
        :distribution -> :distributor
        other -> other
      end)
      |> Enum.uniq()

    organization |> Ecto.Changeset.change(operating_models: models) |> Repo.audited_update!()
  end

  defp sync_gs1_role(organization, identity) do
    case gs1_operating_model(Map.get(identity, :sector)) do
      nil -> {:ok, organization}
      model -> Repo.transaction(fn -> sync_healthcare_sites!(organization, model) end)
    end
  end

  defp sync_healthcare_sites!(organization, model) do
    updated = organization |> Ecto.Changeset.change(operating_models: [model]) |> Repo.update!()
    # Also repair the primary site when an older signup assigned the wrong activity.
    primary_gln = organization.gln || ""

    from(site in Site,
      where:
        site.organization_id == ^organization.id and is_nil(site.contract_manufacturer_id) and
          (:manufacturing in site.activities or :distribution in site.activities or
             site.gln == ^primary_gln)
    )
    |> Repo.all()
    |> Enum.each(&sync_healthcare_site!(&1, model))

    updated
  end

  defp sync_healthcare_site!(site, model) do
    site
    |> Site.default_changeset(%{activities: [healthcare_activity(model)]}, licences: :optional)
    |> Repo.update!()
  end

  defp healthcare_activity(:manufacturer), do: :manufacturing
  defp healthcare_activity(:distributor), do: :distribution

  @doc "Gets a single organization. Raises if not found."
  def get_organization!(id), do: Repo.get!(Organization, id)

  @doc "Gets only the organization display name, without loading integration credentials."
  def get_organization_name!(id) do
    Repo.one!(
      from organization in Organization, where: organization.id == ^id, select: organization.name
    )
  end

  @doc "Whether this organization may generate serials without a customer order."
  def stock_serialization_enabled?(%Organization{} = organization),
    do: organization.stock_serialization_enabled == true

  @doc """
  Whether `name` collides with an existing organization's name (ignoring
  case/accents/punctuation, the same normalization the DB-level `name_key`
  uniqueness constraint enforces at insert time). Lets the signup wizard
  flag a collision as soon as the GS1 prefix resolves a name, instead of
  only discovering it after the user has filled out every remaining step.
  """
  @spec organization_name_taken?(String.t()) :: boolean()
  def organization_name_taken?(name) when is_binary(name) and name != "" do
    key = Organization.name_key(name)
    Repo.exists?(from(o in Organization, where: o.name_key == ^key))
  end

  def organization_name_taken?(_name), do: false

  @doc """
  Builds the post-signup "getting started" checklist for `organization`.
  The primary location is created during signup and is intentionally not
  repeated here. Shared by the inline checklist card on
  `OrgDashboardLive` and the full-screen `OnboardingLive` flow, so both read
  item completion from the same place rather than duplicating the done?
  logic.

  Order: Branches/sites and Products — the last item only for
  organizations that actually dispense or distribute stock.
  """
  def onboarding_checklist(%Organization{} = organization, _primary_site) do
    [
      %{
        key: :add_branch,
        label: "Set up your locations",
        description: "Add the branches your team will work from before inviting them.",
        cta: "Add a branch",
        done?: Sites.multi_site?(organization.id),
        path: "/org/sites/new"
      }
    ]
    |> maybe_add_checklist_item(organization, :first_product, [:pharmacy, :distributor],
      label: "Add your products",
      description: "Build your catalogue so stock can be received and dispensed.",
      cta: "Add a product",
      done?: &(Products.list_products(&1) != []),
      path: "/org/products/new"
    )
    |> maybe_add_checklist_item(
      organization,
      :connect_keys,
      [:pharmacy, :laboratory, :distributor, :manufacturer],
      label: "Connect your tracing keys",
      description: "Add your EPCIS keys so PPB reporting works.",
      cta: "Add API keys",
      done?: fn _ -> keys_ready?(organization) end,
      path: "/onboarding/api-keys"
    )
  end

  @doc """
  `{completed, total}` counts for `onboarding_checklist/2`, used by every
  onboarding-step page (`OnboardingLive` and embedded task screens) to render a
  consistent progress bar without each one recomputing the checklist by
  hand.
  """
  @spec onboarding_progress(Organization.t()) :: {non_neg_integer(), non_neg_integer()}
  def onboarding_progress(%Organization{} = organization) do
    items = onboarding_checklist(organization, nil)
    {Enum.count(items, & &1.done?), length(items)}
  end

  defp maybe_add_checklist_item(items, organization, key, applicable_models, opts) do
    if Enum.any?(organization.operating_models, &(&1 in applicable_models)) do
      done_check = Keyword.fetch!(opts, :done?)

      items ++
        [
          %{
            key: key,
            label: Keyword.fetch!(opts, :label),
            description: Keyword.fetch!(opts, :description),
            cta: Keyword.fetch!(opts, :cta),
            done?: done_check.(organization.id),
            path: Keyword.fetch!(opts, :path)
          }
        ]
    else
      items
    end
  end

  def change_organization_details(%Organization{} = organization, attrs \\ %{}) do
    Organization.details_changeset(organization, attrs)
  end

  def change_organization_settings(%Organization{} = organization, attrs \\ %{}) do
    Organization.settings_changeset(organization, attrs)
  end

  def update_organization_settings(%Organization{} = organization, attrs) do
    changeset = Organization.settings_changeset(organization, attrs)
    gln_changed? = Ecto.Changeset.get_change(changeset, :gln) not in [nil, ""]

    with {:ok, updated} <- Repo.update(changeset) do
      if gln_changed? do
        Oban.insert(GlnVerificationWorker.new(%{record: "organization", id: updated.id}))
      end

      {:ok, updated}
    end
  end

  def update_organization_details(%Organization{} = organization, attrs) do
    organization
    |> Organization.details_changeset(attrs)
    |> Repo.update()
  end

  @doc "Marks a GS1 company prefix's verification status directly (skips Oban)."
  def mark_prefix_verification_status(%OrganizationGs1Prefix{} = prefix, status)
      when status in [:verified, :failed] do
    now = if status == :verified, do: DateTime.utc_now(:second)

    prefix
    |> Ecto.Changeset.change(verification_status: status, verified_at: now)
    |> Repo.update()
  end

  @doc "Lists an organization's GS1 company prefixes, primary first."
  def list_gs1_prefixes(organization_id) do
    Repo.all(
      from p in OrganizationGs1Prefix,
        where: p.organization_id == ^organization_id,
        order_by: [desc: p.is_primary, asc: p.inserted_at]
    )
  end

  @doc "The organization's primary GS1 company prefix record, or `nil` if it has none."
  def primary_gs1_prefix(organization_id) do
    Repo.one(
      from p in OrganizationGs1Prefix,
        where: p.organization_id == ^organization_id and p.is_primary
    )
  end

  @doc """
  Adds a new GS1 company prefix to an organization and enqueues its
  verification against the GS1 registry. The first prefix an organization
  adds automatically becomes its primary one (used for building
  GTINs/SSCCs); later prefixes are added as secondary unless the caller
  explicitly promotes one with `set_primary_gs1_prefix/1`.
  """
  def add_gs1_prefix(%Organization{} = organization, attrs) do
    is_primary = is_nil(primary_gs1_prefix(organization.id))

    attrs =
      attrs
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.put("organization_id", organization.id)
      |> Map.put_new("is_primary", is_primary)

    with {:ok, prefix} <-
           %OrganizationGs1Prefix{} |> OrganizationGs1Prefix.changeset(attrs) |> Repo.insert() do
      Oban.insert(PrefixVerificationWorker.new(%{organization_gs1_prefix_id: prefix.id}))
      {:ok, prefix}
    end
  end

  @doc """
  Promotes `prefix` to be the organization's primary GS1 company prefix
  (the one used to build GTINs/SSCCs), demoting whichever prefix held that
  role before.
  """
  def set_primary_gs1_prefix(%OrganizationGs1Prefix{} = prefix) do
    Repo.transaction(fn ->
      from(p in OrganizationGs1Prefix,
        where: p.organization_id == ^prefix.organization_id and p.is_primary
      )
      |> Repo.update_all(set: [is_primary: false])

      prefix
      |> Ecto.Changeset.change(is_primary: true)
      |> Repo.update!()
    end)
  end

  @doc "Removes a GS1 company prefix from an organization."
  def delete_gs1_prefix(%OrganizationGs1Prefix{} = prefix), do: Repo.delete(prefix)

  @doc """
  Replaces the organization's GS1 company prefixes with those registered to
  its GS1 member account. GS1 is the source of truth: new prefixes are added,
  missing ones removed and all are marked verified. The current primary is
  kept while GS1 still lists it, otherwise GS1's first prefix takes over.
  Nothing changes when there is no API key, the call fails or GS1 returns no
  usable prefix. Returns `{:ok, count}`.
  """
  def sync_gs1_prefixes(%Organization{} = organization) do
    with api_key when is_binary(api_key) <- gs1_api_key(organization),
         {:ok, remote} <- MemberApi.get_company_prefixes(api_token: api_key),
         [_ | _] = prefixes <- usable_prefixes(organization, remote) do
      Repo.transaction(fn -> replace_gs1_prefixes(organization.id, prefixes) end)
    else
      nil -> {:error, :unconfigured}
      [] -> {:error, :no_prefixes}
      {:error, reason} -> {:error, reason}
    end
  end

  defp usable_prefixes(organization, remote) do
    remote
    |> Enum.map(&(&1 |> to_string() |> String.trim()))
    |> Enum.uniq()
    |> Enum.filter(fn prefix ->
      OrganizationGs1Prefix.changeset(%OrganizationGs1Prefix{}, %{
        organization_id: organization.id,
        prefix: prefix
      }).valid?
    end)
  end

  defp replace_gs1_prefixes(organization_id, [first | _] = prefixes) do
    Repo.one!(from o in Organization, where: o.id == ^organization_id, lock: "FOR UPDATE")

    Repo.delete_all(
      from p in OrganizationGs1Prefix,
        where: p.organization_id == ^organization_id and p.prefix not in ^prefixes
    )

    existing = Map.new(list_gs1_prefixes(organization_id), &{&1.prefix, &1})
    Enum.each(prefixes, &save_verified_prefix(organization_id, existing[&1], &1))

    if is_nil(primary_gs1_prefix(organization_id)) do
      OrganizationGs1Prefix
      |> Repo.get_by!(organization_id: organization_id, prefix: first)
      |> Ecto.Changeset.change(is_primary: true)
      |> Repo.update!()
    end

    length(prefixes)
  end

  defp save_verified_prefix(organization_id, nil, prefix) do
    %OrganizationGs1Prefix{}
    |> OrganizationGs1Prefix.changeset(%{organization_id: organization_id, prefix: prefix})
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second)
    )
    |> Repo.insert!()
  end

  defp save_verified_prefix(_organization_id, %{verification_status: :verified}, _prefix), do: :ok

  defp save_verified_prefix(_organization_id, existing, _prefix) do
    existing
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second)
    )
    |> Repo.update!()
  end

  @doc """
  Lists the GLNs registered to the organization's GS1 member account, as
  `{label, gln}` pairs ready for a combobox. Returns `[]` when the
  organization has no GS1 API key on file or the member API can't be
  reached — callers fall back to a free-text GLN field in that case.
  """
  def list_member_glns(%Organization{} = organization) do
    case gs1_api_key(organization) do
      nil ->
        []

      api_key ->
        case MemberApi.list_glns(api_token: api_key) do
          {:ok, glns} -> Enum.map(glns, &member_gln_option/1)
          {:error, _reason} -> []
        end
    end
  end

  def list_member_glns(organization_id) when is_integer(organization_id) do
    organization_id |> get_organization!() |> list_member_glns()
  end

  @doc """
  The raw GLN rows registered to the organization's own GS1 member account,
  sorted by description. Each row keeps the directory's own location fields
  (`address`, building, ward, region, country, latitude, longitude). `[]`
  when there's no API key or the member API can't be reached.
  """
  def list_member_gln_rows(%Organization{} = organization) do
    case fetch_member_gln_rows(organization) do
      {:ok, rows} -> rows
      {:error, _reason} -> []
    end
  end

  @doc "Fetches the member GLN directory, caching only successful responses briefly."
  def fetch_member_gln_rows(%Organization{} = organization, opts \\ []) do
    case gs1_api_key(organization) do
      nil ->
        {:ok, []}

      api_key ->
        RegistryCache.fetch(
          {:gs1_member_glns, organization.id},
          fn ->
            with {:ok, rows} <- MemberApi.list_glns(api_token: api_key) do
              {:ok,
               rows
               |> Enum.filter(&(is_map(&1) and not blank?(Map.get(&1, "gln"))))
               |> Enum.uniq_by(&Map.get(&1, "gln"))
               |> Enum.sort_by(&String.downcase(to_string(member_gln_description(&1))))}
            end
          end,
          &RegistryCache.default_cacheable?/1,
          ttl_ms: Keyword.get(opts, :ttl_ms, :timer.minutes(2))
        )
    end
  end

  @doc """
  The member-directory location for this exact GLN.

  Matches on the GLN digits, never on company name. `:not_found` when the
  organization has no GS1 API key or the directory has no row for that GLN.
  `:unavailable` when the directory cannot be reached — callers keep the
  last stored address and do not invent one.
  """
  def fetch_member_gln_location(%Organization{} = organization, gln) when is_binary(gln) do
    gln = String.trim(gln)

    if gln == "" do
      :not_found
    else
      fetch_member_gln_location_for_key(organization, gln)
    end
  end

  def fetch_member_gln_location(%Organization{}, _gln), do: :not_found

  defp fetch_member_gln_location_for_key(organization, gln) do
    case gs1_api_key(organization) do
      key when is_binary(key) ->
        case MemberApi.list_glns(api_token: key) do
          {:ok, rows} when is_list(rows) ->
            case find_gln_row(rows, gln) do
              nil -> search_member_gln(key, gln)
              row -> {:ok, GlnLocation.from_row(row)}
            end

          {:error, _reason} ->
            :unavailable
        end

      _missing ->
        :not_found
    end
  end

  defp search_member_gln(key, gln) do
    case MemberApi.search_glns(gln, api_token: key) do
      {:ok, rows} ->
        case find_gln_row(rows, gln) do
          nil -> :not_found
          row -> {:ok, GlnLocation.from_row(row)}
        end

      {:error, _reason} ->
        :unavailable
    end
  end

  defp find_gln_row(rows, gln) when is_list(rows) do
    Enum.find(rows, fn
      %{} = row -> GlnLocation.same_gln?(Map.get(row, "gln"), gln)
      _ -> false
    end)
  end

  defp find_gln_row(_rows, _gln), do: nil

  defp member_gln_option(row) do
    gln = Map.get(row, "gln")
    label = member_gln_description(row)
    {"#{label} — #{gln}", gln}
  end

  defp member_gln_description(row) do
    Enum.find_value(["description", "location", "address"], "", fn key ->
      value = Map.get(row, key, "")
      if blank?(value), do: nil, else: value
    end)
  end

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(value), do: value in [nil, false]

  @doc "Marks the organization's GLN as verified directly (skips Oban)."
  def mark_gln_verified(%Organization{} = organization) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    organization
    |> Ecto.Changeset.change(gln_verified_at: now)
    |> Repo.update()
  end

  @doc "Sets which services the organization pays for with tokens."
  def update_token_services(%Organization{} = organization, services) when is_list(services) do
    was_on? = Organization.track_and_trace?(organization)

    with {:ok, updated} <-
           organization
           |> Organization.token_services_changeset(%{token_services: services})
           |> Repo.update() do
      # Events held while Track & Trace was off go out once it is back on.
      if not was_on? and Organization.track_and_trace?(updated),
        do: ThamaniDawa.Epcis.SubmissionWorker.enqueue(updated.id)

      {:ok, updated}
    end
  end

  @doc "Whether this org's EPCIS events send automatically as they're enqueued, or wait for a manual trigger."
  def update_epcis_submission_mode(%Organization{} = organization, mode)
      when mode in ["automatic", "manual", :automatic, :manual] do
    organization
    |> Organization.epcis_submission_mode_changeset(%{epcis_submission_mode: mode})
    |> Repo.update()
    |> case do
      {:ok, %Organization{epcis_submission_mode: :automatic} = updated} ->
        ThamaniDawa.Epcis.SubmissionWorker.enqueue_now(updated.id)
        {:ok, updated}

      other ->
        other
    end
  end

  @doc "Whether manufacturer EPCIS events are reported as each step happens or when the batch is completed."
  def update_manufacturer_epcis_mode(%Organization{} = organization, mode)
      when mode in ["automatic", "manual", :automatic, :manual] do
    organization
    |> Organization.manufacturer_epcis_mode_changeset(%{manufacturer_epcis_mode: mode})
    |> Repo.update()
    |> case do
      {:ok, %Organization{manufacturer_epcis_mode: :automatic} = updated} ->
        ThamaniDawa.Manufacturing.release_open_batches(updated.id)
        {:ok, updated}

      other ->
        other
    end
  end

  @doc "Whether this organization's EPCIS events are sent as soon as they are recorded."
  def epcis_submission_automatic?(organization_id) when is_integer(organization_id) do
    Repo.exists?(
      from o in Organization,
        where: o.id == ^organization_id and o.epcis_submission_mode == :automatic
    )
  end

  @doc "Whether this organization reports manufacturer EPCIS events as each step happens."
  def manufacturer_epcis_automatic?(organization_id) when is_integer(organization_id) do
    Repo.exists?(
      from o in Organization,
        where: o.id == ^organization_id and o.manufacturer_epcis_mode == :automatic
    )
  end

  @doc """
  Sets (or, given `""`/`nil`, clears) this org's own PPB API key for one
  tier. There is no platform-wide fallback: a missing or refused key pauses
  sending for that tier until a working key is saved.
  """
  def set_epcis_api_key(%Organization{} = organization, tier, key)
      when tier in ["distributor", "facility", "manufacturer"] do
    organization
    |> Organization.epcis_api_key_changeset(tier, key)
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        if epcis_api_key_configured?(updated, tier) do
          {:ok, resume_epcis_tier(updated, tier)}
        else
          {:ok, updated}
        end

      error ->
        error
    end
  end

  @doc "Records an API-key problem that stops EPCIS sending for one tier."
  def pause_epcis_tier(%Organization{} = organization, tier, reason)
      when tier in ["distributor", "facility", "manufacturer"] do
    at = DateTime.utc_now() |> DateTime.truncate(:second)

    entry = %{
      "reason" => pause_reason(reason),
      "at" => DateTime.to_iso8601(at)
    }

    paused = (organization.epcis_paused || %{}) |> Map.put(tier, entry)

    organization
    |> Ecto.Changeset.change(epcis_paused: paused)
    |> Repo.update()
  end

  @doc "Whether EPCIS sending is paused for one tier."
  def epcis_tier_paused?(%Organization{} = organization, tier),
    do: Map.has_key?(organization.epcis_paused || %{}, tier)

  @doc "The stored pause entry for one tier, or `nil`."
  def epcis_pause(%Organization{} = organization, tier),
    do: Map.get(organization.epcis_paused || %{}, tier)

  @doc "Whether this org has its own PPB TNT API key saved for `tier` — nothing is sent without one."
  def epcis_api_key_configured?(%Organization{} = organization, tier) do
    key =
      case tier do
        "distributor" -> organization.epcis_distributor_api_key
        "manufacturer" -> organization.epcis_manufacturer_api_key
        _facility -> organization.epcis_facility_api_key
      end

    is_binary(key) and String.trim(key) != ""
  end

  defp resume_epcis_tier(organization, tier) do
    resumed =
      if epcis_tier_paused?(organization, tier) do
        paused = organization.epcis_paused |> Map.delete(tier)

        organization
        |> Ecto.Changeset.change(epcis_paused: paused)
        |> Repo.update!()
      else
        organization
      end

    ThamaniDawa.Epcis.SubmissionWorker.enqueue_now(organization.id)
    resumed
  end

  defp pause_reason(reason) when is_binary(reason), do: reason
  defp pause_reason(reason), do: inspect(reason)

  @doc "Clears an org's own PPB API key for one tier. EPCIS submissions pause until a new one is added."
  def clear_epcis_api_key(%Organization{} = organization, tier) do
    set_epcis_api_key(organization, tier, nil)
  end

  @doc """
  The organization's GS1 member API token, or `nil` when none is saved.
  Callers pass this when creating an SSCC or fetching case contents; `nil`
  means the call is refused with `{:error, :unconfigured}` — there is no
  platform-wide token to fall back to.
  """
  def gs1_api_key(%Organization{gs1_api_key: key}) when is_binary(key) and key != "", do: key
  def gs1_api_key(%Organization{}), do: nil

  def gs1_api_key(organization_id) when is_integer(organization_id) do
    case Repo.get(Organization, organization_id) do
      %Organization{} = organization -> gs1_api_key(organization)
      nil -> nil
    end
  end

  def gs1_api_key(_organization), do: nil

  @doc """
  The organization's live serialisation balance from GS1 Kenya. See
  `ThamaniDawa.GS1.MemberApi.serialisation_balance/1`.
  """
  def serialisation_balance(organization_id, opts \\ []) do
    MemberApi.serialisation_balance([api_token: gs1_api_key(organization_id)] ++ opts)
  end

  @doc """
  Sets (or, given `""`/`nil`, clears) this organization's GS1 member API token.
  Clearing falls back to the platform token for SSCC creation and fetching.
  """
  def set_gs1_api_key(%Organization{} = organization, key) do
    result =
      organization
      |> Organization.gs1_api_key_changeset(key)
      |> Repo.update()

    case result do
      {:ok, updated} ->
        invalidate_gs1_read_caches(updated.id)
        result

      {:error, _changeset} ->
        result
    end
  end

  @doc "Whether a GS1 Kenya member already has an organization here."
  def gs1_member_registered?(member_id) when is_binary(member_id),
    do: Repo.exists?(from o in Organization, where: o.gs1_member_id == ^member_id)

  def gs1_member_registered?(_), do: false

  @doc "The organization connected to a GS1 Kenya member, if any."
  def get_gs1_member_organization(member_id) when is_binary(member_id),
    do: Repo.get_by(Organization, gs1_member_id: member_id)

  def get_gs1_member_organization(_), do: nil

  @doc """
  Connects an admin's organization to their GS1 Kenya member account, replacing
  any key that was pasted in, and links the admin for future sign-ins.
  """
  def connect_gs1(%User{} = user, identity) do
    organization = Repo.get(Organization, user.organization_id || 0)

    cond do
      is_nil(organization) or :admin not in user.roles ->
        {:error, :unauthorized}

      is_nil(identity.api_key) or is_nil(identity.member_id) ->
        {:error, :no_api_key}

      organization.gs1_member_id not in [nil, identity.member_id] ->
        {:error, :different_member}

      true ->
        Repo.transaction(fn ->
          with {:ok, _user} <- Accounts.link_gs1_identity(user, identity),
               {:ok, organization} <- save_gs1_connection(organization, identity) do
            organization
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end)
    end
  end

  @doc """
  Keeps the key current when an admin signs in with GS1 Kenya. Organizations
  with no key are connected; a pasted key or another member is left alone.
  """
  def refresh_gs1_connection(%User{} = user, identity) do
    organization = Repo.get(Organization, user.organization_id || 0)

    cond do
      is_nil(organization) or :admin not in user.roles or is_nil(identity.api_key) ->
        :ok

      organization.gs1_member_id == identity.member_id or
          (is_nil(organization.gs1_member_id) and is_nil(gs1_api_key(organization))) ->
        save_gs1_connection(organization, identity)

        :ok

      true ->
        :ok
    end
  end

  defp save_gs1_connection(organization, identity) do
    organization
    |> Organization.gs1_connection_changeset(identity.member_id, identity.api_key)
    |> Repo.update()
    |> case do
      {:ok, updated} ->
        invalidate_gs1_read_caches(updated.id)
        sync_gs1_role(updated, identity)

      {:error, _changeset} ->
        {:error, :member_taken}
    end
  end

  @doc """
  Drops the cached GS1 serialisation balance so the next read calls GS1.
  Call this after the organization successfully issues serials or SSCCs.
  """
  def invalidate_serialisation_balance(organization_id) when is_integer(organization_id) do
    RegistryCache.delete({:gs1_serialisation_balance, organization_id})
    :ok
  end

  defp invalidate_gs1_read_caches(organization_id) do
    for key <- [
          {:gs1_products, organization_id},
          {:gs1_mobile_users, organization_id},
          {:gs1_member_glns, organization_id}
        ] do
      RegistryCache.delete(key)
    end

    invalidate_serialisation_balance(organization_id)
  end

  @doc "Dismisses the dashboard's 'Getting started' checklist for this organization."
  def dismiss_onboarding_checklist(%Organization{} = organization) do
    organization
    |> Organization.dismiss_onboarding_checklist_changeset()
    |> Repo.update()
  end

  @doc false
  def create_organization(attrs) do
    %Organization{}
    |> Organization.changeset(attrs)
    |> Repo.insert()
  end

  defp create_signup_organization(attrs) do
    %Organization{}
    |> Organization.signup_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Signs up a brand-new organization by creating the organization, selected
  first site, and first admin in one transaction. The site's GLN (there is
  only ever one site at this point) is also copied onto the organization
  itself, since org-level events with no site attached — such as org-portal
  receiving — fall back to the organization's own GLN. GS1 details fetched
  during signup (the member API key, company prefixes, and the chosen
  primary prefix) are persisted in the same transaction. Verification of
  the GLN(s) is enqueued as a background job and never blocks or fails the
  account itself.

  With `gs1_identity:` the admin registers with GS1 Kenya: the organization is
  connected to that member and the admin signs in with GS1, without a password.
  """
  def signup(org_attrs, site_attrs, admin_attrs, opts \\ []) do
    sector =
      (opts[:gs1_identity] && Map.get(opts[:gs1_identity], :sector)) ||
        get_in(opts, [:gs1, :sector])

    {org_attrs, site_attrs} =
      case gs1_operating_model(sector) do
        nil ->
          {org_attrs, site_attrs}

        model ->
          activity = if model == :manufacturer, do: "manufacturing", else: "distribution"

          {Map.put(org_attrs, "operating_models", [to_string(model)]),
           Map.put(site_attrs, "activities", [activity])}
      end

    Repo.transaction(fn ->
      with {:ok, organization} <- create_signup_organization(org_attrs),
           {:ok, organization} <- persist_gs1_details(organization, Keyword.get(opts, :gs1)),
           {:ok, site} <-
             Sites.create_default_site(organization.id, site_attrs, licences: :optional),
           {:ok, organization} <- copy_site_gln(organization, site),
           {:ok, organization} <- maybe_connect_gs1(organization, opts[:gs1_identity]),
           {:ok, user} <- register_admin(organization, admin_attrs, opts[:gs1_identity]) do
        enqueue_verifications(organization, site)

        %{organization: organization, site: site, user: user}
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp maybe_connect_gs1(organization, nil), do: {:ok, organization}
  defp maybe_connect_gs1(organization, identity), do: save_gs1_connection(organization, identity)

  defp register_admin(organization, attrs, nil),
    do: Accounts.register_user(organization.id, attrs, organization.operating_models)

  defp register_admin(organization, attrs, identity),
    do:
      Accounts.register_gs1_user(
        organization.id,
        attrs,
        organization.operating_models,
        identity
      )

  defp persist_gs1_details(organization, nil), do: {:ok, organization}

  defp persist_gs1_details(organization, %{} = gs1) do
    api_key = Map.get(gs1, :api_key) || Map.get(gs1, "api_key")
    prefixes = Map.get(gs1, :prefixes) || Map.get(gs1, "prefixes") || []
    primary_prefix = Map.get(gs1, :primary_prefix) || Map.get(gs1, "primary_prefix")

    with {:ok, organization} <- maybe_set_gs1_api_key(organization, api_key),
         {:ok, added} <- add_gs1_prefixes(organization, prefixes) do
      promote_primary_prefix(organization, added, primary_prefix)
    end
  end

  defp maybe_set_gs1_api_key(organization, key) when key in [nil, ""], do: {:ok, organization}
  defp maybe_set_gs1_api_key(organization, key), do: set_gs1_api_key(organization, key)

  defp add_gs1_prefixes(organization, prefixes) do
    prefixes
    |> Enum.map(&(&1 |> to_string() |> String.trim()))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, []}, fn prefix, {:ok, added} ->
      case add_gs1_prefix(organization, %{prefix: prefix}) do
        {:ok, record} -> {:cont, {:ok, [{prefix, record} | added]}}
        {:error, changeset} -> {:halt, {:error, changeset}}
      end
    end)
    |> case do
      {:ok, added} -> {:ok, Enum.reverse(added)}
      error -> error
    end
  end

  defp promote_primary_prefix(organization, _added, nil), do: {:ok, organization}

  defp promote_primary_prefix(organization, added, primary_prefix) do
    case Enum.find(added, fn {prefix, _record} -> prefix == to_string(primary_prefix) end) do
      nil ->
        {:ok, organization}

      {_prefix, %{is_primary: true}} ->
        {:ok, organization}

      {_prefix, record} ->
        case set_primary_gs1_prefix(record) do
          {:ok, _promoted} -> {:ok, organization}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp copy_site_gln(organization, %{gln: gln}) when gln not in [nil, ""] do
    organization
    |> Ecto.Changeset.change(gln: gln)
    |> Repo.update()
  end

  defp copy_site_gln(organization, _site), do: {:ok, organization}

  defp enqueue_verifications(organization, site) do
    if site.gln not in [nil, ""] do
      Oban.insert(GlnVerificationWorker.new(%{record: "site", id: site.id}))
    end

    if organization.gln not in [nil, ""] do
      Oban.insert(GlnVerificationWorker.new(%{record: "organization", id: organization.id}))
    end

    if Site.ppb_ftype(site) && site.ppb_facility_name not in [nil, ""] &&
         site.license_number not in [nil, ""] do
      Oban.insert(PpbVerificationWorker.new(%{site_id: site.id}))
    end

    if Site.kmlttb_required?(site) && site.kmlttb_facility_name not in [nil, ""] &&
         site.kmlttb_license_number not in [nil, ""] do
      Oban.insert(KmlttbVerificationWorker.new(%{site_id: site.id}))
    end
  end

  @doc "Backward-compatible signup with a first site derived from operating models."
  def signup(org_attrs, admin_attrs) do
    signup(org_attrs, default_site_attrs(org_attrs), admin_attrs)
  end

  defp default_site_attrs(org_attrs) do
    models = Map.get(org_attrs, "operating_models", Map.get(org_attrs, :operating_models, []))

    %{
      "name" => get_attr(org_attrs, :name),
      "activities" => default_site_activities(models),
      "ppb_facility_name" => get_attr(org_attrs, :ppb_facility_name),
      "license_number" => get_attr(org_attrs, :license_number),
      "kmlttb_facility_name" => get_attr(org_attrs, :kmlttb_facility_name),
      "kmlttb_license_number" => get_attr(org_attrs, :kmlttb_license_number)
    }
  end

  defp get_attr(attrs, key), do: Map.get(attrs, Atom.to_string(key), Map.get(attrs, key))

  defp default_site_activities(models) do
    activities =
      models
      |> Enum.map(&to_string/1)
      |> Enum.flat_map(fn
        "pharmacy" -> ["pharmacy"]
        "laboratory" -> ["laboratory"]
        "distributor" -> ["distribution"]
        "manufacturer" -> ["manufacturing"]
        _ -> []
      end)

    cond do
      "manufacturing" in activities -> ["manufacturing"]
      activities == [] -> ["pharmacy"]
      true -> activities
    end
  end

  defp keys_ready?(%Organization{} = organization) do
    Enum.all?(relevant_epcis_tiers(organization), &epcis_key_set?(organization, &1))
  end

  defp relevant_epcis_tiers(%Organization{operating_models: models}) do
    models = models || []

    [
      :distributor in models && "distributor",
      :manufacturer in models && "manufacturer",
      Enum.any?(models, &(&1 in [:pharmacy, :laboratory])) && "facility"
    ]
    |> Enum.filter(& &1)
  end

  defp epcis_key_set?(organization, "distributor"),
    do: present?(organization.epcis_distributor_api_key_last4)

  defp epcis_key_set?(organization, "manufacturer"),
    do: present?(organization.epcis_manufacturer_api_key_last4)

  defp epcis_key_set?(organization, "facility"),
    do: present?(organization.epcis_facility_api_key_last4)

  defp present?(value), do: value not in [nil, ""]
end
