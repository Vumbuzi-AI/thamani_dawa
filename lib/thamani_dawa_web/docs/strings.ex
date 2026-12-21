defmodule ThamaniDawaWeb.Docs.Strings do
  @moduledoc """
  Every user-facing string on the public developer docs, keyed by the copy deck's keys.

  Source: `copy-deck-partner-api-docs.md` (R2), section "Merged docs strings
  (8 December 2026)", plus the earlier approved home and shell strings. Keep R2's
  keys when a string changes, so the deck and the code stay in step.

  Strings marked `# COPY-PENDING` were written by engineering and still need R2.
  Bracketed strings (`[...]`) are R2's own placeholders and are kept as R2 wrote them.
  `{query}`-style tokens are filled with `t/2`.

  Regenerate the R2 part from the deck rather than editing it by hand.
  """

  @strings %{
    # Home (Direction 3 full scope and Docs UI strings review, approved)
    "home_hero_title" => "Build your integration with the Thamani Dawa Partner API",
    "home_hero_lead" =>
      "Connect your ERP or warehouse system to the Partner API to read master data, request serials, pack shippers and pallets, create orders and shipments, dispatch and receive stock, and follow events and webhooks. Separate quickstarts cover manufacturers and distributors.",
    "home_cta_quickstart" => "Quickstart",
    "home_cta_reference" => "API reference",
    "home_sequence_title" => "Work sequence",
    "home_role_manufacturer" => "Manufacturer",
    "home_role_distributor" => "Distributor",
    "home_reference_title" => "API reference",
    "home_openapi_label" => "OpenAPI file",
    "home_mcp_title" => "AI and MCP",
    "home_mcp_intro" =>
      "Connect an AI agent to the Thamani Dawa MCP server to search these docs and work with your sandbox integration. The server supports OAuth, so Claude, ChatGPT, Codex, Gemini, Grok, Cursor and Claude Code can connect, and it also accepts your Partner API credential as a bearer token from clients that can send request headers. Choose your client below for its setup steps.",
    "home_mcp_auth_line" =>
      "Sign in with OAuth from your agent, or send your Partner API credential as a bearer token in the Authorization header.",
    "home_mcp_docs_label" => "Docs MCP",
    "home_mcp_api_label" => "API MCP",
    "home_mcp_docs_chip" => "no sign-in",
    "home_mcp_api_chip" => "OAuth · tdp_",
    "manufacturer_step_1_title" => "Check master data",
    "manufacturer_step_1_body" =>
      "Read your integration's sites and grants, look up products, and check GTINs and GLNs against GS1.",
    "manufacturer_step_2_title" => "Serialise and pack",
    "manufacturer_step_2_body" =>
      "Request serials for a production lot, then pack them into shippers and pallets.",
    "manufacturer_step_3_title" => "Create orders and dispatch shipments",
    "manufacturer_step_3_body" =>
      "Create an order, attach a shipment manifest and record dispatch once the goods leave.",
    "manufacturer_step_4_title" => "Follow events and webhooks",
    "manufacturer_step_4_body" =>
      "Read the EPCIS events for your sites and get a webhook when a job finishes or a shipment is dispatched.",
    "distributor_row_1_title" => "Check master data",
    "distributor_row_1_body" =>
      "Read your integration's sites and grants, and check GTINs and GLNs against GS1.",
    "distributor_row_2_title" => "Receive and manage stock",
    "distributor_row_2_body" =>
      "List incoming consignments, receive deliveries by SSCC, check stock on hand and request write-offs or supplier returns.",
    "distributor_row_3_title" => "Create orders and dispatch shipments",
    "distributor_row_3_body" =>
      "Create an order, add a shipment of serialised items or import a manifest, and record dispatch once the goods leave.",
    "distributor_row_4_title" => "Follow events and webhooks",
    "distributor_row_4_body" =>
      "Read the EPCIS events for your sites and get a webhook when a job finishes or a shipment is dispatched or cancelled.",
    # Shell (nav names decided in the deck; footer and labels from the canvas)
    "nav_get_started" => "Get started",
    "nav_concepts" => "Concepts",
    "nav_guides" => "Guides",
    "nav_api_reference" => "API reference",
    "nav_ai_mcp" => "AI and MCP",
    "nav_tools" => "Tools and resources",
    "top_manufacturers" => "Manufacturers",
    "top_distributors" => "Distributors",
    "top_developers" => "Developers",
    "top_log_in" => "Log in",
    "top_search" => "Search",
    "footer_tagline" => "GS1-based traceability for the medicine supply chain.",
    "footer_platform" => "Platform",
    "footer_developers" => "Developers",
    "footer_company" => "Company",
    "footer_legal" => "Legal",
    "footer_create_account" => "Create account",
    "footer_contact" => "Contact",
    "footer_privacy" => "Privacy policy",
    "footer_terms" => "Terms of service",
    "footer_copyright" => "© 2026 Thamani Dawa",
    "status_live" => "Live",
    "copy_label" => "Copy",
    "copied_label" => "Copied",
    # R2, Copy deck "Card CTA" (9 December 2026)
    "integration_card_cta" => "Read the guide",
    "search_tooltip_move" => "Move through the results",
    "search_tooltip_open" => "Open the selected result",
    "search_group_pages" => "Pages",
    "search_group_operations" => "Operations",
    "search_group_webhooks" => "Webhooks",
    "search_group_mcp" => "AI and MCP",
    "search_meta_event_type" => "event type",
    # Docs pages: quickstarts, concepts, guides and reference (Direction 3 full scope;
    # Docs UI strings review sections 1, 3, 6, 7 and 8, approved)
    "manufacturer_quickstart_title" => "Quickstart · Manufacturer",
    "manufacturer_quickstart_intro" =>
      "This quickstart takes a manufacturer integration from a production lot to dispatch. You create a serial batch and read the issued serials, pack serials into a shipper and shippers into a pallet, then create an order and shipment and record dispatch. Serial issuance and packing run as jobs, so each step shows how to check the job result.",
    "manufacturer_quickstart_calls" => "8 calls",
    "manufacturer_qs_step_1_explainer" =>
      "Request serials for a production lot with its GTIN, lot, quantity, dates, ship-from GLN and your batch reference.",
    "manufacturer_qs_step_2_explainer" => "Check the job until serial generation is complete.",
    "manufacturer_qs_step_3_explainer" => "Page through the issued serials, 100 per page.",
    "manufacturer_qs_step_4_explainer" => "Pack the serials for one destination into a shipper.",
    "manufacturer_qs_step_5_explainer" => "Build a pallet from confirmed shipper SSCCs.",
    "manufacturer_qs_step_6_explainer" =>
      "Create a draft order with the destination GLN and expected quantities.",
    "manufacturer_qs_step_7_explainer" =>
      "Attach the packed units to the order as a shipment manifest.",
    "manufacturer_qs_step_8_explainer" =>
      "Record dispatch with the physical event time and the dispatched SSCCs.",
    "distributor_quickstart_title" => "Quickstart · Distributor",
    "section_headers" => "Headers",
    "section_path_parameters" => "Path parameters",
    "section_query_parameters" => "Query parameters",
    "section_body" => "Body",
    "section_response" => "Response",
    "section_errors" => "Errors",
    "section_on_this_page" => "On this page",
    "label_request" => "Request",
    "label_response" => "Response",
    "label_required" => "required",
    "col_name" => "Name",
    "col_type" => "Type",
    "col_constraint" => "Constraint",
    "col_values" => "Values",
    "col_status" => "Status",
    "reference_index_title" => "API reference",
    "reference_index_lead" =>
      "The API reference lists all 61 Partner API operations in 13 groups, grouped by the work they do: 52 are live and 9 are planned. Planned operations are designed and not available yet.",
    "try_sandbox_get_key" => "Get a test key",
    "crumb_get_started" => "Get started",
    # Tools, AI and sandbox pages: headings and labels as shown on the Merged frames
    # (Webhooks 8a6x4xt1Oo, MCP jQIw6oF-gF, Sandbox D_3F9KOZ6O, Changelog 6Jw7DuKBPJ),
    # which match R2's final copy
    "webhooks_page_lead" =>
      "Register an HTTPS endpoint to receive a signed POST when a job finishes, a shipment is dispatched or cancelled, or an EPCIS event's reporting state is confirmed, rejected or unknown. Each request carries a `Thamani-Signature` header with a timestamp and an HMAC-SHA256 signature of the timestamp and body, made with the endpoint's secret. Check the signature before you trust the body. After you rotate the secret, the header carries two `v1` signatures until the overlap ends; accept the request when either matches. Delivery is at least once, and failed deliveries are retried with exponential backoff for about 16 hours before they are marked failed. You can redeliver a failed delivery from the delivery log.",
    "webhooks_section_events" => "Events",
    "webhooks_section_signature" => "Thamani-Signature",
    "webhooks_section_retries" => "Retries",
    "webhooks_section_delivery_log" => "Delivery log",
    "webhooks_col_type" => "type",
    "webhooks_col_status" => "status",
    "webhooks_col_sent_when" => "sent when",
    "webhooks_retry_backoff" => "backoff",
    "webhooks_retry_total" => "total",
    "webhooks_verify_label" => "verify signature",
    "webhooks_redeliver" => "Redeliver",
    "mcp_page_title" => "MCP server",
    "mcp_section_urls" => "Server URLs",
    "mcp_section_auth" => "Authentication",
    "mcp_section_clients" => "Clients",
    "mcp_section_tools" => "Tools",
    "mcp_section_prompts" => "Example prompts",
    "mcp_url_docs" => "Docs MCP",
    "mcp_url_api" => "API MCP",
    "mcp_url_no_signin" => "no sign-in",
    "mcp_url_markdown" => "markdown",
    "mcp_auth_body" =>
      "Sign in with OAuth from your agent, or send your Partner API credential as a bearer token in the Authorization header.",
    "mcp_col_tool" => "tool",
    "mcp_col_args" => "args",
    "mcp_col_operation" => "operation",
    "mcp_col_scope" => "scope",
    "mcp_scope_read" => "read",
    "mcp_scope_write" => "write",
    "mcp_writes_per_integration" => "write tools · enabled per integration",
    "mcp_prompt_1" =>
      "Create a shipment for order ERP-001 with one pallet, SSCC 006164004500000019.",
    "mcp_prompt_2" =>
      "Check the job for serial batch LOT-2026-1208-A and list the serials once it has finished.",
    "mcp_prompt_3" =>
      "Build the request to create a serial batch of 1,200 units for GTIN 06164004500011, lot KTG24A118, as Kitengela Pharmaceuticals Ltd.",
    "mcp_prompt_4" =>
      "Show the delivery log for our webhook endpoint and redeliver any failed delivery.",
    "sandbox_page_title" => "Test and live keys",
    "sandbox_page_lead" =>
      "Every call goes to one base URL. Your key decides what it does: a test key checks and simulates every change, a live key acts for real. Build with a test key, then switch to a live key when your integration works end to end.",
    "sandbox_section_base_urls" => "Base URL and modes",
    "sandbox_section_keys" => "Keys",
    "sandbox_col_gs1" => "GS1",
    "sandbox_gs1_simulated" => "simulated",
    "sandbox_gs1_live" => "live",
    "sandbox_contacts_caption" => "Use the hosts your Thamani Dawa contact gives you.",
    "sandbox_mode_caption" =>
      "Every response carries a thamani-mode header, live or test, and getMe returns mode and test_mode.",
    "sandbox_new_key" => "New key",
    "sandbox_revoke" => "Revoke",
    "sandbox_col_name" => "Name",
    "sandbox_col_prefix" => "Prefix",
    "sandbox_col_credential" => "Credential",
    "sandbox_col_env" => "Mode",
    "sandbox_col_grants" => "Grants",
    "sandbox_col_last_used" => "Last used",
    "changelog_title" => "Changelog",
    "changelog_policy" => "breaking changes · new path version · 6 months overlap",
    "changelog_planned" => "Planned",
    "empty_group_operations" => "No operations in this group yet.",
    "oauth_consent_admin_only" =>
      "Only an organisation admin can approve an agent in production. Ask an organisation admin to connect it, or try it in the sandbox, where any member of your organisation can approve it.",
    "changelog_planned_summary" =>
      "Planned routes let partners push their own serials, packing hierarchies and EPCIS events, decommission serials, unpack or repack logistic units and get labels for them. They also let partners trace one identifier, retry a rejected event and list active recalls.",
    "oauth_consent_client_request" =>
      "{client} wants to connect to the Thamani Dawa Partner API and act as one of your partner integrations.",
    "oauth_consent_signed_in" => "Signed in as {email}",
    "oauth_consent_redirect_label" => "After you choose, you will be sent to {redirect_uri}",
    "oauth_consent_resource_line" => "The agent can reach {resource}",
    "oauth_consent_integration_heading" => "Choose the integration the agent will act as",
    "oauth_consent_integration_option" => "{role} / {namespace}",
    "oauth_consent_cancel" => "Cancel",
    "oauth_consent_read_tools_description" =>
      "Read tools let the agent read data, such as orders, shipments, stock, jobs and events. They are available for every integration.",
    "oauth_consent_write_tools_description" =>
      "Write tools let the agent create and change data, such as orders, shipments, receipts and webhook endpoints. They appear only when MCP writes are turned on for the integration, and dispatch is available in the sandbox only.",
    "oauth_consent_env_sandbox" => "sandbox",
    "oauth_consent_env_production" => "production",
    "oauth_consent_cimd_line" => "Client details from {host}",
    "oauth_consent_option_can_write" => "can write",
    "oauth_consent_option_read_only" => "read only",
    # R2, Merged docs strings: 1. Distributor quickstart, final steps for sign-off
    "distributor_quickstart_intro" =>
      "This quickstart covers receiving and outbound shipments for a distributor integration. You list incoming consignments, receive a delivery by SSCC, check stock, create an order and add a shipment, then record dispatch. To send many orders and shipments at once, use the CSV or JSON import in place of the order and shipment steps.",
    "distributor_quickstart_calls" => "6 calls",
    "distributor_step_1_title" => "List incoming consignments",
    "distributor_step_1_explainer" =>
      "List the consignments addressed to your sites that you have not received yet.",
    "distributor_step_2_title" => "Receive a delivery",
    "distributor_step_2_explainer" =>
      "Receive a delivery of 1 to 100 SSCCs as one goods receipt, or receive an incoming consignment by its ID.",
    "distributor_step_3_title" => "Check stock",
    "distributor_step_3_explainer" =>
      "Read the serialised stock on hand by GTIN, lot and site before you create an order.",
    "distributor_step_4_title" => "Create an order",
    "distributor_step_4_explainer" =>
      "Create a draft order with the ship-from and destination GLNs and the expected GTIN quantities.",
    "distributor_step_5_title" => "Add a shipment",
    "distributor_step_5_explainer" =>
      "Add a shipment of serialised items to the order. The response is 202 with a job. Follow it until allocation_state is confirmed.",
    "distributor_step_6_title" => "Record dispatch",
    "distributor_step_6_explainer" =>
      "Record dispatch with the physical event time and the shipment's confirmed SSCCs.",
    # R2, Merged docs strings: 2a. Status fields
    "status_fields_title" => "Status fields",
    "status_fields_description" =>
      "The three status fields on a shipment and the values each one can take.",
    "status_fields_intro" =>
      "A shipment carries three status fields: allocation_state, physical_state and epcis_state. Each one reports a different part of the work. Read all three, and do not treat one as proof of another.",
    "status_fields_h2_allocation" => "allocation_state: label allocation",
    "status_fields_allocation_body" =>
      "Reports whether the SSCC labels for the shipment have been allocated through GS1. A distributor shipment starts as queued while its job allocates the labels. A manufacturer shipment starts as confirmed, because its units already have SSCCs.",
    "status_fields_allocation_queued" =>
      "The labels are being allocated. Follow the job or poll the shipment.",
    "status_fields_allocation_confirmed" => "All labels are allocated. You can record dispatch.",
    "status_fields_allocation_needs_review" =>
      "A label result could not be confirmed. Do not issue labels again. Reconcile the allocation with your GS1 member account first.",
    "status_fields_allocation_rejected" =>
      "A label request was rejected. The job results give the reason for each parcel.",
    "status_fields_h2_physical" => "physical_state: where the goods are",
    "status_fields_physical_body" =>
      "Reports the shipment's progress from preparation to dispatch, or its cancellation.",
    "status_fields_physical_awaiting_dispatch" =>
      "The shipment is prepared and has not been dispatched.",
    "status_fields_physical_dispatched" =>
      "You recorded dispatch with the physical event time. A dispatched shipment cannot be cancelled.",
    "status_fields_physical_cancelled" =>
      "The shipment was cancelled before dispatch and its reservations were released.",
    "status_fields_h2_epcis" => "epcis_state: event reporting",
    "status_fields_epcis_body" =>
      "Reports where the EPCIS shipping event for the shipment stands. The same field appears on each event returned by `GET /events`.",
    "status_fields_epcis_not_started" =>
      "No shipping event exists yet. You see this before dispatch, and while event reporting is switched off.",
    "status_fields_epcis_queued" => "The event is waiting to be sent.",
    "status_fields_epcis_confirmed" =>
      "The reporting hub stored the event, including when it accepted it for processing (202), already had it (409), or stored it with warnings.",
    "status_fields_epcis_rejected" => "The event was rejected or blocked and was not stored.",
    "status_fields_epcis_unknown" =>
      "Sending failed on temporary errors until the retries ran out, so the event may or may not have reached the hub. Do not assume it was stored; contact support to resubmit it.",
    "status_fields_h2_together" => "Reading the three fields together",
    "status_fields_together_body" =>
      "After you record dispatch, a shipment typically shows the values below. The shipment has left, and its event is queued until the hub confirms it.",
    "status_fields_together_code" =>
      "`\"allocation_state\": \"confirmed\"`, `\"physical_state\": \"dispatched\"`, `\"epcis_state\": \"queued\"`",
    "status_fields_h2_actions" => "What to do with each field",
    "status_fields_actions_1" =>
      "Wait for allocation_state to be confirmed before you record dispatch. Dispatching earlier returns 409 `state_conflict`.",
    "status_fields_actions_2" =>
      "Check physical_state before you cancel. Cancelling while allocation_state is queued returns 409 `allocation_in_progress`, and cancelling a dispatched shipment returns 409 `state_conflict`.",
    "status_fields_actions_3" =>
      "Follow epcis_state to see reporting progress. Subscribe to the `event.confirmed`, `event.rejected` and `event.unknown` webhooks to hear when it changes.",
    # R2, Merged docs strings: 2b. Rate limits
    "rate_limits_title" => "Rate limits",
    "rate_limits_description" =>
      "How many writes each integration can make in a minute, what a 429 response looks like and what to do after one.",
    "rate_limits_intro" =>
      "The Partner API limits how many writes each integration can make in a minute. When you reach the limit, the API returns 429 with a Retry-After header.",
    "rate_limits_h2_write" => "The write limit",
    "rate_limits_write_body" =>
      "The default limit is 600 writes a minute for each integration. Every credential under the integration shares the count, and the count starts again at the beginning of each clock minute.",
    "rate_limits_h2_counts" => "What counts",
    "rate_limits_counts_body" =>
      "A write counts when it creates or changes something under a new Idempotency-Key. A replay of an earlier request with the same key and body returns the original result and does not count.",
    "rate_limits_h2_429" => "When you reach the limit",
    "rate_limits_429_body" =>
      "The API returns 429 with the error code `rate_limited`. The Retry-After header gives the number of seconds until the next minute starts. Wait that long, then send the request again with the same Idempotency-Key.",
    "rate_limits_429_code" =>
      "`HTTP/1.1 429 Too Many Requests`, `Retry-After: 23`, body `{\"error\":{\"code\":\"rate_limited\",\"message\":\"The integration reached its write limit.\",\"request_id\":\"request-id\",\"details\":{}}}`",
    "rate_limits_429_note" => "The Retry-After value in the example is a sample.",
    "rate_limits_h2_size" => "Request size and import limits",
    "rate_limits_size_body" =>
      "A request body can be up to 1 MiB by default. A larger request returns 413 `request_too_large`. An import can hold up to 10,000 CSV rows or 2,000 JSON entries. A distributor manifest can hold up to 100 parcels and 2,000 items. Lists return up to 100 items a page.",
    "rate_limits_h2_mcp" => "MCP servers",
    "rate_limits_mcp_body" =>
      "The docs MCP server and the API MCP server each allow 60 requests a minute from one client IP address by default. Over the limit they return 429 with a Retry-After header. Calls that the API MCP server makes to the Partner API also count against the write limit above.",
    "rate_limits_h2_gs1" => "GS1 limits (hold until confirmed)",
    "rate_limits_gs1_body" =>
      "[GS1 serial and SSCC quotas are not set in the repo. SPEC.md lists them as an open question.]",
    # R2, Merged docs strings: 2c. Versioning
    "versioning_title" => "Versioning",
    "versioning_description" =>
      "How the Partner API is versioned and what to expect when it changes.",
    "versioning_intro" =>
      "The Partner API puts its version in the path. Every request today goes to `/partner/v1`.",
    "versioning_h2_path" => "The version in the path",
    "versioning_path_body" =>
      "The base path is `/partner/v1`. The OpenAPI document at `/openapi.yaml` carries its own document version, which is 1.0.0.",
    "versioning_h2_additive" => "Additive changes",
    "versioning_additive_body" =>
      "Additive changes, such as a new operation, are released in the current version. Write your client to ignore fields it does not recognise, and handle an error code it does not know by its HTTP status.",
    "versioning_h2_breaking" => "Breaking changes",
    "versioning_breaking_body" =>
      "A breaking change needs a new version, for example `/partner/v2`. The earlier version keeps running alongside it for 6 months.",
    "versioning_h2_planned" => "Planned operations",
    "versioning_planned_body" =>
      "Operations marked Planned are designed and not available yet. A call to one returns 404 until it is released. The changelog lists each operation when it ships.",
    "versioning_h2_notice" => "How you hear about changes (hold until confirmed)",
    "versioning_notice_body" =>
      "[The channel and lead time for deprecation notices are not set in the repo.]",
    # R2, Merged docs strings: 3. Sandbox table captions
    "sandbox_envs_caption" => "Live and test keys share the base URL.",
    "sandbox_envs_col_environment" => "Key",
    "sandbox_envs_col_base_url" => "What a change does",
    "sandbox_envs_col_keys" => "Keys",
    "sandbox_envs_row_sandbox_url" =>
      "Test and live keys use the same base URL, ending in `/partner/v1`.",
    "sandbox_envs_row_production_url" =>
      "Test and live keys use the same base URL, ending in `/partner/v1`.",
    "sandbox_envs_row_sandbox_keys" => "Test keys start with td_test_.",
    "sandbox_envs_row_production_keys" => "Live keys start with td_live_.",
    "sandbox_keys_label" => "Sample data",
    "sandbox_keys_caption" =>
      "Sample data. The keys in this table are examples for this page and do not work.",
    "sandbox_keys_col_key" => "Key",
    "sandbox_keys_col_role" => "Role",
    "sandbox_keys_col_created" => "Created",
    "sandbox_keys_col_status" => "Status",
    "sandbox_keys_note" =>
      "A key is shown in full once, when it is created. Revoking a key stops it working from that moment.",
    "sandbox_data_caption" =>
      "Test calls read your real products, sites and shipments. A change is validated like a live one and returns the real response, but nothing is saved, nothing is sent to GS1 Kenya and nothing is charged. SSCCs and serials in test responses use the made-up company prefix 6160000 and are not real GS1 numbers.",
    "sandbox_reset_note" =>
      "An organisation admin can also turn on Test mode on the Partner API page in the portal. While it is on, every call for that account is a test call, live keys and AI agents included, and no live key can be generated. Other accounts are not affected.",
    "sandbox_webhooks_caption" =>
      "Deliveries to this endpoint and their state: pending, delivered or failed.",
    "sandbox_sample_request_caption" =>
      "Sample request. Set `TD_API_KEY` to a test key before you run it: it checks and simulates every change without saving anything.",
    # R2, Merged docs strings: 4. Response captions
    "response_example_caption" => "Example response. The values are sample data.",
    "response_headers_caption" => "Response headers",
    "response_200" =>
      "200 OK. A read, a dispatch, or a request that matched an existing reference.",
    "response_201" =>
      "201 Created. The resource was created. The Location header gives its path.",
    "response_202" => "202 Accepted. The work is queued. Follow the Location header to the job.",
    "response_400" =>
      "400 Bad request. The body is malformed, or the Idempotency-Key header is missing or invalid.",
    "response_401" =>
      "401 Unauthorized. The credential is missing, invalid, inactive or revoked.",
    "response_403" =>
      "403 Forbidden. The credential does not have the grant this operation needs.",
    "response_404" => "404 Not found. The resource or site is not available to this credential.",
    "response_409" =>
      "409 Conflict. The Idempotency-Key was used for a different request, or the request conflicts with the current state or stock.",
    "response_413" => "413 Payload too large. The request is over the size or row limits.",
    "response_422" =>
      "422 Unprocessable. A field or row failed validation. `details.fields` names each one.",
    "response_429" =>
      "429 Too many requests. The integration reached its write limit. Wait for the Retry-After interval.",
    "response_503" =>
      "503 Service unavailable. GS1 could not be reached. Retry later with the same request.",
    "response_error_envelope_caption" => "Every error uses this envelope.",
    # R2, Merged docs strings: 5. Cmd-K search
    "search_placeholder" => "Search guides and API operations",
    "search_open_hint_mac" => "⌘ K",
    "search_open_hint_other" => "Ctrl K",
    "search_hint_navigate" => "↑ ↓ to move",
    "search_hint_open" => "Enter to open",
    "search_hint_close" => "Esc to close",
    "search_hint_filter" => "Tab cycles through All, Pages and API",
    "search_filter_all" => "All",
    "search_filter_pages" => "Pages",
    "search_filter_api" => "API",
    "search_initial_state" => "Type to search the guides and the API reference.",
    "search_empty_title" => "No results for \"{query}\"",
    "search_empty_body" =>
      "Check the spelling, or search for an operation name such as createOrder or a field name such as epcis_state.",
    "search_empty_action" => "Clear search",
    "search_aria_label" => "Search the documentation",
    # R2, Merged docs strings: 6. Planned operations notice and "Try in sandbox"
    "planned_badge" => "Planned",
    "planned_notice_title" => "This operation is planned",
    "planned_notice_body" =>
      "It is designed and not available yet. A call to it returns 404 until it is released. The request and response below show the intended shape and can change before release.",
    "planned_notice_short" => "Planned. Not available yet.",
    "planned_group_note" => "Operations marked Planned are not available yet.",
    "try_sandbox_label" => "Copy request",
    "try_sandbox_tooltip" => "Copy this sample request with the API host filled in.",
    "try_sandbox_toast_success" => "Request copied. Set TD_API_KEY to a test key, then run it.",
    "try_sandbox_toast_error" =>
      "The request could not be copied. Select it and copy it by hand.",
    "try_sandbox_disabled_tooltip" => "Planned operations cannot be tried yet.",
    # R2, Merged docs strings: 7. Mobile menu
    "mobile_menu_open" => "Open menu",
    "mobile_menu_close" => "Close menu",
    # R2, Copy deck "Theme switch and mobile menu labels (9 December 2026)"
    "theme_switch_label" => "Appearance",
    "theme_option_system" => "System",
    "theme_option_light" => "Light",
    "theme_option_dark" => "Dark",
    "mobile_menu_title" => "Menu",
    "mobile_menu_search" => "Search docs",
    "mobile_menu_section_get_started" => "Get started",
    "mobile_menu_section_concepts" => "Concepts",
    "mobile_menu_section_guides" => "Guides",
    "mobile_menu_section_api_reference" => "API reference",
    "mobile_menu_section_ai_mcp" => "AI and MCP",
    "mobile_menu_section_tools" => "Tools and resources",
    "mobile_toc_label" => "On this page",
    "mobile_skip_link" => "Skip to content",
    # R2, Merged docs strings: 8. 404 page and empty states
    "not_found_code" => "404",
    "not_found_title" => "Page not found",
    "not_found_body" => "This page does not exist or has moved. Open one of the pages below.",
    "not_found_link_home" => "Docs home",
    "not_found_link_quickstart" => "Quickstart",
    "not_found_link_reference" => "API reference",
    "not_found_link_changelog" => "Changelog",
    "not_found_link_search" => "Search the docs",
    "not_found_operation_title" => "Operation not found",
    "not_found_operation_body" =>
      "This operation is not in the API reference. Search for it by name, or browse the reference.",
    "empty_search_title" => "No results for \"{query}\"",
    "empty_search_body" =>
      "Check the spelling, or search for an operation name such as createOrder.",
    "empty_changelog_title" => "No changelog entries yet",
    "empty_changelog_body" =>
      "Changes to the Partner API are listed here when they are released.",
    "empty_changelog_filtered_title" => "No entries match this filter",
    "empty_changelog_filtered_action" => "Show all entries",
    "empty_webhook_deliveries_title" => "No deliveries yet",
    "empty_webhook_deliveries_body" =>
      "Deliveries to this endpoint appear here after an event is sent. You can redeliver a failed delivery from this list.",
    "empty_webhook_endpoints_title" => "No endpoints registered",
    "empty_webhook_endpoints_body" => "Register an HTTPS endpoint to receive signed events.",
    "empty_keys_title" => "No keys yet",
    "empty_keys_body" => "Select New key to create one.",
    "empty_operations_title" => "No operations match these filters",
    "empty_operations_action" => "Clear filters",
    # R2, Merged docs strings: 9. Changelog RSS feed
    "rss_title" => "Thamani Dawa Partner API changelog",
    "rss_description" =>
      "Changes to the Thamani Dawa Partner API: operations added, operations changed and planned work, listed as they are released.",
    "rss_item_title_pattern" => "{date}: {entry title}",
    "rss_link_label" => "Subscribe with RSS",
    "rss_link_aria_label" => "Subscribe to the changelog with RSS",
    # R2, Merged docs strings: 10. MCP clients, OAuth consent and client registration
    "mcp_server_docs_label" => "Docs server. Reads these docs. No sign-in.",
    "mcp_server_api_label" => "API server. Calls the Partner API as one of your integrations.",
    "mcp_server_sandbox_label" => "Sandbox API server. The same, against the sandbox.",
    "mcp_signin_oauth" => "OAuth",
    "mcp_signin_oauth_or_key" => "OAuth or Partner API credential",
    "mcp_client_claude_button" => "Connect Claude",
    "mcp_client_claude_signin" => "OAuth",
    "mcp_client_claude_note" =>
      "In Customize, open Connectors, add a custom connector with the API MCP URL, choose OAuth and set the OAuth client to automatic registration.",
    "mcp_client_chatgpt_button" => "Connect ChatGPT",
    "mcp_client_chatgpt_signin" => "OAuth",
    "mcp_client_chatgpt_note" =>
      "Under Plugins, add a custom MCP server with the API MCP URL and choose OAuth.",
    "mcp_client_codex_button" => "Connect Codex",
    "mcp_client_codex_signin" => "OAuth or Partner API credential",
    "mcp_client_codex_note" =>
      "Add the server with `codex mcp add` and the API MCP URL, then run `codex mcp login thamani-dawa`. To use your credential instead, set `bearer_token_env_var`.",
    "mcp_client_gemini_button" => "Connect Gemini",
    "mcp_client_gemini_signin" => "OAuth or Partner API credential",
    "mcp_client_gemini_note" =>
      "In the Gemini CLI settings, add the server with `httpUrl` set to the API MCP URL, then run `/mcp auth thamani-dawa`. To use your credential instead, add an Authorization header.",
    "mcp_client_grok_button" => "Connect Grok",
    "mcp_client_grok_signin" => "OAuth",
    "mcp_client_grok_note" =>
      "At grok.com/connectors, choose New Connector, then Custom, and enter the public HTTPS API MCP URL.",
    "mcp_client_cursor_button" => "Connect Cursor",
    "mcp_client_cursor_signin" => "OAuth or Partner API credential",
    "mcp_client_cursor_note" =>
      "Add the server to `.cursor/mcp.json` with the API MCP URL. An entry with only the URL signs in with OAuth. To use your credential instead, add an Authorization header.",
    "mcp_client_claude_code_button" => "Connect Claude Code",
    "mcp_client_claude_code_signin" => "OAuth or Partner API credential",
    "mcp_client_claude_code_note" =>
      "Run `claude mcp add --transport http thamani-dawa` with the API MCP URL, then `claude mcp login thamani-dawa`. To use your credential instead, add an Authorization header.",
    "mcp_hosted_note" =>
      "Claude, ChatGPT and Grok connect from their own servers, so the MCP URL must be reachable over the public internet with HTTPS.",
    "mcp_writes_note" =>
      "The agent sees only the operations your integration's role and grants allow. Write tools appear only when the integration has MCP writes turned on, and dispatchShipment is available in the sandbox only.",
    "oauth_consent_title" => "Connect an AI agent",
    "oauth_consent_note" =>
      "When you allow access, the agent acts as the partner integration you choose. It can use only the operations that integration's role and grants allow, and it can change data only if the integration has MCP writes turned on. In production, only organisation admins can approve a connection. In the sandbox, any member of your organisation can.",
    "oauth_consent_tokens_note" =>
      "Access tokens last 10 minutes and work for one MCP URL. Refresh tokens last 30 days and are replaced each time they are used.",
    "oauth_consent_no_integrations" =>
      "There is no active partner integration you can authorise.",
    "oauth_consent_allow" => "Allow",
    "oauth_consent_deny" => "Deny",
    "client_registration_title" => "Client registration",
    "client_registration_note" =>
      "MCP clients register themselves with dynamic client registration at `/oauth/register` on the Thamani Dawa app host. Registration needs 1 to 10 redirect URIs, each HTTPS or HTTP on localhost, and the client is a public client with no secret. The server requires PKCE with S256.",
    "client_registration_discovery" =>
      "A request to `/mcp` without credentials returns 401 with a link to the protected-resource metadata. That metadata names the authorisation server, and its own metadata lists the register, authorise and token endpoints.",
    "client_registration_cimd_if_supported" =>
      "The server also supports Client ID Metadata Documents, alongside dynamic client registration.",

    # Reference card count labels (copy deck, 9 December 2026)
    "count_operations_one" => "1 operation",
    "count_operations_other" => "{n} operations",
    "count_tools_one" => "1 tool",
    "count_tools_other" => "{n} tools",
    "count_events_one" => "1 event",
    "count_events_other" => "{n} events",

    # Docs hero image alt text (copy deck, 9 December 2026)
    "hero_image_alt" =>
      "Isometric line drawing of cartons stacked on a pallet with a tray. One carton is lifted out and highlighted in green."
  }

  @doc "Every key, for tests."
  def keys, do: Map.keys(@strings)

  @doc "The string for `key`. Raises on an unknown key so a typo fails loudly."
  @spec t(String.t()) :: String.t()
  def t(key) when is_map_key(@strings, key), do: Map.fetch!(@strings, key)
  def t(key), do: raise(ArgumentError, "unknown docs string #{inspect(key)}")

  @doc ~S|Fills `{name}` tokens: `t("search_empty_title", query: "x")`.|
  @spec t(String.t(), keyword()) :: String.t()
  def t(key, bindings) do
    Enum.reduce(bindings, t(key), fn {name, value}, acc ->
      String.replace(acc, "{#{name}}", to_string(value))
    end)
  end

  @doc """
  A count with its unit: `count(:operations, 7)` is "7 operations" and
  `count(:tools, 1)` is "1 tool". The singular form is used only when `n` is 1.
  """
  @spec count(:operations | :tools | :events, non_neg_integer()) :: String.t()
  def count(unit, n) when unit in [:operations, :tools, :events] and is_integer(n) and n >= 0 do
    form = if n == 1, do: "one", else: "other"
    t("count_#{unit}_#{form}", n: n)
  end

  @doc "The string as safe HTML, with `backtick` spans rendered as <code>."
  def html(key, bindings \\ []) do
    key
    |> t(bindings)
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
    |> then(&Regex.replace(~r/`([^`]+)`/, &1, "<code>\\1</code>"))
    |> Phoenix.HTML.raw()
  end
end
