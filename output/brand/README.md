# Thamani Dawa brand and developer handoff

Artifact date: 15 December 2026. Status: design and source handoff, not production implementation.

## Doop libraries

- [Mobile brand: store, sidebar promotion and welcome](https://doop.design/c/LQFIZlhE35?page=PYTsB_mxN7)
- [Play the four-step welcome](https://doop.design/c/LQFIZlhE35/proto?page=PYTsB_mxN7)
- [Brand templates: corporate documents, email and PDF export](https://doop.design/c/LQFIZlhE35?page=OTgR3XKDpS)
- [Developer platform, MCP and agent-accountability proposal](https://app.notion.com/p/437c34053a1f81e191b1ea4c7471bc55) - private Notion draft; shared-review destination remains unresolved.

The former Sidebar app promo page was merged into the existing Store listing page. All ten sidebar frames were moved without recreating them; all original store assets, frame IDs, comments and versions were preserved. The consolidated page is named Mobile brand · Store, promotion and onboarding.

## Welcome prototype

1. Know every pack: scan product, batch and serial.
2. Pack with confidence: counts and shipper/pallet packing.
3. Keep deliveries moving: receive and dispatch traceable stock.
4. Ready for your next shift: unchecked mandatory acceptance; sign-in action becomes available only after checking it.

The accepted and unaccepted screens are two states of step 4, not five onboarding steps. Every Skip tour goes to unaccepted step 4. Only the accepted state links to the existing mobile sign-in frame. Policy links point to GS1 Kenya Terms (https://www.gs1kenya.org/terms) and the privacy URL linked by that official Terms page (https://gs1kenya.org/privacy/policy). The privacy target could not be fetched with the web tool; recheck availability before production release. No Thamani-specific legal policy was authored.

Production must persist accepted policy version/URL and timestamp and bind acceptance to the signed-in user. Enforce current policy acceptance before protected app use. Preserve the state when returning from external policy pages; do not conflate required terms with optional marketing consent. The mockup itself is not a backend gate.

## Corporate document templates

Seven reusable US Letter sample templates: invoice, quotation, payment receipt, official letter, service/handover report, credit note and account statement. Current corporate system follows the selected invoice reference with Brand Reference Header, Metadata, Party and Footer components. Use compact Inter Regular/Medium/SemiBold: 24px title, 18px key line, 12px body and 10px table/footer at 816 x 1056. The email system was not changed. Values are illustrative; replace issuer details, approved commercial values, payment instructions and tax treatment before issue. Finance samples are not statutory/eTIMS documents.

The exported seven-page corporate pack is ../pdf/thamani-dawa-corporate-template-pack.pdf. Text extraction verified every page (829, 1159, 900, 1192, 1066, 985, 961); all pages were rendered for visual review.

## Transactional email

[Source handoff](email/README.md), [ZIP](email-templates.zip). Eight HTML/plain-text pairs cover the five real notifier functions with manufacturer/distributor mobile variants; the password-change notice is explicitly proposed. Doop includes mobile 390px, dark and coverage previews. No emails were sent and no production notifier templates were replaced. Official badges are reused; an approved Apple PNG rendition is still needed for broad email-client compatibility.

## Portable developer documentation

- ../pdf/thamani-dawa-manufacturer-flow-guide.pdf
- ../pdf/thamani-dawa-distributor-flow-guide.pdf
- ../docs/thamani-dawa-manufacturer-flow-guide.md
- ../docs/thamani-dawa-distributor-flow-guide.md
- ../docs/pdf-export-design-notes.md

Each guide is four pages with selectable text, live operation IDs and source links. Keep Markdown/OpenAPI alongside PDFs for agents. Never embed credentials, raw patient data, or private request logs in public exports. Runtime PDF export remains to be implemented.

## Review

All new root screens and the email/export screens were screenshot-reviewed. Checked fit, spacing, hierarchy, contrast, alignment, authentic logo use and component reuse. Welcome interactions were inspected: Skip -> step 4; unchecked -> checked; accepted -> sign-in; unaccepted has no sign-in navigation. Corporate footer and consent layout measurements reported no problems. Preserve these checks when content changes.

See manifest.json for exact frame IDs and links. This task created artifacts under output/ and changed Doop/Notion only; it did not implement the proposed developer console, MCP analytics, legal gate or email/PDF runtime changes.


Corporate hierarchy revision: 15 December 2026. All seven Doop frames keep their original IDs and prior designs remain in version history. Final screenshots and footer bounds were checked; the PDF was regenerated and all pages retain selectable text.

Selected invoice base revision: all seven corporate documents now follow the user-selected Invoice-PPG37Q5K-0010 reference. The original is preserved at https://doop.design/c/LQFIZlhE35?frame=KJh-_UQAhd . Corporate frames remain editable, retain their IDs and use the reference type scale, 40px margins, metadata rail, issuer/recipient columns, restrained ledger and page footer. Layout and text extraction verified for the regenerated seven-page PDF.
