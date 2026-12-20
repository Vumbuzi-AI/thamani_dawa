defmodule ThamaniDawa.Partners.Order do
  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.{Gtin, Partners, Repo}
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Partners.{Idempotency, Integration}

  @primary_key {:id, :binary_id, autogenerate: true}
  @max_lines 500

  schema "partner_orders" do
    belongs_to :integration, Integration, type: :binary_id
    belongs_to :site, ThamaniDawa.Sites.Site
    field :external_order_id, :string
    field :ship_from_gln, :string
    field :destination_gln, :string
    field :lines, {:array, :map}
    timestamps(type: :utc_datetime)
  end

  def create(integration, key, params) do
    with {:ok, attrs} <- validate(params),
         {:ok, site} <- ship_from_site(integration, attrs.ship_from_gln),
         attrs = %{attrs | ship_from_gln: site.gln},
         true <-
           site.gln != attrs.destination_gln ||
             invalid("destination_gln", "Must differ from ship-from GLN."),
         :ok <- own_products(integration, attrs.lines) do
      Idempotency.execute(integration, site, "order.create", key, params, fn ->
        persist(integration, site, attrs)
      end)
    end
  end

  def fetch(integration, id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      result(Repo.get(Partners.scope(__MODULE__, integration), id))
    else
      :error -> {:error, :not_found}
    end
  end

  def fetch_external(integration, reference, gln) do
    with {:ok, site} <- lookup_site(integration, gln) do
      result(
        Repo.get_by(__MODULE__,
          integration_id: integration.id,
          site_id: site.id,
          external_order_id: reference
        )
      )
    end
  end

  def public(order) do
    %{
      "id" => order.id,
      "external_order_id" => order.external_order_id,
      "ship_from_gln" => order.ship_from_gln,
      "destination_gln" => order.destination_gln,
      "lines" => order.lines,
      "state" => state(order)
    }
    |> Map.merge(Partners.stamps(order))
  end

  def state(order) do
    shipments =
      Repo.all(
        from s in ThamaniDawa.Partners.Shipment,
          where: s.order_id == ^order.id and s.physical_state != "cancelled",
          select: {s.physical_state, s.manifest}
      )

    dispatched =
      shipments
      |> Enum.filter(fn {physical, _manifest} -> physical == "dispatched" end)
      |> Enum.map(fn {_physical, manifest} -> quantities(manifest) end)
      |> Enum.reduce(%{}, &Map.merge(&1, &2, fn _gtin, a, b -> a + b end))

    cond do
      shipments == [] ->
        "open"

      dispatched == %{} ->
        "in_progress"

      Enum.all?(order.lines, &(Map.get(dispatched, &1["gtin"], 0) >= &1["quantity"])) ->
        "dispatched"

      true ->
        "partially_dispatched"
    end
  end

  defp quantities(%{"quantities" => quantities}) when is_map(quantities), do: quantities

  defp quantities(%{"parcels" => parcels}) when is_list(parcels) do
    parcels
    |> Enum.flat_map(&(&1["items"] || []))
    |> Enum.frequencies_by(& &1["gtin"])
  end

  defp quantities(_manifest), do: %{}

  defp own_products(%Integration{role: :manufacturer} = integration, lines) do
    active =
      Repo.all(
        from p in ThamaniDawa.Manufacturing.Product,
          where: p.organization_id == ^integration.organization_id and p.status == "active",
          select: p.gtin
      )
      |> Enum.flat_map(fn gtin ->
        case Gtin.normalize(gtin) do
          {:ok, gtin14} -> [gtin14]
          {:error, _} -> []
        end
      end)
      |> MapSet.new()

    case Enum.find_index(lines, &(not MapSet.member?(active, &1["gtin"]))) do
      nil ->
        :ok

      index ->
        invalid("lines.#{index}.gtin", "No active product with this GTIN in your catalogue.")
    end
  end

  defp own_products(_integration, _lines), do: :ok

  def validate(params) when is_map(params) do
    with true <-
           Map.keys(params) -- ~w(external_order_id ship_from_gln destination_gln lines) == [] ||
             invalid("body", "Contains unsupported fields."),
         {:ok, reference} <- reference(params["external_order_id"]),
         {:ok, source} <- optional_gln(params["ship_from_gln"], "ship_from_gln"),
         {:ok, destination} <- gln(params["destination_gln"], "destination_gln"),
         true <-
           source != destination || invalid("destination_gln", "Must differ from ship-from GLN."),
         {:ok, lines} <- lines(params["lines"]) do
      {:ok,
       %{
         external_order_id: reference,
         ship_from_gln: source,
         destination_gln: destination,
         lines: lines
       }}
    end
  end

  def validate(_params), do: invalid("body", "Provide order details.")

  defp persist(integration, site, attrs) do
    order =
      struct!(__MODULE__, Map.merge(attrs, %{integration_id: integration.id, site_id: site.id}))

    case Repo.insert(order,
           on_conflict: :nothing,
           conflict_target: [:integration_id, :site_id, :external_order_id],
           returning: true
         ) do
      {:ok, inserted} ->
        existing =
          Repo.one!(
            from o in __MODULE__,
              where:
                o.integration_id == ^integration.id and o.site_id == ^site.id and
                  o.external_order_id == ^attrs.external_order_id
          )

        if Map.take(existing, [:ship_from_gln, :destination_gln, :lines]) ==
             Map.take(attrs, [:ship_from_gln, :destination_gln, :lines]) do
          status = if inserted.id == existing.id, do: 201, else: 200
          notify_created(status, existing)
          {:ok, status, %{"data" => public(existing)}, "/partner/v1/orders/" <> existing.id}
        else
          {:error, :reference_conflict}
        end

      {:error, _changeset} ->
        {:error, :reference_conflict}
    end
  end

  # Only a newly inserted order is announced; a replay of the same reference is not.
  defp notify_created(201, order),
    do: ThamaniDawa.Partners.Webhooks.Publisher.order(order, "order.created")

  defp notify_created(_status, _order), do: :ok

  defp reference(value) when is_binary(value) and byte_size(value) in 1..128 do
    if String.trim(value) == value and not String.contains?(value, <<0>>) do
      {:ok, value}
    else
      invalid("external_order_id", "Use a nonblank reference without surrounding whitespace.")
    end
  end

  defp reference(_value), do: invalid("external_order_id", "Use a reference of 1 to 128 bytes.")

  defp gln(<<body::binary-size(12), digit::binary-size(1)>> = value, field) do
    if Regex.match?(~r/\A[0-9]{13}\z/, value) and
         Integer.to_string(Sscc.mod10_check_digit(body)) == digit do
      {:ok, value}
    else
      invalid(field, "Use a valid 13-digit GLN.")
    end
  end

  defp gln(_value, field), do: invalid(field, "Use a valid 13-digit GLN.")

  defp lookup_site(integration, nil), do: ship_from_site(integration, nil)

  defp lookup_site(integration, gln) do
    with {:ok, gln} <- gln(gln, "ship_from_gln") do
      Partners.fetch_site(integration, gln)
    end
  end

  defp optional_gln(nil, _field), do: {:ok, nil}
  defp optional_gln(value, field), do: gln(value, field)

  defp ship_from_site(integration, nil) do
    case Partners.list_sites(integration) do
      [site] ->
        {:ok, site}

      _sites ->
        invalid(
          "ship_from_gln",
          "Required when this integration has more than one location."
        )
    end
  end

  defp ship_from_site(integration, gln) do
    case Partners.fetch_site(integration, gln) do
      {:ok, site} -> {:ok, site}
      {:error, :not_found} -> invalid("ship_from_gln", "Use one of this integration's locations.")
    end
  end

  defp lines(values) when is_list(values) and length(values) in 1..@max_lines do
    values
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {line, index}, {:ok, acc} ->
      case line do
        %{"gtin" => gtin, "quantity" => quantity}
        when map_size(line) == 2 and is_integer(quantity) and quantity in 1..2_147_483_647 ->
          case Gtin.normalize(gtin) do
            {:ok, normalized} ->
              {:cont, {:ok, [%{"gtin" => normalized, "quantity" => quantity} | acc]}}

            {:error, _reason} ->
              {:halt, invalid("lines.#{index}.gtin", "Use a valid GTIN.")}
          end

        _ ->
          {:halt, invalid("lines.#{index}", "Provide a GTIN and positive integer quantity.")}
      end
    end)
    |> unique_lines()
  end

  defp lines(_values), do: invalid("lines", "Provide between 1 and #{@max_lines} lines.")

  defp unique_lines({:ok, lines}) do
    if length(Enum.uniq_by(lines, & &1["gtin"])) == length(lines) do
      {:ok, Enum.sort_by(lines, & &1["gtin"])}
    else
      invalid("lines", "List each GTIN once.")
    end
  end

  defp unique_lines(error), do: error
  defp invalid(field, message), do: {:error, {:validation, field, message}}

  defp result(nil), do: {:error, :not_found}
  defp result(order), do: {:ok, order}
end
