defmodule ThamaniDawa.Notifications.Delivery do
  use Ecto.Schema

  schema "notification_deliveries" do
    field :trigger, :string
    field :event_key, :string
    field :event_ref, :map, default: %{}
    field :recipients, {:array, :string}, default: []
    field :subject, :string
    field :status, :string, default: "queued"
    field :error, :string
    field :attempts, :integer, default: 0
    field :token_hash, :binary, redact: true
    field :link_expires_at, :utc_datetime
    field :link_revoked_at, :utc_datetime
    field :sent_at, :utc_datetime

    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :rule, ThamaniDawa.Notifications.Rule
    has_many :files, ThamaniDawa.Notifications.File

    timestamps(type: :utc_datetime)
  end
end
