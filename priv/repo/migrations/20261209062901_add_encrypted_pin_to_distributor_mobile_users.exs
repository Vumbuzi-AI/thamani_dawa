defmodule ThamaniDawa.Repo.Migrations.AddEncryptedPinToDistributorMobileUsers do
  use Ecto.Migration

  def change do
    alter table(:distributor_mobile_users) do
      # Cloak-encrypted copy of the current PIN so portal admins can view it.
      # Login still verifies against pin_hash.
      add :pin, :binary
    end
  end
end
