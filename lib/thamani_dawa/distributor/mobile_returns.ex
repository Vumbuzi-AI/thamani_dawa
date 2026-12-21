defmodule ThamaniDawa.Distributor.MobileReturns do
  @moduledoc "Site-scoped customer-return workflow for distributor mobile operators."

  import Ecto.Query

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.CustomerReturns.{CustomerReturn, CustomerReturnItem}
  alias ThamaniDawa.Customers.Customer
  alias ThamaniDawa.Distributor.{MobileUser, Shipment, ShipmentItem}
  alias ThamaniDawa.Products.Product
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def list(%MobileUser{} = user) do
    with :ok <- Authorization.authorize_packer(user, :dist_returns),
         {:ok, site} <- site(user) do
      {:ok,
       from(r in CustomerReturn,
         where: r.organization_id == ^user.organization_id and r.site_id == ^site.id,
         order_by: [desc: r.inserted_at, desc: r.id]
       )
       |> Repo.all()
       |> Enum.map(&json/1)}
    end
  end

  def detail(%MobileUser{} = user, id) do
    with :ok <- Authorization.authorize_packer(user, :dist_returns),
         {:ok, site} <- site(user),
         %CustomerReturn{} = result <- find(user, site, id) do
      {:ok, json(Repo.preload(result, [:customer, :attachments, items: :product]))}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  def create(%MobileUser{} = user, attrs) when is_map(attrs) do
    with :ok <- Authorization.authorize_packer(user, :dist_returns),
         {:ok, site} <- site(user),
         :ok <- requested_site(attrs, site.id),
         {:ok, customer} <- customer(user, site, attrs),
         {:ok, shipment} <- shipment(user, site, attrs),
         {:ok, key} <- request_key(attrs) do
      Repo.with_audit_actor(user, fn ->
        create_attrs =
          attrs
          |> Map.take(["reason", "notes", "document_reference"])
          |> Map.merge(%{
            "site_id" => site.id,
            "customer_id" => customer.id,
            "shipment_id" => shipment && shipment.id
          })

        fingerprint =
          :sha256
          |> :crypto.hash(:erlang.term_to_binary(create_attrs))
          |> Base.encode16(case: :lower)

        Repo.transaction(fn ->
          advisory_key = "customer-return-create:#{user.organization_id}:#{key}"
          Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [advisory_key])

          case Repo.get_by(CustomerReturn,
                 organization_id: user.organization_id,
                 mobile_request_key: key
               ) do
            %CustomerReturn{} = prior ->
              if prior.mobile_request_fingerprint == fingerprint and
                   prior.created_by_mobile_user_id == user.id,
                 do: prior,
                 else: Repo.rollback(:idempotency_conflict)

            nil ->
              %CustomerReturn{}
              |> CustomerReturn.changeset(
                Map.put(create_attrs, "organization_id", user.organization_id)
              )
              |> Ecto.Changeset.change(
                mobile_request_key: key,
                mobile_request_fingerprint: fingerprint,
                created_by_mobile_user_id: user.id
              )
              |> case do
                %{valid?: true} = changeset -> Repo.audited_insert!(changeset)
                changeset -> Repo.rollback(changeset)
              end
          end
        end)
        |> result_json()
      end)
    end
  end

  def add_item(%MobileUser{} = user, id, attrs) when is_map(attrs) do
    mutate(user, id, fn result ->
      with :ok <- require_status(result, :draft),
           {:ok, item_attrs} <- item_attrs(user, result, attrs),
           :ok <- unique_item(result, item_attrs) do
        CustomerReturns.add_item(result, item_attrs)
      end
    end)
  end

  def remove_item(%MobileUser{} = user, id, item_id) do
    mutate(user, id, fn result ->
      with :ok <- require_status(result, :draft),
           %CustomerReturnItem{} = item <-
             Repo.get_by(CustomerReturnItem,
               id: to_id(item_id),
               customer_return_id: result.id,
               organization_id: user.organization_id
             ) do
        CustomerReturns.remove_item(item)
      else
        nil -> {:error, :not_found}
        error -> error
      end
    end)
  end

  def receive(%MobileUser{} = user, id) do
    mutate(user, id, fn result ->
      case result.status do
        :draft ->
          with {:ok, received} <- CustomerReturns.mark_received(result, nil) do
            received
            |> Ecto.Changeset.change(received_by_mobile_user_id: user.id)
            |> Repo.audited_update()
          end

        :received ->
          {:ok, result}

        _ ->
          {:error, :not_draft}
      end
    end)
  end

  def condition(%MobileUser{} = user, id, item_id, value) do
    mutate(user, id, fn result ->
      with :ok <- require_status(result, :received),
           %CustomerReturnItem{} = item <-
             Repo.get_by(CustomerReturnItem,
               id: to_id(item_id),
               customer_return_id: result.id,
               organization_id: user.organization_id
             ),
           :ok <- valid_condition(value),
           {:ok, _} <- CustomerReturns.set_item_condition(item, value) do
        {:ok, result}
      else
        nil -> {:error, :not_found}
        error -> error
      end
    end)
  end

  def inspect_return(%MobileUser{} = user, id) do
    mutate(user, id, fn result ->
      case result.status do
        :received ->
          with {:ok, inspected} <- CustomerReturns.mark_inspected(result) do
            inspected
            |> Ecto.Changeset.change(inspected_by_mobile_user_id: user.id)
            |> Repo.audited_update()
          end

        :inspected ->
          {:ok, result}

        _ ->
          {:error, :not_received}
      end
    end)
  end

  def complete(%MobileUser{} = user, id) do
    mutate(user, id, fn result ->
      case result.status do
        :inspected ->
          with :ok <- ensure_custody(user, result),
               {:ok, _completed} <-
                 CustomerReturns.complete_return(user.organization_id, result.id, nil) do
            CustomerReturn
            |> Repo.get!(result.id)
            |> Ecto.Changeset.change(completed_by_mobile_user_id: user.id)
            |> Repo.audited_update()
          end

        :completed ->
          {:ok, result}

        _ ->
          {:error, :not_inspected}
      end
    end)
  end

  defp mutate(user, id, fun) do
    with :ok <- Authorization.authorize_packer(user, :dist_returns),
         {:ok, site} <- site(user) do
      Repo.with_audit_actor(user, fn ->
        Repo.transaction(fn ->
          result =
            Repo.one(
              from r in CustomerReturn,
                where:
                  r.id == ^to_id(id) and r.organization_id == ^user.organization_id and
                    r.site_id == ^site.id,
                lock: "FOR UPDATE"
            ) || Repo.rollback(:not_found)

          case fun.(result) do
            {:ok, _} ->
              CustomerReturn
              |> Repo.get!(result.id)
              |> Repo.preload([:customer, :attachments, items: :product])

            {:error, reason} ->
              Repo.rollback(reason)
          end
        end)
        |> result_json()
      end)
    end
  end

  defp result_json({:ok, result}), do: {:ok, json(result)}
  defp result_json(error), do: error

  defp json(return) do
    %{
      id: return.id,
      site_id: return.site_id,
      customer_id: return.customer_id,
      shipment_id: return.shipment_id,
      status: return.status,
      reason: return.reason,
      notes: return.notes,
      created_by_mobile_user_id: return.created_by_mobile_user_id,
      received_by_mobile_user_id: return.received_by_mobile_user_id,
      inspected_by_mobile_user_id: return.inspected_by_mobile_user_id,
      completed_by_mobile_user_id: return.completed_by_mobile_user_id,
      items: loaded_items(return)
    }
  end

  defp loaded_items(%{items: %Ecto.Association.NotLoaded{}}), do: []

  defp loaded_items(%{items: items}) do
    Enum.map(items, fn item ->
      %{
        id: item.id,
        product_id: item.product_id,
        quantity: item.quantity,
        batch_no: item.batch_no,
        expiry_date: item.expiry_date,
        serial: item.serial,
        shipment_item_id: item.shipment_item_id,
        condition: item.condition,
        batch_id: item.batch_id
      }
    end)
  end

  defp find(user, site, id),
    do:
      Repo.get_by(CustomerReturn,
        id: to_id(id),
        organization_id: user.organization_id,
        site_id: site.id
      )

  defp site(%MobileUser{site_id: id, organization_id: org}) when is_integer(id) do
    case Repo.get_by(Site, id: id, organization_id: org, is_active: true) do
      %Site{} = site -> {:ok, site}
      nil -> {:error, :site_required}
    end
  end

  defp site(_), do: {:error, :site_required}

  defp requested_site(%{"site_id" => id}, actual) do
    if to_id(id) == actual, do: :ok, else: {:error, :not_assigned}
  end

  defp requested_site(_, _), do: :ok

  defp customer(user, site, attrs) do
    case Repo.get_by(Customer,
           id: to_id(attrs["customer_id"]),
           organization_id: user.organization_id
         ) do
      %Customer{site_id: id} = customer when id in [nil, site.id] -> {:ok, customer}
      _ -> {:error, :not_found}
    end
  end

  defp shipment(_user, _site, %{"shipment_id" => nil}), do: {:ok, nil}
  defp shipment(_user, _site, attrs) when not is_map_key(attrs, "shipment_id"), do: {:ok, nil}

  defp shipment(user, site, attrs) do
    case Repo.get_by(Shipment,
           id: to_id(attrs["shipment_id"]),
           organization_id: user.organization_id,
           origin_site_id: site.id
         ) do
      %Shipment{status: "approved"} = shipment -> {:ok, shipment}
      _ -> {:error, :not_found}
    end
  end

  defp item_attrs(user, result, %{"shipment_item_id" => id}) do
    with true <- not is_nil(result.shipment_id),
         %ShipmentItem{} = line <-
           Repo.get_by(ShipmentItem,
             id: to_id(id),
             shipment_id: result.shipment_id,
             organization_id: user.organization_id
           ),
         :ok <- unit_custody(user, result, line.product_id, line.serial) do
      {:ok,
       %{
         "product_id" => line.product_id,
         "quantity" => 1,
         "batch_no" => line.batch,
         "expiry_date" => line.expiry_date,
         "serial" => line.serial,
         "shipment_item_id" => line.id,
         "matched" => true
       }}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_found}
    end
  end

  defp item_attrs(user, result, %{"gtin" => gtin, "serial" => serial} = attrs)
       when is_binary(gtin) and is_binary(serial) do
    with true <- not is_nil(result.shipment_id),
         %ShipmentItem{} = line <-
           Repo.one(
             from i in ShipmentItem,
               where:
                 i.organization_id == ^user.organization_id and
                   i.shipment_id == ^result.shipment_id and
                   i.gtin == ^gtin and i.serial == ^String.trim(serial),
               limit: 1
           ),
         true <- attrs["batch_no"] in [nil, line.batch],
         true <- is_struct(line.expiry_date, Date),
         true <- attrs["expiry_date"] in [nil, Date.to_iso8601(line.expiry_date)] do
      item_attrs(user, result, %{"shipment_item_id" => line.id})
    else
      _ -> {:error, :not_found}
    end
  end

  defp item_attrs(_user, _result, _attrs), do: {:error, :not_found}

  defp ensure_custody(user, result) do
    items = Repo.all(from i in CustomerReturnItem, where: i.customer_return_id == ^result.id)

    if items == [] do
      {:error, :no_items}
    else
      Enum.reduce_while(items, :ok, fn item, _ ->
        case unit_custody(user, result, item.product_id, item.serial, true) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end
  end

  defp unit_custody(user, result, product_id, serial, lock? \\ false) do
    product = Repo.get_by(Product, id: product_id, organization_id: user.organization_id)

    stock =
      if product && result.shipment_id && is_binary(serial) do
        query =
          from s in StockSerial,
            where:
              s.organization_id == ^user.organization_id and
                s.gtin == ^product.gtin and s.serial == ^serial and
                s.site_id == ^result.site_id and
                s.shipment_id == ^result.shipment_id and s.status == :shipped

        Repo.one(if(lock?, do: lock(query, "FOR UPDATE"), else: query))
      end

    if stock, do: :ok, else: {:error, :serial_not_available}
  end

  defp unique_item(result, attrs) do
    if Repo.exists?(
         from i in CustomerReturnItem,
           where:
             i.customer_return_id == ^result.id and
               i.product_id == ^attrs["product_id"] and i.serial == ^attrs["serial"]
       ),
       do: {:error, :duplicate_scan},
       else: :ok
  end

  defp valid_condition(value) do
    if value in Enum.map(CustomerReturnItem.conditions(), &Atom.to_string/1),
      do: :ok,
      else: {:error, :invalid_condition}
  end

  defp request_key(%{"request_key" => key}) when is_binary(key) do
    case Ecto.UUID.cast(key) do
      {:ok, uuid} -> {:ok, uuid}
      _ -> {:error, :bad_request}
    end
  end

  defp request_key(_), do: {:error, :bad_request}

  defp require_status(%{status: status}, status), do: :ok
  defp require_status(_, _), do: {:error, :not_draft}

  defp to_id(id) when is_integer(id), do: id

  defp to_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} when parsed > 0 -> parsed
      _ -> nil
    end
  end

  defp to_id(_), do: nil
end
