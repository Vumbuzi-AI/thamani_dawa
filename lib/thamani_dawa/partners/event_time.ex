defmodule ThamaniDawa.Partners.EventTime do
  @moduledoc """
  Bounds the time a partner reports for a regulatory event such as dispatch.

  The time may not be in the future, older than `max_age_hours/0`, or earlier
  than the moment the units in the shipment were packed.
  """

  import Ecto.Query

  alias ThamaniDawa.Manufacturing.{Pallet, ShipperSscc}
  alias ThamaniDawa.Partners.ParcelAllocation
  alias ThamaniDawa.Repo

  @max_age_hours 72

  def max_age_hours, do: @max_age_hours

  @doc """
  Checks `time` against now, the age limit and the optional `packed_at`.
  """
  def check(%DateTime{} = time, packed_at \\ nil, field \\ "event_time") do
    now = DateTime.utc_now()

    cond do
      DateTime.compare(time, now) == :gt ->
        invalid(field, "Use a past or current time, not a future one.")

      DateTime.compare(time, DateTime.add(now, -@max_age_hours, :hour)) == :lt ->
        invalid(field, "Use a time within the last #{@max_age_hours} hours.")

      packed_at && DateTime.compare(time, packed_at) == :lt ->
        invalid(
          field,
          "Use a time after the units were packed (#{packed_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()})."
        )

      true ->
        :ok
    end
  end

  @doc "When the last shipper or pallet named in a manufacturer manifest was packed."
  def manufacturer_packed_at(organization_id, ssccs) do
    shippers =
      Repo.one(
        from s in ShipperSscc,
          left_join: p in Pallet,
          on: p.id == s.manufacturer_pallet_id,
          where: s.organization_id == ^organization_id,
          where: s.code in ^ssccs or p.code in ^ssccs,
          select: max(coalesce(s.completed_at, s.inserted_at))
      )

    pallets =
      Repo.one(
        from p in Pallet,
          where: p.organization_id == ^organization_id and p.code in ^ssccs,
          select: max(coalesce(p.completed_at, p.inserted_at))
      )

    latest([shippers, pallets])
  end

  @doc "When the last parcel of a distributor shipment was allocated."
  def distributor_packed_at(shipment_id) do
    Repo.one(
      from a in ParcelAllocation,
        where: a.shipment_id == ^shipment_id,
        select: max(a.inserted_at)
    )
    |> List.wrap()
    |> latest()
  end

  defp latest(times) do
    times
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&to_utc/1)
    |> Enum.max(DateTime, fn -> nil end)
  end

  defp to_utc(%DateTime{} = time), do: time
  defp to_utc(%NaiveDateTime{} = time), do: DateTime.from_naive!(time, "Etc/UTC")

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
