defmodule ThamaniDawa.Repo.Migrations.AddMcpWritesEnabledToPartnerIntegrations do
  use Ecto.Migration

  # Off by default: the API MCP only shows write tools to integrations that opt in.
  def change do
    alter table(:partner_integrations) do
      add :mcp_writes_enabled, :boolean, null: false, default: false
    end
  end
end
