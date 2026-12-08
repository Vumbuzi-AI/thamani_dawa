defmodule Mix.Tasks.Td.Partner.Credentials do
  use Mix.Task

  alias ThamaniDawa.Partners

  @shortdoc "Provision and revoke Partner API credentials"
  @moduledoc """
  Run in a private administrator terminal. Issued secrets appear once.

      mix td.partner.credentials create ORG_ID ROLE NAMESPACE SITE_IDS GRANTS
      mix td.partner.credentials issue INTEGRATION_ID
      mix td.partner.credentials revoke CREDENTIAL_ID
      mix td.partner.credentials mcp-writes INTEGRATION_ID on|off

  Separate site IDs and grants with commas. To rotate, issue a replacement
  under the same integration, switch the client, then revoke the old credential.
  """

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")
    execute(args)
  end

  defp execute(["create", organization, role, namespace, sites, grants]) do
    organization_id = positive_integer!(organization)
    site_ids = Enum.map(String.split(sites, ","), &positive_integer!/1)

    case Partners.create_integration(organization_id, %{
           role: role,
           namespace: namespace,
           site_ids: site_ids,
           grants: String.split(grants, ",")
         }) do
      {:ok, integration} -> Mix.shell().info(integration.id)
      {:error, reason} -> Mix.raise("Integration was not created: #{inspect(reason)}")
    end
  end

  defp execute(["issue", id]) do
    case Partners.issue_credential(id) do
      {:ok, token} -> Mix.shell().info(token)
      {:error, _reason} -> Mix.raise("Active integration not found.")
    end
  end

  defp execute(["revoke", id]) do
    case Partners.revoke_credential(id) do
      {:ok, _credential} -> Mix.shell().info("Credential revoked.")
      {:error, _reason} -> Mix.raise("Credential not found.")
    end
  end

  defp execute(["mcp-writes", id, switch]) when switch in ["on", "off"] do
    case Partners.set_mcp_writes(id, switch == "on") do
      {:ok, _integration} -> Mix.shell().info("MCP write tools #{switch}.")
      {:error, _reason} -> Mix.raise("Integration not found.")
    end
  end

  defp execute(_args), do: Mix.raise("Run mix help td.partner.credentials for usage.")

  defp positive_integer!(value) do
    case Integer.parse(value) do
      {id, ""} when id > 0 and id <= 9_223_372_036_854_775_807 -> id
      _ -> Mix.raise("Organization and site IDs must be positive integers.")
    end
  end
end
