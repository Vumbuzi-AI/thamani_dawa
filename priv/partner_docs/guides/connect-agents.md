# Connect an AI agent

Your agent can use the Partner API through the API MCP server at `/mcp` on the API host (or the sandbox API host). There are two ways to sign in:

- **Static key.** Send your `tdp_` partner key as `Authorization: Bearer tdp_<credential_id>.<secret>`.
- **OAuth 2.1.** The client registers itself (dynamic client registration), sends you to the Thamani Dawa sign-in and consent page, and gets short-lived access tokens with rotating refresh tokens. You sign in with your normal Thamani Dawa login, and an organization admin picks the partner integration the agent acts as.

Either way, the agent sees only the operations the integration's role and grants allow. Write tools appear only when the integration's `mcp_writes_enabled` setting is on, and `dispatchShipment` never appears in production.

The examples below use `https://api.example.com/mcp` for the API host and `https://sandbox-api.example.com/mcp` for the sandbox. Use the hosts your Thamani Dawa contact gives you.

## Tools on your machine

These clients run on your machine, so they can reach a local or private server as well as a public one.

### Claude Code

Static key ([Claude Code MCP docs](https://code.claude.com/docs/en/mcp)):

```sh
export TD_API_KEY=tdp_...
claude mcp add --transport http thamani-dawa https://api.example.com/mcp \
  --header 'Authorization: Bearer ${TD_API_KEY}'
claude mcp list
```

OAuth: add the server without a header, then sign in. Use `--no-browser` when you cannot open a browser on that machine; it prints the authorization URL for you to open elsewhere, and asks you to paste the redirect URL back.

```sh
claude mcp add --transport http thamani-dawa https://api.example.com/mcp
claude mcp login thamani-dawa --no-browser
```

Checked on the box with Claude Code 2.1.337 against a local server: `claude mcp list` reported the static-key server as connected, and the OAuth login finished with "Authenticated with …". Neither Claude Code command lists a server's tools; the tool list is used inside a session, which needs a Claude sign-in.

### Codex CLI

Static key, in `~/.codex/config.toml` ([Codex MCP docs](https://developers.openai.com/codex/mcp)):

```toml
[mcp_servers.thamani-dawa]
url = "https://api.example.com/mcp"
bearer_token_env_var = "TD_API_KEY"
```

or `codex mcp add thamani-dawa --url https://api.example.com/mcp --bearer-token-env-var TD_API_KEY`.

OAuth: `codex mcp login thamani-dawa --no-browser`. Codex uses dynamic client registration when the server offers it, as this server does.

Checked on the box with codex-cli 0.174.0: `codex mcp list` showed the static-key server enabled with a bearer token, and the OAuth login finished with "Successfully logged in" after the consent page. The local check used `127.0.0.1` as the API host, because on that box `*.localhost` names resolve to an egress proxy.

### Cursor

Static key, in `.cursor/mcp.json` (project) or `~/.cursor/mcp.json` (all projects) ([Cursor MCP docs](https://cursor.com/docs/mcp)):

```json
{
  "mcpServers": {
    "thamani-dawa": {
      "url": "https://api.example.com/mcp",
      "headers": { "Authorization": "Bearer ${env:TD_API_KEY}" }
    }
  }
}
```

OAuth: an entry with only the `url`. Cursor signs in with the authorization code flow and PKCE and registers itself with dynamic client registration. Not tried here.

## Hosted assistants

claude.ai, ChatGPT and Grok connect to MCP servers from their own cloud, so the server must be reachable over the public internet over HTTPS. A local server needs a tunnel or a deployment first.

### claude.ai

Go to Customize > Connectors, choose Add custom connector and enter the MCP URL. Under Sign-in method choose OAuth, and for the OAuth client choose Automatic registration (DCR). Claude's callback is `https://claude.ai/api/mcp/auth_callback`; this server accepts it because clients register their redirect URIs themselves. Source: [Claude custom connectors](https://support.claude.com/en/articles/11175166-get-started-with-custom-connectors-using-remote-mcp).

### ChatGPT

Go to Plugins, choose Add custom MCP server, enter the HTTPS MCP URL and choose OAuth. ChatGPT finds the authorization server from the protected-resource metadata that the 401 response points to. Source: [Connecting custom MCP servers in ChatGPT](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt).

### Gemini

In the Gemini CLI, a Streamable HTTP server uses `httpUrl` in `settings.json` ([Gemini CLI MCP docs](https://geminicli.com/docs/tools/mcp-server/)):

```json
{
  "mcpServers": {
    "thamani-dawa": {
      "httpUrl": "https://api.example.com/mcp",
      "headers": { "Authorization": "Bearer $TD_API_KEY" }
    }
  }
}
```

For OAuth, leave out `headers`. The CLI detects the 401, discovers the OAuth metadata and registers itself; `/mcp auth thamani-dawa` starts the sign-in.

### Grok

At grok.com/connectors, choose New Connector, then Custom, and enter the public HTTPS MCP URL. Grok's servers call yours, so `localhost` and private addresses are rejected. Source: [Grok connectors](https://docs.x.ai/grok/connectors).

## How OAuth discovery works here

1. A request to `/mcp` without credentials gets `401` with `WWW-Authenticate: Bearer … resource_metadata="https://<api-host>/.well-known/oauth-protected-resource/mcp"`.
2. That protected-resource metadata (RFC 9728) names the authorization server, which is the app host.
3. The authorization-server metadata (RFC 8414) is at `/.well-known/oauth-authorization-server` on the app host. Clients that ask for it on an API host instead get a 302 redirect there. It lists `/oauth/register`, `/oauth/authorize` and `/oauth/token`, PKCE `S256`, and public clients (`none`).
4. On the consent page you sign in and pick an integration.

Access tokens last 10 minutes and work only for the `/mcp` URL they were issued for. Refresh tokens last 30 days and change on every use; if a used refresh token is sent again, every token from that sign-in is revoked.
