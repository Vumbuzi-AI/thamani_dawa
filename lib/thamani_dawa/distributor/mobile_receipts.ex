defmodule ThamaniDawa.Distributor.MobileReceipts do
  @moduledoc "Receipt summaries visible at the mobile operator's assigned warehouse."
  import Ecto.Query

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def list(%MobileUser{} = user) do
    with :ok <- Authorization.authorize_packer(user, :dist_receive),
         {:ok, site} <- site(user) do
      {:ok,
       Repo.all(
         user.organization_id
         |> site_receipts(site.id)
         |> order_by([r], desc: r.id)
         |> limit(100)
       )
       |> Enum.map(&json(&1, site.id))}
    end
  end

  @doc """
  The goods receipt at the operator's site that already holds this shipper SSCC.
  Does not create a receipt.
  """
  def find_by_sscc(%MobileUser{} = user, sscc) do
    with :ok <- Authorization.authorize_packer(user, :dist_receive),
         {:ok, site} <- site(user),
         sscc when is_binary(sscc) <- normalize_sscc(sscc),
         %GoodsReceipt{} = receipt <- receipt_for_sscc(user.organization_id, site.id, sscc) do
      {:ok,
       %{
         id: receipt.id,
         number: receipt.number,
         origin_gln: receipt.origin_gln,
         origin_company: receipt.origin_company
       }}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  def detail(%MobileUser{} = user, id) do
    with :ok <- Authorization.authorize_packer(user, :dist_receive),
         {:ok, site} <- site(user),
         %GoodsReceipt{} = receipt <-
           Repo.one(
             user.organization_id
             |> site_receipts(site.id)
             |> where([r], r.id == ^to_id(id))
           ) do
      {:ok, json(receipt, site.id)}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  defp json(receipt, site_id) do
    serialized =
      Repo.all(
        from s in StockSerial,
          join: b in Batch,
          on: b.id == s.batch_id,
          where:
            s.goods_receipt_id == ^receipt.id and s.site_id == ^site_id and
              s.organization_id == ^receipt.organization_id,
          group_by: [b.product_id, b.gtin, b.batch_no, b.expiry_date],
          select: %{
            product_id: b.product_id,
            gtin: b.gtin,
            batch_no: b.batch_no,
            expiry_date: b.expiry_date,
            quantity: count(s.id)
          }
      )

    lines =
      if serialized != [] do
        serialized
      else
        Repo.all(
          from b in Batch,
            where:
              b.goods_receipt_id == ^receipt.id and b.site_id == ^site_id and
                b.organization_id == ^receipt.organization_id,
            select: %{
              product_id: b.product_id,
              gtin: b.gtin,
              batch_no: b.batch_no,
              expiry_date: b.expiry_date,
              quantity: b.quantity
            }
        )
      end

    %{
      id: receipt.id,
      number: receipt.number,
      site_id: site_id,
      origin_gln: receipt.origin_gln,
      origin_company: receipt.origin_company,
      received_at: DateTime.to_iso8601(receipt.received_at),
      needs_review: receipt.needs_review,
      received_by_mobile_user_id: receipt.received_by_mobile_user_id,
      items: lines
    }
  end

  defp receipt_for_sscc(org, site_id, sscc) do
    unit_ids =
      from u in LogisticUnit,
        where:
          u.organization_id == ^org and u.site_id == ^site_id and u.sscc == ^sscc and
            not is_nil(u.goods_receipt_id),
        select: u.goods_receipt_id

    Repo.one(
      org
      |> site_receipts(site_id)
      |> where([r], r.sscc == ^sscc or r.id in subquery(unit_ids))
      |> order_by([r], desc: r.id)
      |> limit(1)
    )
  end

  defp normalize_sscc(sscc) when is_binary(sscc) do
    sscc = String.trim(sscc)

    cond do
      Regex.match?(~r/^\d{18}$/, sscc) -> sscc
      Regex.match?(~r/^\(00\)\d{18}$/, sscc) -> binary_part(sscc, 4, 18)
      Regex.match?(~r/^00\d{18}$/, sscc) -> binary_part(sscc, 2, 18)
      true -> nil
    end
  end

  defp normalize_sscc(_sscc), do: nil

  defp site_receipts(org, site_id) do
    serial_ids =
      from s in StockSerial,
        where: s.organization_id == ^org and s.site_id == ^site_id,
        select: s.goods_receipt_id

    batch_ids =
      from b in Batch,
        where: b.organization_id == ^org and b.site_id == ^site_id,
        select: b.goods_receipt_id

    from r in GoodsReceipt,
      where:
        r.organization_id == ^org and
          (r.id in subquery(serial_ids) or r.id in subquery(batch_ids))
  end

  defp site(%MobileUser{site_id: id, organization_id: org}) when is_integer(id) do
    case Repo.get_by(Site, id: id, organization_id: org, is_active: true) do
      %Site{} = site -> {:ok, site}
      nil -> {:error, :site_required}
    end
  end

  defp site(_), do: {:error, :site_required}

  defp to_id(id) when is_integer(id), do: id

  defp to_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} when parsed > 0 -> parsed
      _ -> nil
    end
  end

  defp to_id(_), do: nil
end
