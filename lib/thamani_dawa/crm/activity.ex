defmodule ThamaniDawa.Crm.Activity do
  @moduledoc "A meeting, call, email or note logged against a CRM contact."
  use Ecto.Schema
  import Ecto.Changeset

  @kinds [:meeting, :call, :email, :whatsapp, :note]

  schema "crm_activities" do
    field :kind, Ecto.Enum, values: @kinds, default: :meeting
    field :occurred_at, :utc_datetime
    field :summary, :string

    belongs_to :contact, ThamaniDawa.Crm.Contact
    belongs_to :author, ThamaniDawa.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds

  @doc false
  def changeset(activity, attrs) do
    activity
    |> cast(attrs, [:kind, :occurred_at, :summary])
    |> validate_required([:kind, :occurred_at, :summary])
  end
end
