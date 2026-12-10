defmodule ThamaniDawa.Distributor.Inbound do
  @moduledoc """
  Channel-neutral building blocks for receiving inbound shippers into a
  distributor site, shared by the warehouse mobile app
  (`ThamaniDawa.Distributor.MobileApi`) and the Partner API
  (`ThamaniDawa.Partners.Receiving`).

  A "shipper" here is the resolved view of an SSCC from
  `Distributor.lookup_shipper_by_sscc/2`: either fully itemised (serials) or
  sealed (GTIN, batch and a unit count only).
  """

  import Ecto.Query

  alias ThamaniDawa.Accounts.{Scope, User}
  alias ThamaniDawa.{Distributor, Organizations, Repo}
  alias ThamaniDawa.Manufacturing.Pallet, as: ManufacturerPallet
  alias ThamaniDawa.Manufacturing.ShipperSscc, as: ManufacturerShipperSscc

  @doc "Resolves an SSCC through GS1 with the organization's member key."
  def lookup(organization_id, sscc) do
    api_token = Organizations.gs1_api_key(organization_id)

    case Distributor.lookup_shipper_by_sscc(sscc, api_token: api_token) do
      {:ok, shipper} -> {:ok, shipper}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _} -> {:error, :unavailable}
    end
  end

  @doc "Goods-receipt lines for a resolved shipper at `site_id`."
  def receipt_items(shipper, site_id) do
    if (shipper.items == [] and shipper.unit_count) && shipper.gtin do
      attrs = %{
        "product_id" => nil,
        "site_id" => site_id,
        "gtin" => shipper.gtin,
        "batch_no" => shipper.batch,
        "manufacture_date" => shipper.production_date,
        "expiry_date" => shipper.expiry_date,
        "quantity" => shipper.unit_count,
        "sscc" => shipper.sscc,
        "serials" => []
      }

      {:ok, [%{attrs: attrs}]}
    else
      items =
        Enum.map(shipper.items, fn item ->
          %{
            attrs: %{
              "site_id" => site_id,
              "gtin" => item.gtin,
              "batch_no" => item.batch,
              "manufacture_date" => item.production_date,
              "expiry_date" => item.expiry_date,
              "quantity" => 1,
              "serial" => item.serial,
              "sscc" => shipper.sscc
            }
          }
        end)

      if items == [], do: {:error, :unavailable}, else: {:ok, items}
    end
  end

  @doc "Who shipped it: the platform shipment's origin, else the minting manufacturer."
  def origin(shipper, sscc) do
    cond do
      shipper.shipment ->
        %{
          gln: shipper.shipment.origin_gln,
          company: shipper.shipment.origin_company,
          address: shipper.shipment.origin_address,
          po_box: shipper.shipment.origin_po_box,
          site_id: shipper.shipment.origin_site_id
        }

      true ->
        case platform_unit(sscc) do
          %{from_gln: gln} = platform when is_binary(gln) and gln != "" ->
            %{gln: gln, company: platform.from_company_name, address: platform.from_address}

          _ ->
            nil
        end
    end
  end

  @doc "The GLN the shipper was addressed to, when known."
  def destination_gln(shipper) do
    case shipper.shipment do
      %{destination_gln: gln} when is_binary(gln) and gln != "" ->
        gln

      _ ->
        case platform_unit(shipper.sscc) do
          %{to_gln: gln} -> gln
          _ -> nil
        end
    end
  end

  def platform_shipper(sscc) when is_binary(sscc),
    do: Repo.one(from s in ManufacturerShipperSscc, where: s.code == ^sscc, limit: 1)

  def platform_shipper(_sscc), do: nil

  @doc """
  The Thamani-built shipper or pallet with this SSCC, as a map of its from/to
  parties. A pallet missing its own party details borrows them from the
  shippers on it.
  """
  def platform_unit(sscc) do
    platform_shipper(sscc) || platform_pallet(sscc)
  end

  defp platform_pallet(sscc) when is_binary(sscc) do
    case Repo.one(
           from p in ManufacturerPallet,
             where: p.code == ^sscc,
             limit: 1,
             preload: [:shipper_ssccs]
         ) do
      nil ->
        nil

      pallet ->
        first = Enum.find(pallet.shipper_ssccs, &present?(&1.from_gln))

        %{
          from_gln: pick(pallet.from_gln, first && first.from_gln),
          from_company_name: pick(pallet.from_company_name, first && first.from_company_name),
          from_address: pick(pallet.from_address, first && first.from_address),
          to_gln: pick(pallet.to_gln, first && first.to_gln),
          to_company_name:
            pick(Map.get(pallet, :to_company_name), first && first.to_company_name),
          to_address: pick(Map.get(pallet, :to_address), first && first.to_address)
        }
    end
  end

  defp platform_pallet(_sscc), do: nil

  defp pick(value, fallback), do: if(present?(value), do: value, else: fallback)
  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  @doc """
  The user goods receipts are recorded against when no person is at the
  keyboard (mobile packers and partner integrations): the organization's
  most recent active user.
  """
  def receipt_actor_id(organization_id) do
    actor =
      Repo.one(
        from u in User,
          where: u.organization_id == ^organization_id and u.is_active,
          order_by: [desc: :id],
          limit: 1
      )

    if actor, do: {:ok, actor.id}, else: {:error, :account_inactive}
  end

  @doc "A receiving scope for a non-human actor at `site_id`."
  def receive_scope(organization_id, site_id) do
    with {:ok, actor_id} <- receipt_actor_id(organization_id) do
      user = %User{id: actor_id, organization_id: organization_id, is_active: true, roles: []}

      {:ok,
       %Scope{
         user: user,
         organization_id: organization_id,
         current_site_id: site_id,
         capabilities: MapSet.new([:dist_receive, :dist_view])
       }}
    end
  end
end
