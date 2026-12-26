defmodule ThamaniDawaWeb.UserManual do
  @moduledoc """
  Content of the in-app user manual (`ThamaniDawaWeb.UserManualLive`), one
  list of sections per portal. Screenshots live in `priv/static/images/manual`.
  """

  @shots "/images/manual"

  def intro(:manufacturer) do
    "How to run serialisation, packing and dispatch in Thamani Dawa, and how the portal connects to the mobile app, GS1 Kenya and TNT reporting."
  end

  def intro(:distributor) do
    "How to receive, store and ship stock in Thamani Dawa, and how the portal connects to the mobile app, GS1 Kenya and TNT reporting."
  end

  def intro(:headquarters) do
    "How administrators run the whole organisation from Headquarters: sites, people, reporting, billing, and how to connect your own systems through the Partner API."
  end

  def sections(:headquarters) do
    [
      %{
        id: "how-it-fits",
        title: "What Headquarters is",
        summary: "The organisation-wide view for administrators.",
        paragraphs: [
          "Headquarters is the first entry in the site picker at the top of the sidebar. It is shown only to administrators. Choose it to manage things that belong to the whole organisation rather than one site: sites, the web team, roles, TNT reporting, billing, org settings and the Partner API.",
          "Day-to-day work such as products, receiving, packing and shipping happens at an individual site. Pick a site in the same picker to open it. Products and Receiving are not shown in Headquarters: receive goods at the warehouse site that takes the delivery."
        ],
        steps: [
          "Add each warehouse or factory under Sites, with its GLN.",
          "Invite your web team and give each person a role and the sites they work at.",
          "Add your GS1 Kenya member API key in Org settings.",
          "If you run an ERP or warehouse system, connect it under Partner API.",
          "Switch to a site in the site picker to start daily work."
        ]
      },
      %{
        id: "dashboard",
        title: "Dashboard",
        summary: "Activity across every site.",
        path: "/org/dashboard",
        paragraphs: [
          "The Headquarters dashboard summarises activity across all your sites. Choose an individual site to view Products and manage its inventory."
        ]
      },
      %{
        id: "sites",
        title: "Sites",
        summary: "Your warehouses, factories and offices.",
        path: "/org/sites",
        paragraphs: [
          "Each site has a name, an address and a GLN, the GS1 number that identifies the location. A site needs a GLN before stock can be shipped from it or an integration can act from it.",
          "A contract manufacturing site uses the factory's own GLN. When you save it, Thamani Dawa registers that GLN with GS1 Kenya under your GS1 account, so GS1 can issue shipper and pallet SSCCs that ship from the factory. The factory keeps its GLN; the registration only lets your account ship from it. Until GS1 confirms, the site shows Not registered with GS1 and GS1 refuses SSCCs from it. Thamani Dawa retries every 15 minutes, or open the site and choose Register with GS1. Registration needs your GS1 member API key and GS1 approval for Create shipper SSCC."
        ]
      },
      %{
        id: "team",
        title: "Web team and roles",
        summary: "Who can sign in to the portal, and what they can do.",
        path: "/org/team",
        paragraphs: [
          "Invite people from Web team using Invite staff. Enter their name and email, choose one or more roles, then select their sites. Admins automatically have access across all sites. If access roles have been configured, select them below the site access section before choosing Send invite. Roles and permissions lists what each role may do. Mobile app users are managed separately, from Mobile users at each site."
        ]
      },
      %{
        id: "tnt",
        title: "TNT reporting",
        summary: "Track-and-trace events for every site.",
        path: "/org/epcis",
        paragraphs: [
          "Every receive, pack and ship step is sent as an EPCIS event to the national track-and-trace system. In Headquarters you see events from all sites; use the site filter to narrow them down."
        ]
      },
      %{
        id: "settings",
        title: "Org settings and pricing",
        summary: "GS1 connection, billing and tokens.",
        path: "/org/settings",
        paragraphs: [
          "Org settings holds your GS1 Kenya member API key and organisation details. Pricing shows your plan and GS1 token usage."
        ]
      },
      %{
        id: "partner-api",
        title: "Partner API: connect your own systems",
        summary: "Let your ERP or warehouse system read and update Thamani Dawa directly.",
        path: "/org/partner-api",
        paragraphs: [
          "The Partner API lets your own software, such as an ERP or a warehouse management system, create orders, prepare and dispatch shipments, receive deliveries and read stock without anyone retyping data into the portal. You do not need it to use the portal or the mobile app.",
          "Open Partner API in the Headquarters sidebar. It requires the integrations permission. The page has five tabs: Integrations and keys (your connected systems and their keys), Getting started (what the API is and the words used on the page), Permissions (what each permission allows, in plain language), Usage and billing (GS1 token usage) and API reference (the developer documentation)."
        ],
        steps: [
          "Choose New integration. Give it a short name for the system, such as sap-erp, choose whether it acts as a manufacturer or distributor, tick the sites it may act from, and untick any permissions it does not need.",
          "Choose Create and generate test key. Copy the key shown: it is displayed only once. Give it to your developer with the API reference.",
          "Your developer builds against your real data with the test key. Anything a test key creates or changes is only checked and simulated: nothing is saved, sent to GS1 Kenya or charged.",
          "When a complete test shipment works, choose Generate live key on the integration and swap it in. A live key does everything for real and uses your GS1 tokens.",
          "Revoke keys you no longer use. Requests with a revoked key fail immediately."
        ],
        terms: [
          {"Integration",
           "One connected system. It has a name, a role, the sites it may act from and its permissions. Disable it to stop all its keys at once."},
          {"Test key",
           "Starts with td_test_. Reads real data; writes are simulated and never charged."},
          {"Live key",
           "Starts with td_live_. Acts for real and uses GS1 tokens. Keys created before December 2026 start with tdp_ and are live keys."},
          {"Test mode",
           "A switch at the top of Integrations and keys. While on, every call for your account is a test call, even with a live key, and Generate live key is hidden. Each change is recorded in the audit log."},
          {"Permissions",
           "What an integration may do, such as Read stock or Dispatch shipments. The Permissions tab explains each one."},
          {"Webhooks",
           "Messages Thamani Dawa sends to your system when something happens. Choose Webhooks on an integration to add an HTTPS endpoint, pick events, send a test and see deliveries."}
        ]
      },
      %{
        id: "partner-api-developers",
        title: "Partner API: notes for your developer",
        summary: "The technical contract, in brief.",
        path: "/docs/reference",
        paragraphs: [
          "Send HTTPS requests to the address shown on Partner API, under the /partner/v1 base path, with Authorization: Bearer YOUR_API_KEY and Content-Type: application/json. Keep the key on a server; never put it in a browser, mobile app or shared document. Keep GTINs, GLNs, SSCCs and serials as strings so leading zeros survive.",
          "Begin with getMe and listLocations to confirm the role and approved sites. getMe returns mode: test and test_mode: true while test mode is on, and every response carries the thamani-mode header.",
          "Persist an idempotency key for each intended write and retry a timed-out request with the same key and payload. A 202 response means accepted work: poll getJob and inspect listJobResults before continuing. Preparing a manifest does not dispatch physical goods; call dispatchShipment only when goods leave.",
          "Verify webhook signatures with the signing secret shown once when the endpoint is saved. Rotating a secret keeps the old one working for 24 hours.",
          "The full reference is at /docs/reference (press Ctrl K or Cmd K to search) and the machine-readable contract at /developers/openapi.yaml. Agree site mappings, product identifiers and a complete test shipment with your onboarding team before going live."
        ]
      },
      %{
        id: "help",
        title: "Getting help",
        paragraphs: [
          "Use the search bar at the top of any page (Cmd+K or Ctrl+K) to jump to a page or record. If you are stuck, contact the Thamani Dawa team from the Contact page and tell us which page you were on."
        ]
      }
    ]
  end

  def sections(:manufacturer) do
    [
      %{
        id: "how-it-fits",
        title: "How it all fits together",
        summary: "The journey of a pack from the production line to your customer.",
        paragraphs: [
          "Select an individual site in the site picker to open Products. Products is not shown in Headquarters, the organisation-wide view. Thamani Dawa gives every pack you make a GS1 identity and records each move it makes. The web portal is where your office team sets up products, issues serials, reviews packing and dispatches shipments. The mobile app is what your line and warehouse staff use to scan packs into shippers and pallets."
        ],
        steps: [
          "Register your products (GTINs) and link your GS1 Kenya member API key.",
          "Create a batch and generate DataMatrix serials for it. Print and apply the labels on the line.",
          "Pack serialised units into shippers, then group shippers onto pallets (aggregation). Each shipper and pallet gets an SSCC.",
          "Create a shipment for a customer. The mobile team packs it, and you approve it.",
          "Dispatch the shipment. Thamani Dawa sends the shipping event to TNT reporting, and your distributor sees it as incoming stock."
        ]
      },
      %{
        id: "dashboard",
        title: "Dashboard",
        summary: "Your starting point after you sign in.",
        path: "/manufacturer",
        image: "#{@shots}/manufacturer-dashboard.png",
        paragraphs: [
          "The dashboard shows how many GTINs, batches, serials and SSCCs your organisation has, your GS1 serialisation balance, activity over the last 30 days, and the shipments waiting for you. If the balance card says \"Balance unavailable\", add your GS1 member API key in Org settings."
        ]
      },
      %{
        id: "products",
        title: "Products",
        summary: "The GTINs registered to your organisation.",
        path: "/manufacturer/products",
        image: "#{@shots}/manufacturer-products.png",
        paragraphs: [
          "Every product you serialise is listed here by name and GTIN. Open a product to see its batches, the serials issued for it and its SSCCs. From a product you can generate new serials for a batch."
        ]
      },
      %{
        id: "batches",
        title: "Batches and serials",
        summary: "Every batch you have issued DataMatrix serials for.",
        path: "/manufacturer/batches",
        image: "#{@shots}/manufacturer-batches.png",
        steps: [
          "Open a product and choose Generate serials.",
          "Enter the batch number, expiry date and how many serials you need. Thamani Dawa requests them from GS1 Kenya and uses your serialisation balance.",
          "Print the labels (one per serial) and apply them on the line.",
          "Open the batch to follow its serials, shippers, packing progress and reporting."
        ],
        paragraphs: [
          "On the batch's Shippers tab, Print all shipper labels prints a label for every shipper in one go, and Shippers and serials downloads an Excel file listing each shipper SSCC with its serials and pallet SSCC.",
          "Printed and saved labels are named after their SSCC, for example Shipper-SSCC-<code> or Pallet-SSCC-<code>, so each saved PDF or SVG is easy to find.",
          "On a product's serials page, the Export menu's Labels section covers every serial in the batch, however large: SVG sheet saves one file with all the labels, ZIP of label SVGs saves one SVG file per serial (batches over 50,000 serials download as several ZIP parts), and Print serial labels prints one 50 x 25 mm label per serial. If any serial could not be loaded, nothing is saved or printed and you are asked to try again, so you never get a partial set."
        ]
      },
      %{
        id: "aggregation",
        title: "Aggregation",
        summary: "Pack serialised units into shippers, then group shippers onto pallets.",
        path: "/manufacturer/aggregations",
        image: "#{@shots}/manufacturer-aggregation.png",
        steps: [
          "Choose a batch that is ready to pack.",
          "In Edit shipment details, set the destination and units per shipper. If you can ship from more than one manufacturing site, including contract manufacturing sites, choose the one the shippers leave from under Ship from. The batch remembers your choice.",
          "Scan a shipper label, then every serial you put in it, using the mobile app or a scanner on this page. A shipper is saved once all its serials are scanned.",
          "To pack a batch without scanning, for example when its labels are printed later, open the Unpacked serials tab and choose Pack in groups. Enter how many serials go in each shipper. Thamani Dawa packs the unpacked serials in serial order, one GS1 shipper SSCC per group, and the last shipper holds the balance. For example, 20,000 serials in groups of 100 make 200 shippers.",
          "Use Build a pallet to group completed shippers that go to the same place. GS1 issues an SSCC for each pallet.",
          "Print the pallet and shipper logistic labels."
        ],
        paragraphs: [
          "If a pack's label will not scan, use Add without scanning. Manual adds are marked on the shipper.",
          "Pack in groups runs in the background, so you can leave the page. A progress bar shows how many shippers have been created, and each new shipper appears on the Shippers tab, where View lists the serials inside it. Serials already in an open scan or mobile shipper are left out. While it runs, no other shippers can be created for that batch on the web or in the mobile app. Choose Stop to end it early: shippers already created stay, and the rest stay unpacked. If GS1 is unavailable, Thamani Dawa retries. If GS1 refuses a shipper, packing stops and shows the reason; fix it, then choose Pack the rest."
        ]
      },
      %{
        id: "inventory",
        title: "Inventory",
        summary: "Batches, shippers and pallets in your manufacturing stock.",
        path: "/manufacturer/inventory",
        image: "#{@shots}/manufacturer-inventory.png",
        paragraphs: [
          "Packed stock waits here until you dispatch it. Search by product, batch or SSCC to find where a pack is."
        ]
      },
      %{
        id: "shipments",
        title: "Shipments",
        summary: "Send packed stock to your customers.",
        path: "/manufacturer/shipments",
        image: "#{@shots}/manufacturer-shipments.png",
        steps: [
          "Choose New shipment and pick the customer (ship-to GLN) and order number.",
          "The mobile team finds the shipment by its order number and scans shippers or pallets into it.",
          "Review the draft. Approving it issues any new SSCCs.",
          "Dispatch when the goods leave the plant. This sends the EPCIS shipping event, and the shipment appears in your distributor's Incoming list.",
          "Print the packing list and delivery note from the shipment page."
        ]
      },
      %{
        id: "customers",
        title: "Customers",
        summary: "The distributors and facilities you ship to.",
        path: "/manufacturer/customers",
        image: "#{@shots}/manufacturer-customers.png",
        paragraphs: [
          "Search for a customer's GLN in the GS1 registry, then save the name your team uses. Shipments use the verified GLN as their destination, so the receiving warehouse can find them."
        ]
      },
      %{
        id: "simulator",
        title: "Simulator",
        summary:
          "Follow a sample shipment from serial generation to the patient, with every label, scan and track-and-trace event, before you use any tokens.",
        path: "/manufacturer/simulator",
        paragraphs: [
          "Open Simulator from the sidebar. Pick a product (or the demo product), batch and expiry, then the packing plan: packs per case × cases per pallet × pallets. The total packs and the token cost show beside it.",
          "The scene under the plan shows the whole journey: serials printed at the factory, packs into cases, cases onto a pallet, the truck to the distributor, then on to a pharmacy and the patient. Each place that handles the goods is labelled with its GLN (GS1 Global Location Number): the manufacturer's site, the distributor's warehouse and the pharmacy. On the road the goods have no location, only their SSCC. Under the scene, a key explains the GS1 standards used: GTIN + serial for each pack, SSCC for each case or pallet, GLN for each location, and EPCIS for the events. Each step sends an event up to PPB track and trace, recorded at its GLN (shipping events also name the GLNs they leave from and go to). Play the whole flow runs it step by step; click any step to stop on it.",
          "The six steps are Serials, Pack cases, Build pallet, Ship, Receive and Dispatch. Each shows the real artifact (the label sheet, the case label beside its packs, the pallet label beside its cases, the shipment, the distributor's Receive scan, and Dispatch's two ways out. Because the goods now leave from a new location, the distributor's GLN, every outgoing shipment is scanned again and gets a new SSCC: ship a whole case still sealed under a new SSCC label, or break bulk into a new, smaller shipper with its own SSCC and label) and, on the right, the event sent to track and trace with its full data. Your steps are marked You.",
          "Every role sees the whole flow, so a manufacturer can try the distributor's Receive scan on their own pallet. On Receive, scan or type any pallet SSCC, case SSCC or pack DataMatrix from the shipment: a pallet or case lists its cases and every pack, and a pack shows its decoded data and where it sits.",
          "Cost estimates the tokens for the shipment at your organization's prices, on Flex and Prepay, with and without VAT, and shows the yearly rate bands.",
          "Click Listen to hear each step read aloud. The voice uses your browser's built-in speech, so it sounds different on each device, and with voice on Play the whole flow waits longer on each step. Click Voice on to stop it.",
          "You can also open the Simulator from Try the simulator on your dashboard. Anyone can try it without an account at thamanidawa.com/simulator, as a manufacturer or a distributor, with the demo product and list prices. Share that link with a colleague or partner who wants to see the flow first.",
          "Nothing in the Simulator is saved, sent to GS1 Kenya or PPB, or charged. Simulated SSCCs and GLNs use the company prefix 6160000, which belongs to no real company, and production receiving refuses them."
        ],
        steps: [
          "Open Simulator from the sidebar and set the product and packing plan.",
          "Click Play the whole flow, or click through the six steps. Click Listen first to hear each step.",
          "On Receive, scan a label to see everything inside it, then check Cost."
        ]
      },
      %{
        id: "mobile-users",
        title: "Mobile users",
        summary: "People who scan and pack with the Thamani Dawa mobile app.",
        path: "/manufacturer/mobile-users",
        image: "#{@shots}/manufacturer-mobile-users.png",
        paragraphs: [
          "Add a mobile user with their name and email. We email them a 4-digit PIN, and they sign in to the app with their username and PIN. Click a PIN to reveal it if someone forgets theirs."
        ]
      },
      %{
        id: "tnt",
        title: "TNT reporting",
        summary: "The track-and-trace events sent on your behalf.",
        path: "/manufacturer/epcis",
        image: "#{@shots}/manufacturer-tnt.png",
        paragraphs: [
          "Every commissioning, packing and shipping step creates an EPCIS event. This page shows each event's status, so you can see what has been reported and retry anything that failed."
        ]
      },
      %{
        id: "email-rules",
        title: "Email rules",
        summary: "Emails we send to your partners and team when work is done.",
        path: "/manufacturer/email-rules",
        image: "#{@shots}/manufacturer-email-rules.png",
        paragraphs: [
          "Start from a common rule, for example \"email the customer the delivery note when a shipment is dispatched\", or build your own. You choose who gets it; we fill in the step, files and wording."
        ]
      },
      %{
        id: "settings",
        title: "Org settings and pricing",
        summary: "Connect GS1 Kenya and manage your plan.",
        path: "/manufacturer/settings",
        image: "#{@shots}/manufacturer-settings.png",
        paragraphs: [
          "Your manufacturer or distributor type comes from the Healthcare Manufacturer or Healthcare Distributor sector registered with GS1 Kenya. On registration, Thamani Dawa selects this type automatically and sets up your first site from your GS1 GLN when there is only one usable location; otherwise choose the correct GLN. Ask GS1 to correct the sector if it is wrong, then sign in with GS1 again. Only the platform superadmin or the personal GS1 operator account can manually correct an organization and selected site. In All users, choose Edit type beside any user, including your own account, select the site and save Manufacturer or Distributor. Platform superadmins can also use Platform > Organizations; the next GS1 sign-in reapplies the GS1 sector. Admins can open Team, edit a member and choose Delete account, then confirm permanent deletion. You cannot delete yourself or the last active admin. Accounts required by historical records must be deactivated instead. The Delete account action is hidden in All users. Team deletion removes only the selected user and keeps organization data. Org settings holds your organisation details, your GS1 member API key and your TNT keys. Without the GS1 key, Thamani Dawa cannot issue serials or SSCCs. To activate Serialisation + Track & Trace on GS1 Kenya, link your organisation using Continue with GS1 Kenya and add your manufacturer TNT/PPB key here. Return to GS1 Kenya Billing and check the connection; activation requires a successful PPB verification, not just a saved key. Pricing shows your plan and token balance."
        ]
      }
    ] ++ connections(:manufacturer)
  end

  def sections(:distributor) do
    [
      %{
        id: "how-it-fits",
        title: "How it all fits together",
        summary: "The journey of stock through your warehouse.",
        paragraphs: [
          "Select an individual site in the site picker to open Products. Products is not shown in Headquarters, the organisation-wide view. Thamani Dawa tracks each pack you hold by its GS1 serial, batch and the SSCC of its shipper or pallet. The web portal is where your office team receives deliveries, manages stock, builds shipments and handles returns. The mobile app is what warehouse staff use to scan goods in and pack orders out."
        ],
        steps: [
          "A manufacturer dispatches a shipment to your GLN. It appears under Receive, Incoming.",
          "Scan the shippers or pallets as they come off the truck and receive them into stock.",
          "Stock shows in Inventory by product and batch.",
          "Create a shipment for a customer. The mobile team packs it, and you approve and dispatch it.",
          "Each step is reported to TNT automatically."
        ]
      },
      %{
        id: "dashboard",
        title: "Dashboard",
        summary: "Your starting point after you sign in.",
        path: "/distributor",
        image: "#{@shots}/distributor-dashboard.png",
        paragraphs: [
          "The dashboard shows shipments waiting for review, stock received and shipments approved over time, and the products you hold most of."
        ]
      },
      %{
        id: "receive",
        title: "Receive",
        summary: "Goods received into your warehouses.",
        path: "/distributor/receiving",
        image: "#{@shots}/distributor-receiving.png",
        steps: [
          "Open the Incoming tab to see consignments manufacturers have dispatched to you and you have not yet received.",
          "Choose Receive stock and scan each shipper SSCC or product barcode as it comes off the truck.",
          "Check the contents against what was sent. Lower the received quantity if anything is missing.",
          "Accept the delivery. Attach the GRN, invoice or other documents if you have them."
        ],
        paragraphs: [
          "If GS1 Kenya doesn't recognise an SSCC, the receipt is marked Needs review so someone can check it."
        ]
      },
      %{
        id: "inventory",
        title: "Inventory",
        summary: "Stock on hand by batch.",
        path: "/distributor/inventory",
        image: "#{@shots}/distributor-inventory.png",
        paragraphs: [
          "See batch numbers, warehouse locations, expiry dates and remaining quantities. Open a batch or case to see the serials in it."
        ]
      },
      %{
        id: "products",
        title: "Products",
        summary: "The products this warehouse distributes.",
        path: "/distributor/products",
        image: "#{@shots}/distributor-products.png",
        paragraphs: [
          "Your catalogue of products by name and GTIN. Open a product to see its warehouse batches.",
          "Choose Add product to add one by GTIN. A generic or brand name and the GTIN are required; price is optional and shows as KES 0 until you set it.",
          "To change a product's name, GTIN, pack contents, category, manufacturer, price or reorder level, open it and choose Edit product."
        ]
      },
      %{
        id: "shipments",
        title: "Shipments",
        summary: "Send stock to pharmacies, hospitals and other customers.",
        path: "/distributor/shipments",
        image: "#{@shots}/distributor-shipments.png",
        steps: [
          "Choose New shipment and pick the customer and order number. To create many at once, use Import shipments with a CSV or XLSX file.",
          "The mobile team finds the shipment by its order number and scans units into shippers. Scanning a received shipper in the app brings in the packs it holds, and more packs can then be scanned into it. A shipper added whole on the web portal can't take extra packs; to change its contents, remove it and scan the packs into a new shipper.",
          "Before approving, check the Shippers & SSCCs tab. A shipper with no units, or a pallet with no shippers, blocks approval: choose Remove on its row to take it off the order. Remove appears only on empty shippers and is gone once the shipment is approved.",
          "Approve the draft. This issues one SSCC per new shipper.",
          "Dispatch when the goods leave. Use Break bulk to split a shipper when a customer orders less than a full case.",
          "Print the packing list and delivery note from the shipment page."
        ]
      },
      %{
        id: "customers",
        title: "Customers",
        summary: "The facilities you supply.",
        path: "/distributor/customers",
        image: "#{@shots}/distributor-customers.png",
        paragraphs: [
          "Save the names you use for customers and verify their destination GLNs with GS1, so shipments go to the right place."
        ]
      },
      %{
        id: "returns",
        title: "Returns",
        summary: "Stock coming back from customers and going back to suppliers.",
        path: "/distributor/returns",
        image: "#{@shots}/distributor-returns.png",
        steps: [
          "Choose which way the stock is going: from a customer, or back to a supplier.",
          "For a customer return, pick the customer and, if you can, the shipment it came from. Receive it, inspect each item, then complete the return.",
          "For a return to a supplier, a draft is created. The mobile team packs it, and you approve it like a shipment."
        ]
      },
      %{
        id: "simulator",
        title: "Simulator",
        summary:
          "Follow a sample shipment from the manufacturer to the patient, and try the Receive scan, before you use any tokens.",
        path: "/distributor/simulator",
        paragraphs: [
          "Open Simulator from the sidebar. Pick a product (or the demo product), batch and expiry, then the packing plan: packs per case × cases per pallet × pallets. The total packs and the token cost show beside it.",
          "The scene under the plan shows the whole journey: serials printed at the factory, packs into cases, cases onto a pallet, the truck to the distributor, then on to a pharmacy and the patient. Each place that handles the goods is labelled with its GLN (GS1 Global Location Number): the manufacturer's site, the distributor's warehouse and the pharmacy. On the road the goods have no location, only their SSCC. Under the scene, a key explains the GS1 standards used: GTIN + serial for each pack, SSCC for each case or pallet, GLN for each location, and EPCIS for the events. Each step sends an event up to PPB track and trace, recorded at its GLN (shipping events also name the GLNs they leave from and go to). Play the whole flow runs it step by step; click any step to stop on it.",
          "The six steps are Serials, Pack cases, Build pallet, Ship, Receive and Dispatch. Each shows the real artifact (the label sheet, the case label beside its packs, the pallet label beside its cases, the shipment, the distributor's Receive scan, and Dispatch's two ways out. Because the goods now leave from a new location, the distributor's GLN, every outgoing shipment is scanned again and gets a new SSCC: ship a whole case still sealed under a new SSCC label, or break bulk into a new, smaller shipper with its own SSCC and label) and, on the right, the event sent to track and trace with its full data. Your steps are marked You.",
          "Every role sees the whole flow, so a manufacturer can try the distributor's Receive scan on their own pallet. On Receive, scan or type any pallet SSCC, case SSCC or pack DataMatrix from the shipment: a pallet or case lists its cases and every pack, and a pack shows its decoded data and where it sits.",
          "Cost estimates the tokens for the shipment at your organization's prices, on Flex and Prepay, with and without VAT, and shows the yearly rate bands.",
          "Click Listen to hear each step read aloud. The voice uses your browser's built-in speech, so it sounds different on each device, and with voice on Play the whole flow waits longer on each step. Click Voice on to stop it.",
          "You can also open the Simulator from Try the simulator on your dashboard. Anyone can try it without an account at thamanidawa.com/simulator, as a manufacturer or a distributor, with the demo product and list prices. Share that link with a colleague or partner who wants to see the flow first.",
          "Nothing in the Simulator is saved, sent to GS1 Kenya or PPB, or charged. Simulated SSCCs and GLNs use the company prefix 6160000, which belongs to no real company, and production receiving refuses them."
        ],
        steps: [
          "Open Simulator from the sidebar and set the product and packing plan.",
          "Click Play the whole flow, or click through the six steps. Click Listen first to hear each step.",
          "On Receive, scan a label to see everything inside it, then check Cost."
        ]
      },
      %{
        id: "mobile-users",
        title: "Mobile users",
        summary: "People who pack shipments with the Thamani Dawa mobile app.",
        path: "/distributor/mobile-users",
        image: "#{@shots}/distributor-mobile-users.png",
        paragraphs: [
          "Add a mobile user with their name and email, and select their required Home site: the warehouse where they receive and handle stock. Existing accounts without a home site must be edited to assign one before receiving goods. We email new users a 4-digit PIN, and they sign in to the app with their username and PIN. Click a PIN to reveal it if someone forgets theirs."
        ]
      },
      %{
        id: "data-upload",
        title: "GS1 data upload",
        summary: "Publish identifiers you already hold.",
        path: "/distributor/data-upload",
        image: "#{@shots}/distributor-data-upload.png",
        paragraphs: [
          "If stock arrives with SSCCs and serials that are not yet in GS1 Kenya, upload them here. Thamani Dawa sends GTINs first, then batches and their serials, and skips records GS1 already has. This does not use your serialisation balance."
        ]
      },
      %{
        id: "tnt",
        title: "TNT reporting",
        summary: "The track-and-trace events sent on your behalf.",
        path: "/distributor/epcis",
        image: "#{@shots}/distributor-tnt.png",
        paragraphs: [
          "Receiving a delivery or approving a shipment creates an EPCIS event. This page shows each event's status, so you can see what has been reported and retry anything that failed."
        ]
      },
      %{
        id: "email-rules",
        title: "Email rules",
        summary: "Emails we send to your partners and team when work is done.",
        path: "/distributor/email-rules",
        image: "#{@shots}/distributor-email-rules.png",
        paragraphs: [
          "Start from a common rule, for example \"email the customer the delivery note when a shipment is dispatched\", or build your own. You choose who gets it; we fill in the step, files and wording."
        ]
      },
      %{
        id: "settings",
        title: "Org settings and pricing",
        summary: "Connect GS1 Kenya and manage your plan.",
        path: "/distributor/settings",
        image: "#{@shots}/distributor-settings.png",
        paragraphs: [
          "Your manufacturer or distributor type comes from the Healthcare Manufacturer or Healthcare Distributor sector registered with GS1 Kenya. On registration, Thamani Dawa selects this type automatically and sets up your first site from your GS1 GLN when there is only one usable location; otherwise choose the correct GLN. Ask GS1 to correct the sector if it is wrong, then sign in with GS1 again. Only the platform superadmin or the personal GS1 operator account can manually correct an organization and selected site. In All users, choose Edit type beside any user, including your own account, select the site and save Manufacturer or Distributor. Platform superadmins can also use Platform > Organizations; the next GS1 sign-in reapplies the GS1 sector. Admins can open Team, edit a member and choose Delete account, then confirm permanent deletion. You cannot delete yourself or the last active admin. Accounts required by historical records must be deactivated instead. The Delete account action is hidden in All users. Team deletion removes only the selected user and keeps organization data. Org settings holds your organisation details, your GS1 member API key and your TNT keys. To activate Serialisation + Track & Trace on GS1 Kenya, link your organisation using Continue with GS1 Kenya and add your distributor TNT/PPB key here. Return to GS1 Kenya Billing and check the connection; activation requires a successful PPB verification, not just a saved key. Pricing shows your plan and token balance."
        ]
      }
    ] ++ connections(:distributor)
  end

  defp connections(portal) do
    [
      %{
        id: "mobile-app",
        title: "The mobile app",
        summary: "Scanning and packing on the warehouse floor.",
        phone_flows: mobile_flows(portal),
        paragraphs: [
          mobile_copy(portal),
          "Download it from the App Store or Google Play (use Get the app in the sidebar), then sign in with the username and PIN from Mobile users. Everything scanned in the app shows up in this portal straight away."
        ]
      },
      %{
        id: "connections",
        title: "How Thamani Dawa connects to other systems",
        summary: "What happens behind the scenes, and how to plug in your own systems.",
        terms: [
          {"GS1 Kenya",
           "Issues your serials and SSCCs and verifies GLNs. Connected with the member API key in Org settings."},
          {"TNT reporting",
           "Every receive, pack and ship step is sent as an EPCIS event to the national track-and-trace system. Follow it on the TNT reporting page."},
          {"Your trading partners",
           "When you dispatch to another Thamani Dawa organisation, the shipment appears in their Incoming list, ready to scan in."},
          {"Your ERP or WMS",
           "The partner API and webhooks let your own systems create orders and read shipments. See Developer docs in the sidebar."},
          {"Email",
           "Email rules send delivery notes and alerts to customers and your team automatically."}
        ],
        path: "/docs",
        image: "#{@shots}/manufacturer-docs.png"
      },
      %{
        id: "api-integration",
        title: "Connect your ERP or warehouse system",
        summary: "Set up a Partner API integration alongside your portal workflow.",
        path: "/developers",
        paragraphs: [
          "An administrator with integration permissions switches to Headquarters in the site picker and creates a Partner API integration at /org/partner-api/new. Choose the appropriate integration role, approved sites and minimum permissions; the Permissions tab explains each one in plain language. The Headquarters user manual walks through the whole set-up. Store the once-displayed secret on your server; never put it in a browser, mobile app or shared manual.",
          "Use the deployment address supplied by your onboarding team and the /partner/v1 base path. Send HTTPS requests with Authorization: Bearer YOUR_API_KEY and Content-Type: application/json. Keep GTINs, GLNs, SSCCs and serials as strings so leading zeros survive.",
          "Each integration can have two kinds of key, both used on the same address. On Partner API, choose Generate test key or Generate live key on the integration. A test key starts with td_test_: it reads your real products, sites and shipments, but anything it creates or changes is only checked and simulated. Nothing is saved, nothing is sent to GS1 Kenya and nothing is charged, so your developers can build safely. A live key starts with td_live_ and does everything for real, including using your GS1 tokens. Keys created before December 2026 start with tdp_ and are live keys.",
          "To work with test calls only, an administrator chooses Turn on test mode on the Integrations and keys tab of Partner API. Test mode applies to your account only. While it is on, every call your systems make is a test call, including calls made with a live key or through an AI assistant, and Generate live key is hidden. getMe returns mode: test and test_mode: true, and every response carries the thamani-mode: test header. Choose Turn off test mode when you are ready for live keys to act for real again. Each change is recorded in the audit log.",
          "Each key on Partner API shows when it was last used and how many calls, changes and failed calls it made in the last 30 days. The Usage and billing tab on Partner API shows what your organisation has spent and its balance, as in Settings → Billing. Only live keys use tokens.",
          "Your system can also use GS1 Kenya through the Partner API: search GS1 for a trading partner's GLN by name, list your own GLNs, look up a company prefix, and (for manufacturers) list and add contract manufacturers and their factory sites, the same as under Org settings.",
          "The API reference tab on Partner API opens the developer documentation at /docs/reference. Press Ctrl K (Cmd K on a Mac) to search it. The sidebar groups every endpoint by the work it does, such as GS1 lookups and GLN search, Shipments and dispatch or Receiving, and each endpoint has its own page with request samples and an example response.",
          "Begin with getMe and listLocations to confirm your role and approved sites, using a test key until your integration works end to end.",
          api_workflow(portal),
          "Persist an idempotency key for each intended write. If a request times out, retry with the same key and payload. A 202 response means accepted work: poll getJob and inspect listJobResults before continuing. Preparing a manifest does not dispatch physical goods.",
          "To have Thamani Dawa notify your system, open Partner API, choose Webhooks on the integration and select Add endpoint. Enter an HTTPS URL on your system, then choose All events, or only the events you need: orders, Partner API shipments, shipments your team prepares in the portal or mobile app, goods receipts, serial batches, SSCC packing of shippers and pallets, jobs and PPB reporting results. Store the signing secret shown once after saving.",
          "From the endpoint's menu you can send a test event, pause or resume it, rotate its secret (the old secret keeps working for 24 hours) or remove it. The Deliveries tab shows every delivery with its status and payload and lets you redeliver one. The Event catalogue tab describes each event with a sample payload. Your system can also send itself a test event with sendWebhookTest, and read portal and mobile shipments with listOutboundShipments and getOutboundShipment. Events about a site reach only integrations allowed to act from that site.",
          "Follow the signature verification and delivery guidance in Developer docs. Reconcile shipment physical state separately from EPCIS reporting state, and investigate failed jobs before advancing stock.",
          "Use /developers for the current API reference and /developers/openapi.yaml for the machine-readable contract. Agree site mappings, product identifiers, retry handling and a complete test shipment with your onboarding team before going live. This manual grants no API permissions."
        ]
      },
      %{
        id: "help",
        title: "Getting help",
        paragraphs: [
          "Use the search bar at the top of any page (Cmd+K or Ctrl+K) to jump to a product, GTIN or batch. The question mark beside it opens help. If you are stuck, contact the Thamani Dawa team from the Contact page and tell us which page you were on."
        ]
      }
    ]
  end

  defp mobile_flows(:manufacturer) do
    [
      {"Pack a shipper",
       [
         {"#{@shots}/mobile-pack-units.webp", "Scan units into a shipper"},
         {:shipper_label, "Print the shipper label"}
       ]},
      {"Build a pallet",
       [
         {"#{@shots}/mobile-build-pallet.webp", "Scan shippers onto a pallet"},
         {:pallet_label, "Apply and scan the pallet label"}
       ]}
    ]
  end

  defp mobile_flows(:distributor) do
    [
      {"Receipt",
       [
         {"#{@shots}/mobile-scan-sscc.webp", "Scan the incoming SSCC label"},
         {"#{@shots}/mobile-verify-receipt.webp", "Review the delivery contents"},
         {:receipt_label, "Receive the delivery"}
       ]},
      {"Dispatch",
       [
         {"#{@shots}/mobile-dispatch-scan.webp", "Scan stock for the shipment"},
         {"#{@shots}/mobile-dispatch-review.webp", "Review the whole pallet"},
         {:dispatch_label, "Ship with the outbound label"}
       ]}
    ]
  end

  def mobile_label(screen) do
    shipper = %{
      id: screen,
      code: "261640050560029314",
      from_company_name: "Thamani Pharma",
      from_address: "Industrial Area, Nairobi",
      to_company_name: "Kilimo Distributors",
      to_address: "Nairobi DC",
      gtin: "06289001005670",
      batch: "CFX-2411",
      expiry_date: ~D[2028-11-22],
      production_date: ~D[2026-11-22],
      count_of_trade_items: 60,
      order_number: "SO-1042",
      pallet: nil
    }

    case screen do
      :shipper_label ->
        {"Shipper label", :shipper, shipper}

      :receipt_label ->
        {"Receipt recorded", :shipper, shipper}

      :pallet_label ->
        {"Pallet label", :pallet,
         Map.merge(shipper, %{code: "061640010000000019", shipper_ssccs: [shipper, shipper]})}

      :dispatch_label ->
        {"Outbound pallet label", :pallet,
         Map.merge(shipper, %{
           code: "106141411234567897",
           from_company_name: "Kilimo Distributors",
           from_address: "Nairobi DC",
           to_company_name: "Mwangaza Hospital",
           to_address: "Nairobi",
           shipper_ssccs: [shipper, shipper]
         })}
    end
  end

  defp api_workflow(:manufacturer),
    do:
      "Manufacturer connection points: issue a lot with createSerialBatch, wait for getJob, read listSerials, then pack confirmed stock with packLogisticUnit. Use createOrder and createShipment to prepare the manifest (201 response). Call dispatchShipment only when goods actually leave, then reconcile with getShipment."

  defp api_workflow(:distributor),
    do:
      "Distributor connection points: map your receiving, stock and order processes to the live distributor operations in Developer docs. Allocation is asynchronous (202): wait for the job result before continuing packing or dispatch. Confirm incoming stock against physical scans and reconcile shipment state after goods move."

  defp mobile_copy(:manufacturer),
    do:
      "Your line staff use the app to pack shippers, build pallets and print labels from the production line."

  defp mobile_copy(:distributor),
    do:
      "Your warehouse staff use the app to receive deliveries by scanning SSCCs and to pack customer orders into shippers."
end
