defmodule ThamaniDawaWeb.AdminSetupIntegrationTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.BatchesFixtures

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Batches
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Products
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites

  test "admin configures a brand-new organization end to end: signup -> combined-capability site -> invite staff -> product -> initial stock",
       %{conn: conn} do
    config = Application.get_env(:thamani_dawa, ThamaniDawa.Gs1Sso)
    Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, Keyword.put(config, :enabled, false))
    on_exit(fn -> Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, config) end)

    admin_email = "admin-#{System.unique_integer([:positive])}@example.com"

    # Step 1: sign up the organization admin
    {:ok, signup_view, _html} = live(conn, ~p"/signup")

    signup_view
    |> form("#organization-setup-form",
      organization: %{operating_models: ["pharmacy", "laboratory"]}
    )
    |> render_submit()

    signup_view
    |> form("#gs1-key-form", gs1: %{api_key: "test-member-key"})
    |> render_submit()

    render_async(signup_view, 5_000)

    signup_view
    |> form("#gs1-continue-form", %{})
    |> render_submit()

    signup_view
    |> form("#site-setup-form", site: %{gln: "0614141000784"})
    |> render_submit()

    render_async(signup_view, 5_000)

    signup_view
    |> form("#site-setup-form",
      site: %{gln: "0614141000784", activity_choice: "pharmacy_laboratory"}
    )
    |> render_submit()

    signup_view
    |> form("#signup-form",
      user: %{
        first_name: "Ada",
        last_name: "Admin",
        email: admin_email,
        password: "supersecret123",
        password_confirmation: "supersecret123",
        accepted_legal_terms: "true"
      }
    )
    |> render_submit()

    assert has_element?(signup_view, "#signup-form[phx-trigger-action][action='/login']")

    admin = Accounts.get_user_by_email(admin_email)
    assert admin.roles == [:admin, :pharmacist, :lab_technician]

    # Not under test here — this exercises everything *after* signup, so
    # skip straight past the email-confirmation gate rather than wiring up
    # the full token/email round trip.
    admin =
      admin
      |> Ecto.Changeset.change(confirmed_at: DateTime.utc_now() |> DateTime.truncate(:second))
      |> Repo.update!()

    organization = Organizations.get_organization!(admin.organization_id)
    assert organization.name == "Afya Test Org"

    admin_conn = log_in_user(conn, admin)

    # Step 2: create a combined-capability (pharmacy + lab) site
    branch_gln = "6160001000011"

    branch_row = %{
      "gln" => branch_gln,
      "description" => "Test Licensee Branch",
      "address" => "Nairobi, Kenya",
      "location" => "Nairobi",
      "status" => "active",
      "company" => "Afya Test Org"
    }

    MemberApiStub.add_glns([branch_row])
    on_exit(fn -> MemberApiStub.remove_glns([branch_row]) end)

    {:ok, site_view, _html} = live(admin_conn, ~p"/org/sites/new")

    site_view |> element("#gln-option-#{branch_gln} button") |> render_click()
    render_async(site_view, 5_000)

    site_view
    |> form("#site-form", site: %{activity_choice: "pharmacy_laboratory"})
    |> render_submit()

    assert_patch(site_view, ~p"/org/sites")

    site = Enum.find(Sites.list_sites(organization.id), &(&1.gln == branch_gln))
    assert site
    assert site.activities == [:pharmacy, :laboratory]
    # The GLN is the one GS1 issued to the location, resolved and verified
    # against the registry rather than hand-typed alongside the name.
    assert site.gln == branch_gln

    # Step 3: invite staff to that site
    staff_email = "pharmacist-#{System.unique_integer([:positive])}@example.com"

    {:ok, team_view, _html} = live(admin_conn, ~p"/org/team/new")

    html =
      team_view
      |> form("#invite-form",
        user: %{
          name: "Peter Pharmacist",
          email: staff_email,
          roles: ["pharmacist"],
          site_ids: [to_string(site.id)]
        }
      )
      |> render_submit()

    assert html =~ "Invite sent to #{staff_email}."
    assert has_element?(team_view, "#users", "Peter Pharmacist")

    staff = Accounts.get_user_by_email(staff_email)
    assert staff
    assert staff.roles == [:pharmacist]
    # Staff are assigned to one or more sites; `current_site_id` is the active one.
    assert staff.current_site_id == site.id
    assert Enum.map(Accounts.get_user!(organization.id, staff.id).sites, & &1.id) == [site.id]
    assert is_nil(staff.hashed_password)

    # Step 4: add a product to the (org-wide) catalog
    gtin = unique_gtin()

    {:ok, product_view, _html} = live(admin_conn, ~p"/org/products/new")

    product_view
    |> form("#gtin-scan-form", gtin_search: "")
    |> render_submit()

    product_view
    |> form("#product-form",
      product: %{
        generic_name: "Paracetamol",
        brand_name: "Panadol",
        category: "Analgesic",
        uom: "U2",
        gtin: gtin,
        price: 100,
        reorder_level: 20
      }
    )
    |> render_submit()

    assert_patch(product_view, ~p"/org/products")

    product = Enum.find(Products.list_products(organization.id), &(&1.gtin == gtin))
    assert product
    assert product.generic_name == "Paracetamol"

    # Step 5: record initial stock as org-level, then dispatch it to the new site
    {:ok, batch_view, _html} = live(admin_conn, ~p"/org/products/#{product.id}/batches/new")

    batch_view
    |> form("#batch-form",
      batch: %{
        gtin: gtin,
        batch_no: "LOTINITIAL1",
        expiry_date: Date.to_iso8601(Date.add(Date.utc_today(), 365)),
        quantity: 200,
        cost_per_unit: "50.00"
      }
    )
    |> render_submit()

    assert_patch(batch_view, ~p"/org/products/#{product.id}")

    assert [org_batch] =
             Batches.list_undispatched_batches_for_product(organization.id, product.id)

    assert is_nil(org_batch.site_id)
    assert org_batch.batch_no == "LOTINITIAL1"

    {:ok, dispatch_view, _html} =
      live(admin_conn, ~p"/org/products/#{product.id}/batches/#{org_batch.id}/dispatch")

    dispatch_view
    |> form("#dispatch-batch-form", dispatch: %{site_id: site.id})
    |> render_submit()

    assert_patch(dispatch_view, ~p"/org/products/#{product.id}")

    assert [batch] = Batches.list_batches_for_product(organization.id, product.id)
    assert batch.site_id == site.id
    assert batch.source_batch_id == org_batch.id
    assert batch.batch_no == "LOTINITIAL1"
    assert batch.quantity == 200
    assert batch.remaining_quantity == 200
    assert is_nil(batch.approver_id)
  end
end
