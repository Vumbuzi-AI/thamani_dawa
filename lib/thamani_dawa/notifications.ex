defmodule ThamaniDawa.Notifications do
  @moduledoc "Email notification rules an organization admin sets up for manufacturing and distribution steps."

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing.Product

  alias ThamaniDawa.Notifications.{
    Content,
    Delivery,
    Email,
    EventWorker,
    Rule,
    SendWorker,
    Wording
  }

  alias ThamaniDawa.Notifications.File, as: NotificationFile
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  require Logger

  @capability :org_settings
  @link_days 14
  @grouped ~w(shipper_packed pallet_built)

  def list_rules(organization_id, portal \\ :manufacturer) do
    triggers = triggers(portal)

    Repo.all(
      from r in Rule,
        where: r.organization_id == ^organization_id and r.trigger in ^triggers,
        order_by: [desc: r.inserted_at, desc: r.id]
    )
  end

  def get_rule!(organization_id, id, portal \\ nil) do
    query = from r in Rule, where: r.organization_id == ^organization_id and r.id == ^id
    query = if portal, do: where(query, [r], r.trigger in ^triggers(portal)), else: query
    Repo.one!(query)
  end

  def change_rule(%Rule{} = rule, attrs \\ %{}), do: Rule.draft_changeset(rule, attrs)

  def create_draft(%Scope{} = scope, attrs) do
    with :ok <- Authorization.authorize(scope, @capability) do
      organization_id = scope.organization_id

      %Rule{organization_id: organization_id, created_by_id: user_id(scope)}
      |> Rule.draft_changeset(attrs)
      |> Ecto.Changeset.put_change(:updated_by_id, user_id(scope))
      |> scope_products(organization_id)
      |> Repo.audited_insert()
    end
  end

  def update_draft(%Scope{} = scope, %Rule{} = rule, attrs) do
    with :ok <- authorize_rule(scope, rule) do
      rule
      |> Rule.draft_changeset(attrs)
      |> Ecto.Changeset.put_change(:updated_by_id, user_id(scope))
      |> scope_products(rule.organization_id)
      |> Repo.audited_update()
    end
  end

  def activate_rule(%Scope{} = scope, %Rule{} = rule, attrs \\ %{}) do
    with :ok <- authorize_rule(scope, rule) do
      rule
      |> Rule.draft_changeset(attrs)
      |> Ecto.Changeset.put_change(:updated_by_id, user_id(scope))
      |> scope_products(rule.organization_id)
      |> Rule.activate()
      |> Repo.audited_update()
    end
  end

  def pause_rule(%Scope{} = scope, %Rule{status: "active"} = rule) do
    with :ok <- authorize_rule(scope, rule) do
      rule |> Rule.status_changeset("paused") |> Repo.audited_update()
    end
  end

  def pause_rule(_scope, %Rule{}), do: {:error, :not_active}

  def resume_rule(%Scope{} = scope, %Rule{status: "paused"} = rule),
    do: activate_rule(scope, rule)

  def resume_rule(_scope, %Rule{}), do: {:error, :not_paused}

  def delete_rule(%Scope{} = scope, %Rule{} = rule) do
    with :ok <- authorize_rule(scope, rule) do
      Repo.audited_delete(rule)
    end
  end

  @templates [
    %{
      id: "partner_serials",
      title: "Send serial numbers to a partner",
      body: "When serials are created, email the list to a partner.",
      icon: "qr-code",
      attrs: %{trigger: "serials_created", attach_csv: true}
    },
    %{
      id: "partner_dispatch",
      title: "Send dispatch details to a partner",
      body: "When a shipment leaves, email what was in it.",
      icon: "truck",
      attrs: %{trigger: "dispatched", attach_csv: true}
    },
    %{
      id: "damaged_team",
      title: "Alert your team about damaged packs",
      body: "When packs are removed as damaged, email the list.",
      icon: "warning",
      attrs: %{trigger: "damaged", attach_csv: true}
    }
  ]

  @distributor_templates [
    %{
      id: "received_team",
      title: "Tell your team when stock arrives",
      body: "When stock is received, email the products and quantities.",
      icon: "download-simple",
      attrs: %{trigger: "stock_received", attach_csv: true}
    },
    %{
      id: "distributor_dispatch",
      title: "Send dispatch details to a partner",
      body: "When a shipment leaves, email its contents and serial numbers.",
      icon: "truck",
      attrs: %{trigger: "shipment_dispatched", attach_csv: true}
    }
  ]

  def templates(portal \\ :manufacturer)
  def templates(:distributor), do: @distributor_templates
  def templates(:manufacturer), do: @templates

  def triggers(:distributor), do: ~w(stock_received shipment_dispatched)

  def triggers(:manufacturer),
    do: ~w(serials_created shipper_packed pallet_built dispatched damaged)

  def default_trigger(:distributor), do: "stock_received"
  def default_trigger(:manufacturer), do: "serials_created"

  defp product_source(:distributor), do: ThamaniDawa.Products.Product
  defp product_source(:manufacturer), do: Product

  defp rule_portal(rule),
    do: if(rule.trigger in triggers(:distributor), do: :distributor, else: :manufacturer)

  def create_from_template(%Scope{} = scope, id, portal \\ :manufacturer) do
    case Enum.find(templates(portal), &(&1.id == id)) do
      nil -> create_draft(scope, %{trigger: default_trigger(portal)})
      template -> create_draft(scope, template.attrs)
    end
  end

  @doc "Plain-language description of when a rule sends."
  def when_text(%Rule{trigger: "stock_received"}), do: "Stock is received"
  def when_text(%Rule{trigger: "shipment_dispatched"}), do: "A shipment is dispatched"

  def when_text(%Rule{trigger: "serials_created"}), do: "Serials are created"

  def when_text(%Rule{trigger: "shipper_packed", grouping: "together"}),
    do: "A shipment leaves (all its shippers)"

  def when_text(%Rule{trigger: "shipper_packed"}), do: "Each shipper is packed"

  def when_text(%Rule{trigger: "pallet_built", grouping: "together"}),
    do: "A shipment leaves (all its pallets)"

  def when_text(%Rule{trigger: "pallet_built"}), do: "Each pallet is built"
  def when_text(%Rule{trigger: "dispatched"}), do: "A shipment is dispatched"
  def when_text(%Rule{trigger: "damaged"}), do: "Packs are removed as damaged"
  def when_text(_), do: "Not chosen yet"

  def get_delivery!(organization_id, id, portal \\ nil) do
    query = from d in Delivery, where: d.organization_id == ^organization_id and d.id == ^id
    query = if portal, do: where(query, [d], d.trigger in ^triggers(portal)), else: query
    Repo.one!(query)
  end

  @doc "Sends a failed or cancelled email again with a fresh download link."
  def resend(%Scope{} = scope, %Delivery{} = delivery) do
    with :ok <- authorize_delivery(scope, delivery) do
      token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
      now = DateTime.utc_now(:second)

      Repo.transaction(fn ->
        Repo.update_all(from(d in Delivery, where: d.id == ^delivery.id),
          set: [
            status: "queued",
            error: nil,
            token_hash: hash(token),
            link_expires_at: DateTime.add(now, @link_days, :day),
            link_revoked_at: nil,
            updated_at: now
          ]
        )

        Authorization.audit_action(
          scope,
          "resend_notification",
          "notification_deliveries",
          delivery.id,
          %{"status" => delivery.status},
          %{"status" => "queued"}
        )

        Oban.insert!(SendWorker.new(%{"delivery_id" => delivery.id, "token" => token}))
        delivery.id
      end)
    end
  end

  defp authorize_delivery(%Scope{organization_id: org_id} = scope, %Delivery{
         organization_id: org_id
       }),
       do: Authorization.authorize(scope, @capability)

  defp authorize_delivery(_scope, _delivery), do: {:error, :forbidden}

  @doc "Sample values for the setup preview, taken from one of the organization's products."
  def preview_sample(organization_id, %Rule{} = rule) do
    product_id = List.first(rule.product_ids)

    product =
      organization_id
      |> list_products(rule_portal(rule))
      |> Enum.find(fn product -> is_nil(product_id) or product.id == product_id end)
      |> Kernel.||(%{name: "Paracetamol 500mg", gtin: "06164005056494"})

    %{
      product: product.name,
      gtin: product.gtin,
      batch: "B7891738",
      quantity: 48_000,
      production: Date.add(Date.utc_today(), -30),
      expiry: Date.add(Date.utc_today(), 700)
    }
  end

  def organization_name(organization_id) do
    Repo.one(from o in Organization, where: o.id == ^organization_id, select: o.name)
  end

  def list_products(organization_id, portal \\ :manufacturer)

  def list_products(organization_id, :distributor) do
    Repo.all(
      from p in ThamaniDawa.Products.Product,
        where: p.organization_id == ^organization_id,
        order_by: p.generic_name,
        select: %{id: p.id, name: coalesce(p.brand_name, p.generic_name), gtin: p.gtin}
    )
  end

  def list_products(organization_id, :manufacturer) do
    Repo.all(
      from p in Product,
        where: p.organization_id == ^organization_id,
        order_by: p.name,
        select: %{id: p.id, name: p.name, gtin: p.gtin}
    )
  end

  @doc "Active rules for a step that cover the given product."
  def matching_rules(organization_id, trigger, product_id) do
    Repo.all(
      from r in Rule,
        where:
          r.organization_id == ^organization_id and r.trigger == ^trigger and
            r.status == "active" and
            (r.all_products or ^product_id in r.product_ids)
    )
  end

  def list_deliveries(organization_id, limit \\ 100, portal \\ :manufacturer) do
    triggers = triggers(portal)

    Repo.all(
      from d in Delivery,
        where: d.organization_id == ^organization_id and d.trigger in ^triggers,
        order_by: [desc: d.inserted_at, desc: d.id],
        limit: ^limit,
        preload: [:rule]
    )
  end

  @doc """
  Queues a notification job for an operations event. Call inside the
  transaction that records the event so the job only exists if it commits.
  Never fails the caller.
  """
  def event(organization_id, trigger, ref) when is_map(ref) do
    if rules_listening?(organization_id, trigger) do
      %{
        "organization_id" => organization_id,
        "trigger" => trigger,
        "ref" => ref,
        "key" => event_key(trigger, ref)
      }
      |> EventWorker.new()
      |> Oban.insert()
    end

    :ok
  rescue
    error ->
      Logger.warning("Notification event #{trigger} not queued: #{inspect(error)}")
      :ok
  end

  defp rules_listening?(organization_id, trigger) do
    Repo.exists?(listening_rules(organization_id, trigger))
  end

  defp listening_rules(organization_id, "dispatched") do
    from r in Rule,
      where:
        r.organization_id == ^organization_id and r.status == "active" and
          (r.trigger == "dispatched" or (r.trigger in @grouped and r.grouping == "together"))
  end

  defp listening_rules(organization_id, trigger) do
    from r in Rule,
      where:
        r.organization_id == ^organization_id and r.status == "active" and r.trigger == ^trigger and
          (r.grouping != "together" or is_nil(r.grouping))
  end

  defp event_key(trigger, ref) do
    ref
    |> Enum.sort()
    |> Enum.map_join(",", fn {k, v} -> "#{k}=#{v}" end)
    |> then(&"#{trigger}:#{&1}")
  end

  @doc false
  def handle_event(organization_id, trigger, ref, key) do
    rules = Repo.all(listening_rules(organization_id, trigger))
    lines = if rules == [], do: [], else: Content.lines(organization_id, trigger, ref)
    shipment = Content.shipment(organization_id, ref)

    for rule <- rules,
        rule_lines = for_rule(rule, lines),
        rule_lines != [] do
      create_delivery(rule, trigger, ref, key, rule_lines, shipment)
    end

    :ok
  end

  defp for_rule(%Rule{all_products: true}, lines), do: lines
  defp for_rule(%Rule{product_ids: ids}, lines), do: Enum.filter(lines, &(&1.product_id in ids))

  defp create_delivery(rule, trigger, ref, key, lines, shipment) do
    summary = Content.summary(lines)
    ctx = Email.subject_context(summary, shipment)
    token = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    now = DateTime.utc_now(:second)

    Repo.transaction(fn ->
      {count, inserted} =
        Repo.insert_all(
          Delivery,
          [
            %{
              organization_id: rule.organization_id,
              rule_id: rule.id,
              trigger: trigger,
              event_key: key,
              event_ref: Map.put(ref, "summary", Enum.map(summary, &dump_line/1)),
              recipients: rule.recipients,
              subject: Wording.subject(rule.trigger, rule.grouping, ctx),
              status: "queued",
              token_hash: hash(token),
              link_expires_at: DateTime.add(now, @link_days, :day),
              inserted_at: now,
              updated_at: now
            }
          ],
          on_conflict: :nothing,
          conflict_target: [:rule_id, :event_key],
          returning: [:id]
        )

      if count == 1 do
        [%{id: id}] = inserted
        slug = slug(shipment, summary)

        files =
          for {name, type, body} <- Content.files(rule, lines, %{slug: slug}) do
            %{
              delivery_id: id,
              name: name,
              content_type: type,
              body: body,
              byte_size: byte_size(body),
              inserted_at: now
            }
          end

        if files != [], do: Repo.insert_all(NotificationFile, files)
        {:ok, _} = Oban.insert(SendWorker.new(%{"delivery_id" => id, "token" => token}))
      end
    end)
  end

  defp slug(%{reference: ref}, _) when is_binary(ref) and ref != "", do: safe_name(ref)
  defp slug(_, [%{batch: batch} | _]) when is_binary(batch), do: safe_name(batch)
  defp slug(_, _), do: "list"

  defp safe_name(s), do: String.replace(s, ~r/[^A-Za-z0-9_-]+/, "-")

  defp dump_line(l) do
    l
    |> Map.update!(:expiry, &(&1 && Date.to_iso8601(&1)))
    |> Map.update(:production, nil, &(&1 && Date.to_iso8601(&1)))
  end

  defp load_line(l) do
    %{
      product: l["product"],
      gtin: l["gtin"],
      batch: l["batch"],
      quantity: l["quantity"],
      production: l["production"] && Date.from_iso8601!(l["production"]),
      expiry: l["expiry"] && Date.from_iso8601!(l["expiry"])
    }
  end

  @doc false
  def send_delivery(id, token, last_attempt?) do
    delivery = Delivery |> Repo.get(id) |> Repo.preload([:rule, :files])

    cond do
      is_nil(delivery) or delivery.status in ["sent", "cancelled"] ->
        :ok

      is_nil(delivery.rule) or delivery.rule.status != "active" ->
        mark(delivery, %{status: "cancelled", error: "The rule was turned off before sending."})
        :ok

      true ->
        do_send(delivery, token, last_attempt?)
    end
  end

  defp do_send(delivery, token, last_attempt?) do
    rule = delivery.rule
    delivery = %{delivery | recipients: rule.recipients}

    org_name =
      Repo.one(from o in Organization, where: o.id == ^delivery.organization_id, select: o.name)

    summary = Enum.map(delivery.event_ref["summary"] || [], &load_line/1)
    shipment = Content.shipment(delivery.organization_id, delivery.event_ref)

    files =
      Enum.map(delivery.files, fn f -> %{name: f.name, url: file_url(token, f.id)} end)

    email = Email.build(delivery, rule, org_name, summary, shipment, files)

    case ThamaniDawa.Mailer.deliver(email) do
      {:ok, _} ->
        mark(delivery, %{
          status: "sent",
          sent_at: DateTime.utc_now(:second),
          recipients: rule.recipients,
          error: nil,
          attempts: delivery.attempts + 1
        })

        :ok

      {:error, reason} ->
        status = if last_attempt?, do: "failed", else: "queued"

        mark(delivery, %{
          status: status,
          error: inspect(reason),
          attempts: delivery.attempts + 1
        })

        {:error, reason}
    end
  end

  defp mark(delivery, attrs) do
    Repo.update_all(from(d in Delivery, where: d.id == ^delivery.id),
      set: Keyword.new(Map.put(attrs, :updated_at, DateTime.utc_now(:second)))
    )
  end

  defp file_url(token, file_id) do
    ThamaniDawaWeb.Hosts.url(:app, "/n/#{token}/#{file_id}")
  end

  @doc "Finds a file behind a download link that is still valid."
  def fetch_file(token, file_id) when is_binary(token) do
    now = DateTime.utc_now(:second)

    with {id, ""} <- Integer.parse(to_string(file_id)),
         %NotificationFile{} = file <-
           from(f in NotificationFile,
             join: d in Delivery,
             on: d.id == f.delivery_id,
             where: f.id == ^id and d.token_hash == ^hash(token),
             select: {f, d}
           )
           |> Repo.one()
           |> check_link(now) do
      Repo.update_all(from(f in NotificationFile, where: f.id == ^file.id),
        set: [downloaded_at: now]
      )

      {:ok, file}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp check_link(nil, _now), do: {:error, :not_found}
  defp check_link({_f, %Delivery{link_revoked_at: %DateTime{}}}, _now), do: {:error, :expired}

  defp check_link({f, %Delivery{link_expires_at: expires}}, now) do
    if DateTime.compare(now, expires) == :lt, do: f, else: {:error, :expired}
  end

  defp hash(token), do: :crypto.hash(:sha256, token)

  defp authorize_rule(%Scope{organization_id: org_id} = scope, %Rule{organization_id: org_id}),
    do: Authorization.authorize(scope, @capability)

  defp authorize_rule(_scope, _rule), do: {:error, :forbidden}

  defp scope_products(changeset, organization_id) do
    case Ecto.Changeset.fetch_change(changeset, :product_ids) do
      {:ok, ids} when ids != [] ->
        owned =
          Repo.all(
            from p in product_source(rule_portal(Ecto.Changeset.apply_changes(changeset))),
              where: p.organization_id == ^organization_id and p.id in ^ids,
              select: p.id
          )

        Ecto.Changeset.put_change(changeset, :product_ids, Enum.filter(ids, &(&1 in owned)))

      _ ->
        changeset
    end
  end

  defp user_id(%Scope{user: %{id: id}}), do: id
  defp user_id(_), do: nil
end
