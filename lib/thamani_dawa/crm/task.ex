defmodule ThamaniDawa.Crm.Task do
  @moduledoc "A follow-up the GS1 team owes, optionally about a CRM contact."
  use Ecto.Schema
  import Ecto.Changeset

  schema "crm_tasks" do
    field :title, :string
    field :notes, :string
    field :due_on, :date
    field :status, Ecto.Enum, values: [:open, :done], default: :open
    field :completed_at, :utc_datetime

    belongs_to :contact, ThamaniDawa.Crm.Contact
    belongs_to :assignee, ThamaniDawa.Accounts.User
    belongs_to :created_by, ThamaniDawa.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(task, attrs) do
    task
    |> cast(attrs, [:title, :notes, :due_on, :assignee_id, :contact_id])
    |> validate_required([:title, :assignee_id])
    |> validate_length(:title, max: 240)
    |> foreign_key_constraint(:assignee_id)
    |> foreign_key_constraint(:contact_id)
  end
end
