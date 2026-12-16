defmodule ThamaniDawa.Crm.Contact do
  @moduledoc "Someone the GS1 team is talking to about Thamani Dawa."
  use Ecto.Schema
  import Ecto.Changeset

  @stages [:lead, :contacted, :meeting_held, :onboarding, :customer, :lost]
  @kinds [:manufacturer, :distributor, :pharmacy, :hospital, :laboratory, :regulator, :other]
  @payment_statuses [:not_started, :invoiced, :partially_paid, :paid]

  schema "crm_contacts" do
    field :name, :string
    field :company, :string
    field :job_title, :string
    field :email, :string
    field :phone, :string
    field :kind, Ecto.Enum, values: @kinds
    field :stage, Ecto.Enum, values: @stages, default: :lead
    field :payment_status, Ecto.Enum, values: @payment_statuses, default: :not_started
    field :notes, :string

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :owner, ThamaniDawa.Accounts.User
    belongs_to :created_by, ThamaniDawa.Accounts.User

    has_many :activities, ThamaniDawa.Crm.Activity
    has_many :tasks, ThamaniDawa.Crm.Task

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds
  def stages, do: @stages
  def payment_statuses, do: @payment_statuses

  @doc false
  def changeset(contact, attrs) do
    contact
    |> cast(attrs, [
      :name,
      :company,
      :job_title,
      :kind,
      :email,
      :phone,
      :stage,
      :payment_status,
      :notes,
      :organization_id,
      :owner_id
    ])
    |> validate_required([:name, :stage, :payment_status])
    |> validate_length(:name, max: 160)
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+$/, message: "must be a valid email")
    |> foreign_key_constraint(:organization_id)
    |> foreign_key_constraint(:owner_id)
  end
end
