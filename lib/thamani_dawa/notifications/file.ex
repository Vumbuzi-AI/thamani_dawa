defmodule ThamaniDawa.Notifications.File do
  use Ecto.Schema

  schema "notification_files" do
    field :name, :string
    field :content_type, :string
    field :body, :binary, redact: true
    field :byte_size, :integer
    field :downloaded_at, :utc_datetime

    belongs_to :delivery, ThamaniDawa.Notifications.Delivery

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
