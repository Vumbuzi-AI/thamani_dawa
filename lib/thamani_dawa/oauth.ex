defmodule ThamaniDawa.OAuth do
  @moduledoc "OAuth 2.1 for the API MCP server. Filled in with the authorization server."

  @doc "Checks an access token for `resource`. Returns the integration it acts as."
  def verify_access_token(_token, _resource), do: {:error, :invalid_token}
end
