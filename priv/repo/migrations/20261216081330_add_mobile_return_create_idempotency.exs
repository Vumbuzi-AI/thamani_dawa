defmodule ThamaniDawa.Repo.Migrations.AddMobileReturnCreateIdempotency do
  use Ecto.Migration

  def change do
    alter table(:customer_returns) do
      add :mobile_request_key, :uuid
      add :mobile_request_fingerprint, :string
    end

    create unique_index(:customer_returns, [:organization_id, :mobile_request_key],
             where: "mobile_request_key IS NOT NULL"
           )
  end
end
