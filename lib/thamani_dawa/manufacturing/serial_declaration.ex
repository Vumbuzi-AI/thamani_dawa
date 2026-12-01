defmodule ThamaniDawa.Manufacturing.SerialDeclaration do
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(damaged unused)

  schema "manufacturer_serial_declarations" do
    field :kind, :string
    field :note, :string
    field :declared_at, :utc_datetime

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :batch, ThamaniDawa.Manufacturing.Batch, foreign_key: :manufacturer_batch_id
    belongs_to :declared_by, ThamaniDawa.Accounts.User, foreign_key: :declared_by_id

    has_many :serials, ThamaniDawa.Manufacturing.Serial,
      foreign_key: :manufacturer_serial_declaration_id

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds

  @doc false
  def changeset(declaration, attrs) do
    declaration
    |> cast(attrs, [
      :organization_id,
      :manufacturer_batch_id,
      :kind,
      :note,
      :declared_by_id,
      :declared_at
    ])
    |> trim_note()
    |> validate_required([
      :organization_id,
      :manufacturer_batch_id,
      :kind,
      :declared_by_id,
      :declared_at
    ])
    |> validate_inclusion(:kind, @kinds)
  end

  defp trim_note(changeset) do
    case get_change(changeset, :note) do
      nil -> changeset
      note -> put_change(changeset, :note, String.trim(note))
    end
  end
end
