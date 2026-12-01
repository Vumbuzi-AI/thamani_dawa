defmodule ThamaniDawa.Manufacturing.Batch do
  use Ecto.Schema
  import Ecto.Changeset

  schema "manufacturer_batches" do
    field :batch_no, :string
    field :production_date, :date
    field :expiry_date, :date
    field :status, :string, default: "prepared"
    field :pack_quantity, :integer
    field :packs_per_shipper, :integer
    field :expected_shipper_count, :integer
    field :shipper_preparation_method, :string
    field :shipper_labels_requested, :boolean, default: false
    field :from_gln, :string
    field :from_name, :string
    field :from_company_name, :string
    field :from_address, :string
    field :to_gln, :string
    field :to_name, :string
    field :to_company_name, :string
    field :to_address, :string
    field :to_city, :string
    field :to_country, :string
    field :to_contact_name, :string
    field :to_contact_phone, :string
    field :order_number, :string
    field :issued_count, :integer, default: 0
    field :packed_count, :integer, default: 0
    field :serials_generated_count, :integer, default: 0
    field :shippers_generated_count, :integer, default: 0
    field :aggregation_started_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :manufacturing_completed_at, :utc_datetime
    field :packing_confirmed_at, :utc_datetime
    field :completion_summary, :map

    belongs_to :organization, ThamaniDawa.Organizations.Organization

    belongs_to :manufacturing_completed_by, ThamaniDawa.Accounts.User,
      foreign_key: :manufacturing_completed_by_id

    belongs_to :packing_confirmed_by, ThamaniDawa.Accounts.User,
      foreign_key: :packing_confirmed_by_id

    belongs_to :product, ThamaniDawa.Manufacturing.Product, foreign_key: :manufacturer_product_id

    has_many :serials, ThamaniDawa.Manufacturing.Serial, foreign_key: :manufacturer_batch_id

    has_many :sscc_batches, ThamaniDawa.Manufacturing.SsccBatch,
      foreign_key: :manufacturer_batch_id

    has_many :generation_operations, ThamaniDawa.Manufacturing.GenerationOperation,
      foreign_key: :manufacturer_batch_id

    has_many :aggregation_sessions, ThamaniDawa.Manufacturing.AggregationSession,
      foreign_key: :manufacturer_batch_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(batch, attrs) do
    batch
    |> cast(attrs, [
      :batch_no,
      :production_date,
      :expiry_date,
      :status,
      :pack_quantity,
      :packs_per_shipper,
      :expected_shipper_count,
      :shipper_preparation_method,
      :shipper_labels_requested,
      :from_gln,
      :from_company_name,
      :from_address,
      :to_gln,
      :to_company_name,
      :to_address,
      :to_city,
      :to_country,
      :to_contact_name,
      :to_contact_phone,
      :order_number,
      :aggregation_started_at,
      :completed_at,
      :serials_generated_count,
      :shippers_generated_count
    ])
    |> update_change(:batch_no, fn
      value when is_binary(value) -> String.trim(value)
      value -> value
    end)
    |> validate_required([:batch_no, :production_date, :expiry_date])
    |> ThamaniDawa.Manufacturing.Destination.clear_address_when_gln()
    |> ThamaniDawa.Manufacturing.Destination.validate_address()
    |> validate_dates()
    |> validate_packaging()
    |> validate_inclusion(:status, ~w(prepared allocating aggregating completed cancelled))
    |> validate_inclusion(:shipper_preparation_method, ~w(during_packing))
    |> unique_constraint([:manufacturer_product_id, :batch_no])
  end

  def parties_changeset(batch, attrs) do
    batch
    |> cast(attrs, [
      :from_gln,
      :from_name,
      :to_gln,
      :to_name,
      :to_company_name,
      :to_address,
      :to_city,
      :to_country,
      :to_contact_name,
      :to_contact_phone
    ])
    |> update_change(:from_gln, &trim_gln/1)
    |> update_change(:to_gln, &trim_gln/1)
    |> update_change(:from_name, &trim_name/1)
    |> update_change(:to_name, &trim_name/1)
    |> validate_required([:from_gln])
    |> validate_format(:from_gln, ~r/^\d{13}$/, message: "must be 13 digits")
    |> validate_format(:to_gln, ~r/^\d{13}$/, message: "must be 13 digits")
    |> validate_destination_present()
    |> validate_distinct_parties()
    |> clear_stale_party_details(:from_gln, [:from_company_name, :from_address])
    |> clear_stale_party_details(:to_gln, [:to_company_name, :to_address])
    |> ThamaniDawa.Manufacturing.Destination.clear_address_when_gln()
    |> ThamaniDawa.Manufacturing.Destination.validate_address()
  end

  defp validate_destination_present(changeset) do
    gln = get_field(changeset, :to_gln)
    address = get_field(changeset, :to_address)

    if (is_binary(gln) and gln != "") or (is_binary(address) and String.trim(address) != "") do
      changeset
    else
      add_error(changeset, :to_gln, "enter a destination GLN or an address")
    end
  end

  defp clear_stale_party_details(changeset, gln_field, detail_fields) do
    if changed?(changeset, gln_field) do
      Enum.reduce(detail_fields, changeset, &put_change(&2, &1, nil))
    else
      changeset
    end
  end

  defp trim_gln(value) when is_binary(value), do: String.trim(value)
  defp trim_gln(value), do: value

  defp trim_name(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      name -> name
    end
  end

  defp trim_name(value), do: value

  defp validate_distinct_parties(changeset) do
    from_gln = get_field(changeset, :from_gln)
    to_gln = get_field(changeset, :to_gln)

    if is_binary(from_gln) and from_gln == to_gln do
      add_error(changeset, :to_gln, "must be different from the origin")
    else
      changeset
    end
  end

  defp validate_dates(changeset) do
    production = get_field(changeset, :production_date)
    expiry = get_field(changeset, :expiry_date)

    if production && expiry && Date.compare(expiry, production) != :gt do
      add_error(changeset, :expiry_date, "must be after the production date")
    else
      changeset
    end
  end

  defp validate_packaging(changeset) do
    quantity = get_field(changeset, :pack_quantity)
    per_shipper = get_field(changeset, :packs_per_shipper)

    changeset
    |> validate_number(:pack_quantity, greater_than: 0)
    |> validate_number(:packs_per_shipper, greater_than: 0)
    |> validate_change(:packs_per_shipper, fn :packs_per_shipper, _value ->
      if is_integer(quantity) and is_integer(per_shipper) and rem(quantity, per_shipper) != 0 do
        [packs_per_shipper: "must divide the batch size evenly"]
      else
        []
      end
    end)
  end
end
