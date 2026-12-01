defmodule ThamaniDawaWeb.OnboardingKeysLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.IntegrationKeys

  def mount(_params, _session, socket) do
    organization = Organizations.get_organization!(socket.assigns.current_scope.organization_id)

    {:ok,
     socket
     |> assign(:page_title, "API keys")
     |> assign(:organization, organization)
     |> assign(:onboarding_progress, Organizations.onboarding_progress(organization))
     |> IntegrationKeys.assign_defaults()}
  end

  def handle_event("continue_onboarding", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/onboarding?complete=1")}
  end

  def handle_event(event, params, socket),
    do: IntegrationKeys.handle_event(event, params, socket)

  def handle_async(name, result, socket),
    do: IntegrationKeys.handle_async(name, result, socket)

  def render(assigns) do
    organization = assigns.organization
    assigns = assign(assigns, :tiers, IntegrationKeys.relevant_tiers(organization))

    ~H"""
    <.onboarding_task_shell
      flash={@flash}
      current_scope={@current_scope}
      icon="hero-key"
      title="Connect your tracing keys"
      description="Add your EPCIS keys so PPB reporting works."
      progress_current={elem(@onboarding_progress, 0)}
      progress_total={elem(@onboarding_progress, 1)}
    >
      <:right>
        <div>
          <h2 class="text-2xl font-medium tracking-tight text-thamani-forest">API keys</h2>
          <p class="mt-2 text-sm leading-6 text-thamani-pewter">
            Credentials this organization uses with PPB Track &amp; Trace.
          </p>
        </div>

        <div :if={@tiers != []} id="keys-epcis-tiers" class="td-card mt-6">
          <IntegrationKeys.api_key_row
            :for={tier <- @tiers}
            tier={tier}
            last4={IntegrationKeys.key_last4(@organization, tier)}
            editing={@editing_key_tier == tier}
            check={@tnt_check}
          />
        </div>
      </:right>

      <:footer>
        <div class="flex items-center gap-4">
          <.link
            id="keys-onboarding-back"
            navigate={~p"/onboarding"}
            class="inline-flex min-h-11 items-center rounded-full px-2 text-sm font-medium text-[var(--thamani-pewter)] transition-colors hover:text-[var(--thamani-forest)]"
          >
            <.icon name="hero-arrow-left" class="mr-2 size-4" /> Back
          </.link>
          <.link
            id="keys-onboarding-skip"
            navigate={~p"/onboarding?skip=connect_keys"}
            class="inline-flex min-h-11 items-center rounded-full px-2 text-sm font-medium text-[var(--thamani-pewter)] underline decoration-[color-mix(in_srgb,var(--thamani-pewter)_45%,transparent)] underline-offset-4 transition-colors hover:text-[var(--thamani-forest)]"
          >
            Skip this step
          </.link>
        </div>
        <button
          id="keys-onboarding-continue"
          type="button"
          phx-click="continue_onboarding"
          class="inline-flex min-h-12 items-center justify-center rounded-full bg-thamani-forest px-7 py-3 text-[15px] font-medium text-thamani-on-accent transition-all duration-200 hover:-translate-y-0.5 hover:shadow-lg"
        >
          Continue <.icon name="hero-arrow-right" class="ml-3 size-4" />
        </button>
      </:footer>
    </.onboarding_task_shell>
    <IntegrationKeys.clear_key_modal clearing_key={@clearing_key} />
    """
  end
end
