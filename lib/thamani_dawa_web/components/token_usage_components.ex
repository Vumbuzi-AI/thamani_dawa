defmodule ThamaniDawaWeb.TokenUsageComponents do
  @moduledoc """
  How the organization's GS1 tokens were used this year, as GS1 Kenya
  recorded them. Shown in Settings → Billing and on the Partner API page.
  """
  use Phoenix.Component

  import ThamaniDawaWeb.TDComponents
  import ThamaniDawa.NumberFormat, only: [number: 1]
  import ThamaniDawaWeb.DistributorComponents, only: [kes: 1]

  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations

  @doc "Reads this year's token usage from GS1 Kenya. Slow: call it from start_async."
  def fetch(organization_id) do
    MemberApi.token_usage(
      api_token: Organizations.gs1_api_key(organization_id),
      receive_timeout: 10_000,
      retry: false
    )
  end

  attr :token_usage, :any, required: true
  attr :id, :string, default: "billing-token-usage"

  def token_usage_card(assigns) do
    usage =
      case assigns.token_usage do
        {:ok, %{usage: usage}} when is_map(usage) -> usage
        _ -> nil
      end

    assigns =
      assigns
      |> assign(:usage, usage)
      |> assign(:sites, Enum.take((usage && usage["by_site"]) || [], 10))

    ~H"""
    <section class="td-card td-billing-card" id={@id}>
      <.td_card_header
        title="Token usage this year"
        subtitle="What your GS1 tokens paid for, by service and by site. KES, excluding VAT."
      />
      <div :if={is_nil(@usage)} class="td-pad">
        <p :if={@token_usage in [nil, :loading]} class="td-note">Loading token usage…</p>
        <p :if={match?({:error, _}, @token_usage)} class="td-note" id="billing-token-usage-error">
          Token usage could not be loaded from GS1 Kenya. Check your GS1 API key in Integrations.
        </p>
      </div>
      <div :if={@usage && token_units(@usage) == 0} class="td-pad">
        <p class="td-note">No tokens used yet this year.</p>
      </div>
      <div :if={@usage && token_units(@usage) > 0} class="td-pad">
        <div class="td-fgrid is-2">
          <div
            :for={
              {role, label} <- [
                {"manufacturer", "Manufacturer sites"},
                {"distributor", "Distributor sites"}
              ]
            }
            id={"billing-token-usage-#{role}"}
            class="td-kv"
          >
            <span class="td-kv-label">{label}</span>
            <span class="td-billing-value">
              {token_kes(get_in(@usage, ["by_site_role", role, "amount_kes"]))}
            </span>
            <span class="td-billing-sub">
              Serialisation {number(role_service(@usage, role, "serialisation", "units"))} units · Track &amp; Trace {number(
                role_service(@usage, role, "track_and_trace", "units")
              )} units
            </span>
          </div>
        </div>
      </div>
      <div :if={@sites != []} class="td-list-table">
        <table class="td-rows" id="billing-token-usage-sites">
          <thead>
            <tr>
              <th style="width: 40%">Site</th>
              <th style="width: 1%">Type</th>
              <th class="is-num">Serialisation</th>
              <th class="is-num">Track &amp; Trace</th>
              <th class="is-num">Tokens</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={site <- @sites}>
              <td>
                {site["site_name"] || "Unnamed site"}
                <span :if={site["site_gln"]} class="td-sub td-mono">{site["site_gln"]}</span>
              </td>
              <td>{String.capitalize(to_string(site["site_role"]))}</td>
              <td class="is-num">{number(site["serialisation_units"] || 0)}</td>
              <td class="is-num">{number(site["track_and_trace_units"] || 0)}</td>
              <td class="is-num">{token_kes(site["amount_kes"])}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <div :if={@sites != []} class="td-pad">
        <p class="td-note">
          Sites using the most tokens first. Track &amp; Trace is charged once per unit, when PPB first accepts it.
        </p>
      </div>
    </section>
    """
  end

  defp token_units(usage), do: usage["units"] || 0

  defp role_service(usage, role, service, key) do
    Enum.find_value(usage["by_role_and_service"] || [], 0, fn row ->
      if row["site_role"] == role and row["service"] == service, do: row[key]
    end)
  end

  # GS1 reports amounts as floats, to four decimals.
  @doc "KES for a token amount from GS1 Kenya, which sends floats."
  def token_kes(n) when is_number(n),
    do: n |> Kernel.*(1.0) |> Float.round(2) |> Decimal.from_float() |> kes()

  def token_kes(_n), do: kes(nil)
end
