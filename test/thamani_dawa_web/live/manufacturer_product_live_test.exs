defmodule ThamaniDawaWeb.ManufacturerProductLiveTest do
  # The GS1 stub is a shared named Agent; keep these tests sequential so one
  # test's directory fixtures cannot overwrite another's search results.
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    ThamaniDawa.GS1.MemberApiStub.reset()
    :ok
  end

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  defp allow_stock_serialization(organization) do
    {:ok, updated} =
      Organizations.update_organization_settings(organization, %{
        stock_serialization_enabled: true
      })

    updated
  end

  defp manufacturer_session(_conn) do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    %{organization: organization, site: site, user: user, product: product}
  end

  # Batches and serials are chained `start_async` calls. `render_async/1`
  # only waits for tasks already running, so call it twice.
  defp await_gs1(view) do
    render_async(view)
    render_async(view)
    view
  end

  defp customer_fixture(organization_id, name, gln) do
    {:ok, customer} =
      ThamaniDawa.Customers.create_customer(organization_id, %{
        "name" => name,
        "gln" => gln,
        "address" => "Nairobi, Kenya",
        "customer_type" => "wholesaler"
      })

    customer
  end

  defp customer_option(gln), do: ~s(#serial-generation-customer-input option[value="#{gln}"])

  defp choose_customer(view, gln) do
    view
    |> form("#manufacturer-serial-generation-form", %{"serial_generation" => %{"to_gln" => gln}})
    |> render_change()
  end

  test "serial wizard lists a customer added in another tab", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    {:ok, lv, _} =
      conn |> log_in_user(user) |> live(~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOTNEWCUSTOMER",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-generation-no-customers")

    customer_fixture(organization.id, "New Customer", "0614141000784")
    lv |> with_target("#manufacturer-serial-wizard") |> render_hook("refresh_customers")

    refute has_element?(lv, "#serial-generation-no-customers")
    assert has_element?(lv, customer_option("0614141000784"), "New Customer")
  end

  test "a non-manufacturer user is redirected away from the manufacturer portal", %{conn: conn} do
    user = staff_fixture(%{role: :pharmacist})
    conn = log_in_user(conn, user)

    assert {:error, {redirect, %{to: _to}}} = live(conn, ~p"/manufacturer")
    assert redirect in [:redirect, :live_redirect]
  end

  test "lists products with their serial and SSCC counts", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "description" => product.description,
        "serial_count" => 0,
        "sscc_count" => 0
      }
    ])

    conn = log_in_user(conn, user)

    {:ok, lv, html} = live(conn, ~p"/manufacturer/products")
    await_gs1(lv)

    assert html =~ "Products"
    render_async(lv)

    assert has_element?(lv, "#manufacturer-products", product.gtin)
    assert has_element?(lv, "#manufacturer-products", product.name)
    assert has_element?(lv, "#manufacturer-products-chip-serials", "All products")
    assert has_element?(lv, "#manufacturer-products-chip-sort", "Product name")
    refute has_element?(lv, "#manufacturer-products-chip-size")
    refute has_element?(lv, "#manufacturer-products-sort-newest")
    # No serials yet: Generate serials only. View serials appears once a batch exists.
    refute has_element?(lv, "#product-#{product.id}-serials")
    refute has_element?(lv, "#product-#{product.id}-ssccs")
    assert has_element?(lv, "#product-#{product.id}-add-serial", "Generate serials")
    refute has_element?(lv, "#manufacturer-number-generated")
    refute has_element?(lv, "#manufacturer-maximum")
    refute has_element?(lv, "#amount-to-pay")
  end

  test "changes how many product rows are shown without another GS1 fetch", %{conn: conn} do
    %{user: user} = manufacturer_session(conn)

    products =
      for n <- 1..25 do
        %{
          "gtin" =>
            "6164005#{String.pad_leading(Integer.to_string(n), 6, "0")}"
            |> ThamaniDawa.Gtin.generate()
            |> elem(1),
          "name" => "Row #{n}",
          "serial_count" => 0,
          "sscc_count" => 0
        }
      end

    ThamaniDawa.GS1.MemberApiStub.put_products(products)

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")
    render_async(lv)

    assert has_element?(lv, "#manufacturer-products-pagination", "1 to 10 of 25")
    assert has_element?(lv, "#manufacturer-products-pagination-page-size option[value='50']")
    refute has_element?(lv, "#manufacturer-products", "Row 9")

    lv
    |> form("#manufacturer-products-pagination-page-size-form", %{"per" => "50"})
    |> render_change()

    assert has_element?(lv, "#manufacturer-products-pagination", "1 to 25 of 25")
    assert has_element?(lv, "#manufacturer-products", "Row 25")

    assert has_element?(
             lv,
             "#manufacturer-products-pagination-page-size option[value='50'][selected]"
           )

    lv
    |> form("#manufacturer-products-pagination-page-size-form", %{"per" => "20"})
    |> render_change()

    assert has_element?(lv, "#manufacturer-products-pagination", "1 to 20 of 25")
    assert has_element?(lv, "a[href*='per=20'][href*='page=2']")
  end

  test "searches the GS1 catalogue by product name or GTIN", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)
    other_gtin = "6164005056692"

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "description" => product.description,
        "serial_count" => 0,
        "sscc_count" => 0
      },
      %{
        "gtin" => other_gtin,
        "name" => "Western Pain Relief",
        "description" => "Ibuprofen tablets",
        "serial_count" => 0,
        "sscc_count" => 0
      }
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products?serials=none")
    render_async(lv)
    other_product = Manufacturing.get_product_by_gtin!(user.organization_id, other_gtin)

    assert has_element?(lv, "#manufacturer-product-search")

    lv
    |> form("#manufacturer-product-search", %{"search" => "western"})
    |> render_change()

    render_async(lv)

    assert has_element?(lv, "#manufacturer-product-#{other_product.id}")
    refute has_element?(lv, "#manufacturer-product-#{product.id}")
    assert has_element?(lv, "#manufacturer-product-search input[value='western']")

    lv
    |> form("#manufacturer-product-search", %{"search" => product.gtin})
    |> render_change()

    render_async(lv)

    assert has_element?(lv, "#manufacturer-product-#{product.id}")
    refute has_element?(lv, "#manufacturer-product-#{other_product.id}")
  end

  test "sort and serialization filters survive both pagination URL formats", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{"gtin" => product.gtin, "name" => "Zed", "serial_count" => 0, "sscc_count" => 0},
      %{"gtin" => "6164005056692", "name" => "Beta", "serial_count" => 1, "sscc_count" => 0},
      %{"gtin" => "6164005056685", "name" => "Alpha", "serial_count" => 4, "sscc_count" => 0}
    ])

    {:ok, view, _} =
      live(log_in_user(conn, user), ~p"/manufacturer/products?serials=with&sort=serials&size=25")

    render_async(view)

    assert has_element?(
             view,
             "#manufacturer-products-pagination-page-size option[selected]",
             "25"
           )

    assert has_element?(view, "#manufacturer-product-result-count", "2 products")
    assert has_element?(view, "#manufacturer-products tbody tr:first-child", "Alpha")

    view |> element("#manufacturer-products-sort-name") |> render_click()
    assert_patch(view)
    assert has_element?(view, "#manufacturer-products tbody tr:first-child", "Alpha")
    assert has_element?(view, "#manufacturer-products tbody tr:last-child", "Beta")

    view
    |> element("#manufacturer-products-pagination-page-size-form")
    |> render_change(%{"per" => "50"})

    assert URI.decode_query(URI.parse(assert_patch(view)).query) == %{
             "serials" => "with",
             "per" => "50"
           }

    assert has_element?(
             view,
             "#manufacturer-products-pagination-page-size option[selected]",
             "50"
           )

    assert has_element?(view, "#manufacturer-product-result-count", "2 products")
  end

  test "shows the GS1 serial count and no SSCC column", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "description" => product.description,
        "serial_count" => 17,
        "sscc_count" => 3
      }
    ])

    conn = log_in_user(conn, user)
    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products")
    await_gs1(lv)

    assert has_element?(lv, "#product-#{product.id}-serial-count", "17")

    assert has_element?(
             lv,
             "#product-#{product.id}-serial-count[href='/manufacturer/products/#{product.gtin}/serials']"
           )

    assert has_element?(lv, "#product-#{product.id}-serials", "View serials")
    assert has_element?(lv, "#product-#{product.id}-add-serial", "Generate serials")
    refute has_element?(lv, "#product-#{product.id}-ssccs")
    refute has_element?(lv, "#manufacturer-number-generated")
  end

  test "filters by serialization state and clears a search with no matches", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "description" => product.description,
        "serial_count" => 0,
        "sscc_count" => 0
      }
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")
    render_async(lv)

    assert has_element?(lv, "#manufacturer-product-#{product.id}")
    assert has_element?(lv, "#product-#{product.id}-open[href*='return_to']")
    assert has_element?(lv, "#manufacturer-product-result-count", "1 product")

    lv
    |> element("#manufacturer-products-serials-with")
    |> render_click()

    assert_patch(lv, ~p"/manufacturer/products?serials=with")
    await_gs1(lv)
    refute has_element?(lv, "#manufacturer-product-#{product.id}")
    assert has_element?(lv, "#manufacturer-products-empty", "Nothing matches")

    lv
    |> element("#manufacturer-products-serials-any")
    |> render_click()

    await_gs1(lv)
    assert has_element?(lv, "#manufacturer-product-#{product.id}")

    lv |> element("#manufacturer-product-search") |> render_change(%{"search" => "zzzz"})
    render_async(lv)

    refute has_element?(lv, "#manufacturer-product-#{product.id}")
    assert has_element?(lv, "#manufacturer-products-empty", "Nothing matches")

    lv |> element("#products-clear-filters") |> render_click()
    render_async(lv)

    assert has_element?(lv, "#manufacturer-product-#{product.id}")
  end

  test "uses the GS1 catalogue and excludes products that only exist locally", %{conn: conn} do
    %{organization: organization, user: user, product: local_only} = manufacturer_session(conn)
    remote_gtin = "6164005056692"

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => remote_gtin,
        "name" => "Western",
        "description" => "Loaded from GS1",
        "serial_count" => 4,
        "sscc_count" => 1
      }
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")
    render_async(lv)

    remote = Manufacturing.get_product_by_gtin!(organization.id, remote_gtin)

    assert has_element?(lv, "#manufacturer-product-#{remote.id}", "Western")
    assert has_element?(lv, "#product-#{remote.id}-serial-count", "4")
    refute has_element?(lv, "#manufacturer-product-#{local_only.id}")
  end

  test "lists active products by default and inactive ones on their own tab", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "status" => "active",
        "serial_count" => 3
      },
      %{
        "gtin" => "6164005056692",
        "name" => "Retired",
        "status" => "inactive",
        "serial_count" => 5
      }
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")
    render_async(lv)

    retired = Manufacturing.get_product_by_gtin!(organization.id, "6164005056692")

    assert has_element?(lv, "#manufacturer-product-#{product.id}")
    refute has_element?(lv, "#manufacturer-product-#{retired.id}")
    assert has_element?(lv, "#products-inactive-tab", "1")

    lv |> element("#products-inactive-tab") |> render_click()
    assert_patch(lv, ~p"/manufacturer/products?status=inactive")

    assert has_element?(lv, "#manufacturer-product-#{retired.id}")
    assert has_element?(lv, "#product-#{retired.id}-serials")
    refute has_element?(lv, "#product-#{retired.id}-add-serial")
    refute has_element?(lv, "#manufacturer-product-#{product.id}")

    lv |> element("#manufacturer-product-search") |> render_change(%{"search" => product.name})
    assert has_element?(lv, "#manufacturer-products-empty #products-switch-tab")
  end

  test "hides the status tabs when no product is inactive", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{"gtin" => product.gtin, "name" => product.name, "status" => "active"}
    ])

    {:ok, lv, _html} =
      live(log_in_user(conn, user), ~p"/manufacturer/products?status=inactive&search=para")

    render_async(lv)

    refute has_element?(lv, "#products-active-tab")
    refute has_element?(lv, "#products-inactive-tab")
    refute has_element?(lv, "#products-all-statuses-note")
    assert has_element?(lv, "#manufacturer-product-#{product.id}")
  end

  test "a search with no tab picked returns active and inactive matches", %{conn: conn} do
    %{organization: organization, user: user} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{"gtin" => "6164005056678", "name" => "Bio Active", "status" => "active"},
      %{"gtin" => "6164005056692", "name" => "Bio Retired", "status" => "inactive"},
      %{"gtin" => "6164005056685", "name" => "Other", "status" => "active"}
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products?search=bio")
    render_async(lv)

    retired = Manufacturing.get_product_by_gtin!(organization.id, "6164005056692")
    product = Manufacturing.get_product_by_gtin!(organization.id, "6164005056678")

    assert has_element?(lv, "#products-all-statuses-note")
    assert has_element?(lv, "#manufacturer-products tbody tr:first-child", "Bio Active")
    assert has_element?(lv, "#manufacturer-product-#{retired.id}")
    assert has_element?(lv, "#product-#{retired.id}-inactive")
    refute has_element?(lv, "#product-#{product.id}-inactive")
    refute has_element?(lv, "#product-#{retired.id}-add-serial")
    refute has_element?(lv, "#products-active-tab.is-active")

    lv |> element("#products-active-tab") |> render_click()
    refute has_element?(lv, "#manufacturer-product-#{retired.id}")
    refute has_element?(lv, "#products-all-statuses-note")
  end

  test "the serials page offers Generate serials only for active products", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials")

    assert has_element?(
             view,
             "#serials-generate[href='/manufacturer/products/#{product.gtin}/serials/new']"
           )

    {:ok, inactive} =
      Manufacturing.create_product(organization.id, %{
        gtin: "6164005056692",
        name: "Retired",
        status: "inactive"
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/products/#{inactive.gtin}/serials")
    refute has_element?(view, "#serials-generate")
  end

  test "search follows the URL when a patch drops it", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{"gtin" => product.gtin, "name" => product.name, "serial_count" => 0, "sscc_count" => 0}
    ])

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products?search=zzzz")
    render_async(lv)
    refute has_element?(lv, "#manufacturer-product-#{product.id}")

    render_patch(lv, ~p"/manufacturer/products")
    assert has_element?(lv, "#manufacturer-product-#{product.id}")
  end

  test "shows a catalogue load error and recovers on retry", %{conn: conn} do
    %{user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.fail_next(:unavailable)

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")
    render_async(lv)

    assert has_element?(lv, "#manufacturer-products-error")
    assert has_element?(lv, "#retry-manufacturer-products")

    ThamaniDawa.GS1.MemberApiStub.put_products([
      %{
        "gtin" => product.gtin,
        "name" => product.name,
        "description" => product.description,
        "serial_count" => 0,
        "sscc_count" => 0
      }
    ])

    lv |> element("#retry-manufacturer-products") |> render_click()
    render_async(lv)

    assert has_element?(lv, "#manufacturer-product-#{product.id}")
    refute has_element?(lv, "#manufacturer-products-error")
  end

  test "has no add-product flow; products come from GS1", %{conn: conn} do
    %{user: user} = manufacturer_session(conn)
    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/manufacturer/products")

    refute has_element?(lv, "#add-manufacturer-product")
    assert has_element?(lv, "#sync-manufacturer-products")
  end

  test "organization settings enable stock serialization explicitly", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      staff_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        role: :admin
      })

    refute Organizations.stock_serialization_enabled?(organization)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/settings")

    assert has_element?(view, "#organization-stock-serialization-enabled")
    refute has_element?(view, "#organization-stock-serialization-enabled[checked]")

    view
    |> form("#distributor-gs1-settings-form", %{
      "organization" => %{"stock_serialization_enabled" => "true"}
    })
    |> render_submit()

    assert Organizations.stock_serialization_enabled?(
             Organizations.get_organization!(organization.id)
           )

    assert has_element?(view, "#organization-stock-serialization-enabled[checked]")
  end

  test "serial wizard defaults to order-only when stock serialization is disabled", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    refute Organizations.stock_serialization_enabled?(organization)
    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026ORDERONLY",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")
    refute has_element?(lv, "#serial-generation-order-only-note")
    assert has_element?(lv, ~s(input[name="serial_generation[order_intent]"][value="order"]))
    refute has_element?(lv, "#serial-generation-order-intent")
    refute has_element?(lv, "#serial-generation-order-intent-stock")
    assert has_element?(lv, "#serial-generation-order-number")
    assert has_element?(lv, "#serial-generation-add-customer")
    refute has_element?(lv, "#serial-wizard-mode-stock")

    # A crafted stock submission bypasses the hidden radio and is forced back
    # to order mode, so it cannot skip the genuine PO/destination requirement.
    render_submit(
      element(lv, "#manufacturer-serial-generation-form"),
      %{"serial_generation" => %{"order_intent" => "stock"}}
    )

    assert has_element?(lv, "#serial-generation-order-number")
    assert has_element?(lv, "#serial-generation-add-customer")
    assert Manufacturing.list_batches(organization.id, product.id) == []
  end

  test "three-step wizard serializes stock without allocating an SSCC", %{conn: conn} do
    %{organization: organization, site: site, user: user, product: product} =
      manufacturer_session(conn)

    organization = allow_stock_serialization(organization)
    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    assert has_element?(lv, "#serial-wizard-product", product.gtin)
    assert has_element?(lv, "#manufacturer-serial-modal", "Generate serials")
    assert has_element?(lv, "#serial-wizard-subtitle", "Batch details")
    assert has_element?(lv, "#serial-wizard-step-batch.is-current")
    assert has_element?(lv, "#manufacturer-serial-generation-form", "Batch number")
    assert has_element?(lv, "#serial-generation-facility-summary", site.name)
    assert has_element?(lv, "#serial-generation-facility-summary", site.gln)
    assert has_element?(lv, "#serial-generation-facility-summary", site.address)
    refute has_element?(lv, ~s(input[name="serial_generation[from_gln]"]))
    refute has_element?(lv, ~s(input[name="serial_generation[from_company_name]"]))
    refute has_element?(lv, ~s(input[name="serial_generation[from_address]"]))
    refute has_element?(lv, "#serial-wizard-mode-stock")
    refute has_element?(lv, "#serial-wizard-mode-order")
    # Dates use the TD date picker, never the browser's native calendar.
    assert has_element?(lv, ~s(.td-dp [data-dp-input][name="serial_generation[production_date]"]))
    assert has_element?(lv, ~s(.td-dp [data-dp-input][name="serial_generation[expiry_date]"]))
    refute has_element?(lv, ~s(input[type="date"]))

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT202611",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "20",
        "shipper_quantity" => "5"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")
    assert has_element?(lv, "#serial-wizard-step-order.is-current")
    assert has_element?(lv, "#serial-wizard-step-labels")
    assert has_element?(lv, "#serial-wizard-prev-order", "Back")
    assert has_element?(lv, "#serial-wizard-next-order", "Next")
    assert has_element?(lv, "#serial-generation-order-number")
    assert has_element?(lv, "#serial-generation-add-customer")
    refute has_element?(lv, "#serial-generation-shipper-later")
    refute has_element?(lv, "#serial-generation-summary")
    refute has_element?(lv, ~s(input[name="serial_generation[from_gln]"]))

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{"order_number" => "PO-2026-11"}
    })
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")
    assert has_element?(lv, "#serial-wizard-step-labels.is-current")
    assert has_element?(lv, "#serial-generation-shipper-later.is-selected")
    refute has_element?(lv, "#serial-generation-shipper-now.is-selected")
    assert has_element?(lv, "#serial-generation-summary", "20 serials")
    assert has_element?(lv, "#serial-generation-starting[role='status']")
    assert has_element?(lv, "#serial-wizard-submit", "Generate serials")

    lv
    |> element("#serial-wizard-prev-labels")
    |> render_click()

    assert has_element?(lv, "#serial-wizard-step-order.is-current")

    assert has_element?(
             lv,
             ~s(input[name="serial_generation[order_number]"][value="PO-2026-11"])
           )

    refute has_element?(lv, "button#serial-wizard-step-labels")

    lv |> element("button#serial-wizard-step-batch") |> render_click()

    assert has_element?(lv, "#serial-wizard-step-batch.is-current")
    refute has_element?(lv, "button#serial-wizard-step-order")
    assert has_element?(lv, ~s(input[name="serial_generation[batch_no]"][value="LOT202611"]))

    lv |> form("#manufacturer-serial-generation-form") |> render_submit()

    assert has_element?(
             lv,
             ~s(input[name="serial_generation[order_number]"][value="PO-2026-11"])
           )

    lv |> form("#manufacturer-serial-generation-form") |> render_submit()
    lv |> element("button#serial-wizard-step-order") |> render_click()

    assert has_element?(lv, "#serial-wizard-step-order.is-current")

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{"order_intent" => "stock"}
      })

    batch =
      ThamaniDawa.Manufacturing.get_batch_by_product_and_no(
        organization.id,
        product.id,
        "LOT202611"
      )

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    operation =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT202611"
      )

    assert {:ok, _allocated} =
             ThamaniDawa.Manufacturing.Operations.allocate_identifiers(operation.id)

    [{batch, 20}] = Manufacturing.list_batches(organization.id, product.id)
    assert [serial | _] = Manufacturing.list_serials(organization.id, batch.id)
    assert serial.serial != nil
    assert Manufacturing.list_sscc_groups(organization.id, product.id) == []
    assert batch.pack_quantity == 20
    assert batch.packs_per_shipper == 5
    assert batch.expected_shipper_count == 4
    assert batch.from_gln == site.gln
    assert batch.from_company_name == site.name
    assert batch.from_address == site.address
    assert batch.order_number in [nil, ""]
    assert batch.to_gln in [nil, ""]
    assert batch.shipper_preparation_method == nil

    request =
      Enum.find(ThamaniDawa.GS1.MemberApiStub.serial_requests(), &(&1["barcode"] == product.gtin))

    assert request["create_shippers"] == false
    assert request["trade_item_qty"] == "20"
    refute Map.has_key?(request, "shipper_qty")
    refute Map.has_key?(request, "from")
    refute Map.has_key?(request, "to")
    refute Map.has_key?(request, "order_number")
    assert ThamaniDawa.GS1.MemberApiStub.shipper_sscc_requests() == []

    events = ThamaniDawa.Epcis.Outbox.list_events(organization.id)

    refute Enum.any?(
             events,
             &(&1.participant_tier == "manufacturer" and &1.event_type == "commissioning")
           )
  end

  test "shows newly created batches first with their creation timestamps", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    assert {:ok, _result} =
             Manufacturing.generate_primary_serials(
               organization.id,
               product,
               %{
                 "batch_no" => "OLDERBATCH",
                 "production_date" => "2026-11-22",
                 "expiry_date" => "2027-11-22"
               },
               1,
               manufacturer_session_gln(user)
             )

    assert {:ok, _result} =
             Manufacturing.generate_primary_serials(
               organization.id,
               product,
               %{
                 "batch_no" => "NEWESTBATCH",
                 "production_date" => "2026-01-01",
                 "expiry_date" => "2027-01-01"
               },
               1,
               manufacturer_session_gln(user)
             )

    assert {:ok, [newest, older]} =
             Manufacturing.fetch_product_batches(organization.id, product.gtin)

    assert newest.batch_no == "NEWESTBATCH"
    assert older.batch_no == "OLDERBATCH"
    assert newest.created_at

    {:ok, view, _html} =
      live(log_in_user(conn, user), ~p"/manufacturer/products/#{product.gtin}/serials")

    await_gs1(view)

    assert has_element?(view, "#selected-serial-batch", "NEWESTBATCH")

    assert has_element?(
             view,
             "#serial-batch-created-at-NEWESTBATCH",
             ThamaniDawaWeb.TimeFormat.datetime(newest.created_at)
           )

    view |> element("#serial-batch-OLDERBATCH") |> render_click()
    assert has_element?(view, "#selected-serial-batch", "OLDERBATCH")
    assert has_element?(view, "#manufacturer-serials")
  end

  test "serials page shows one full-width empty state when a product has no batches", %{
    conn: conn
  } do
    %{user: user, product: product} = manufacturer_session(conn)
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials")
    await_gs1(view)

    assert has_element?(view, "#manufacturer-serial-batches-empty #serial-batches-empty")
    refute has_element?(view, "#empty-generate-serials")
    refute has_element?(view, "#batches-generate-serials")
    refute has_element?(view, "#manufacturer-serial-batches")
  end

  test "three-step wizard records order details without minting shipper SSCCs", %{
    conn: conn
  } do
    %{organization: organization, site: site, user: user, product: product} =
      manufacturer_session(conn)

    destination_gln = "0614141000784"

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{
        "gln" => destination_gln,
        "description" => "Afya Test Warehouse",
        "address" => "Nairobi, Kenya",
        "location" => "Nairobi",
        "company" => "Afya Test Org"
      },
      %{
        "gln" => site.gln,
        "description" => site.name,
        "address" => site.address,
        "location" => "Nairobi",
        "company" => site.name
      }
    ])

    customer_fixture(organization.id, "Afya Customer", destination_gln)
    customer_fixture(organization.id, "Own site", site.gln)
    customer_fixture(manufacturer_organization_fixture().id, "Other", "0614141000791")

    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026ORDER",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "8",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")
    refute has_element?(lv, "#serial-generation-summary")
    refute has_element?(lv, ~s(input[name="serial_generation[from_gln]"]))

    assert has_element?(lv, "#serial-generation-order-number")
    assert has_element?(lv, "#serial-generation-add-customer")

    assert has_element?(lv, ~s(input[name="serial_generation[order_intent]"][value="order"]))
    refute has_element?(lv, "#serial-generation-order-intent-stock")

    assert has_element?(
             lv,
             "#serial-generation-destination",
             "Required if you want to print shipper labels now."
           )

    # Only this organization's customers are offered, never the ship-from site.
    assert has_element?(lv, customer_option(destination_gln), "Afya Customer")
    refute has_element?(lv, customer_option(site.gln))
    refute has_element?(lv, customer_option("0614141000791"))

    choose_customer(lv, destination_gln)
    assert has_element?(lv, "#serial-generation-destination", "GLN #{destination_gln}")
    assert has_element?(lv, customer_option(destination_gln) <> "[selected]")

    refute has_element?(lv, ~s(input[name="serial_generation[to_company_name]"]))
    refute has_element?(lv, ~s(input[name="serial_generation[to_address]"]))

    choose_customer(lv, "")
    refute has_element?(lv, customer_option(destination_gln) <> "[selected]")

    choose_customer(lv, destination_gln)

    lv
    |> element("#serial-wizard-prev-order")
    |> render_click()

    assert has_element?(lv, "#serial-wizard-step-batch.is-current")

    assert has_element?(
             lv,
             ~s(input[name="serial_generation[to_gln]"][value="#{destination_gln}"])
           )

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-step-order.is-current")

    assert has_element?(lv, customer_option(destination_gln) <> "[selected]")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{"order_number" => "PO-2026-0142"}
    })
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-step-labels.is-current")
    assert has_element?(lv, "#serial-generation-summary", "8 serials")

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{
          "to_gln" => destination_gln,
          "to_company_name" => "Untrusted submitted name",
          "to_address" => "Untrusted submitted address",
          "order_number" => "PO-2026-0142"
        }
      })

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026ORDER"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    operation =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT2026ORDER"
      )

    assert {:ok, _allocated} =
             ThamaniDawa.Manufacturing.Operations.allocate_identifiers(operation.id)

    [{batch, 8}] = Manufacturing.list_batches(organization.id, product.id)

    assert batch.from_gln == site.gln
    assert batch.from_company_name == site.name
    assert batch.from_address == site.address
    assert batch.order_number == "PO-2026-0142"
    assert batch.to_gln == destination_gln
    assert batch.to_company_name == "Afya Test Org"
    assert batch.to_address == "Nairobi, Kenya"
    assert batch.pack_quantity == 8
    assert batch.packs_per_shipper == 2
    assert batch.expected_shipper_count == 4

    # Order metadata is recorded for later SSCC allocation, but this step still
    # creates only product serials.
    assert Manufacturing.list_sscc_groups(organization.id, product.id) == []
    assert length(Manufacturing.list_serials(organization.id, batch.id)) == 8
    assert ThamaniDawa.GS1.MemberApiStub.shipper_sscc_requests() == []

    request =
      Enum.find(ThamaniDawa.GS1.MemberApiStub.serial_requests(), &(&1["barcode"] == product.gtin))

    assert request["create_shippers"] == false
    refute Map.has_key?(request, "shipper_qty")
    refute Map.has_key?(request, "from")
    refute Map.has_key?(request, "to")
    refute Map.has_key?(request, "order_number")
  end

  test "wizard moves shipper labels to step three and records durable intent", %{
    conn: conn
  } do
    %{organization: organization, site: site, user: user, product: product} =
      manufacturer_session(conn)

    destination_gln = "0614141000784"

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{
        "gln" => destination_gln,
        "description" => "Afya Test Warehouse",
        "address" => "Nairobi, Kenya",
        "location" => "Nairobi",
        "company" => "Afya Test Org"
      }
    ])

    customer_fixture(organization.id, "Afya Customer", destination_gln)

    conn = log_in_user(conn, user)
    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    refute has_element?(lv, "#serial-generation-create-shippers")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026SHIPINTENT",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "1000",
        "shipper_quantity" => "50"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")
    refute has_element?(lv, "#serial-generation-shipper-later")
    refute has_element?(lv, "#serial-generation-shipper-now")
    refute has_element?(lv, "#serial-generation-summary")

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")
    assert has_element?(lv, "#serial-wizard-step-labels.is-current")
    assert has_element?(lv, "#serial-generation-shipper-later.is-selected")
    refute has_element?(lv, "#serial-generation-shipper-now")
    assert has_element?(lv, "#serial-generation-shipper-now-locked")
    refute has_element?(lv, "#serial-generation-print-now-hint")
    assert has_element?(lv, "#serial-wizard-prev-labels", "Back")
    assert has_element?(lv, "#serial-generation-summary", "1,000 serials")

    lv
    |> element("#serial-generation-add-destination")
    |> render_click()

    assert has_element?(lv, "#serial-wizard-step-order.is-current")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{"order_number" => "PO-2026-0200"}
    })
    |> render_change()

    choose_customer(lv, destination_gln)

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-step-labels.is-current")
    refute has_element?(lv, "#serial-generation-shipper-now-locked")
    refute has_element?(lv, "#serial-generation-print-now-hint")
    assert has_element?(lv, "#serial-generation-shipper-now.is-selected")

    assert has_element?(
             lv,
             "#serial-generation-summary",
             "1,000 serials · 20 shippers of 50 units · to Afya Customer"
           )

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{
          "to_gln" => destination_gln,
          "to_company_name" => "Untrusted name",
          "to_address" => "Untrusted address",
          "order_number" => "PO-2026-0200"
        }
      })

    batch =
      ThamaniDawa.Manufacturing.get_batch_by_product_and_no(
        organization.id,
        product.id,
        "LOT2026SHIPINTENT"
      )

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    operation =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT2026SHIPINTENT"
      )

    assert operation.create_shippers
    assert operation.sscc_quantity == 20
    assert operation.shipper_quantity == 50
    assert operation.shipper_index == 0
    assert operation.sscc_allocation_status == "pending"
    assert operation.serial_request_payload["create_shippers"] == false

    [{batch, 0}] = Manufacturing.list_batches(organization.id, product.id)
    assert batch.shipper_labels_requested
    assert batch.to_gln == destination_gln
    assert batch.to_company_name == "Afya Test Org"
    assert batch.to_address == "Nairobi, Kenya"
    assert batch.order_number == "PO-2026-0200"
    assert batch.from_gln == site.gln
  end

  test "print now accepts an uneven batch and fills the last shipper partially", %{
    conn: conn
  } do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    destination_gln = "0614141000784"

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{
        "gln" => destination_gln,
        "description" => "Afya Test Warehouse",
        "address" => "Nairobi, Kenya",
        "location" => "Nairobi",
        "company" => "Afya Test Org"
      }
    ])

    customer_fixture(organization.id, "Afya Customer", destination_gln)

    conn = log_in_user(conn, user)
    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026NONDIV",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "1000",
        "shipper_quantity" => "48"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")
    assert has_element?(lv, "#serial-generation-shipper-later.is-selected")

    lv
    |> element("#serial-wizard-prev-labels")
    |> render_click()

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{"order_number" => "PO-2026-0201"}
    })
    |> render_change()

    choose_customer(lv, destination_gln)

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    lv
    |> element("#serial-generation-shipper-now")
    |> render_click()

    assert has_element?(lv, "#serial-generation-shipper-now.is-selected")

    refute has_element?(lv, "#serial-generation-divisibility-error")

    assert has_element?(
             lv,
             "#serial-generation-summary",
             "20 shippers of 48 + 1 of 40 units"
           )
  end

  test "order and destination fields are optional during serial generation", %{conn: conn} do
    %{organization: organization, site: site, user: user, product: product} =
      manufacturer_session(conn)

    conn = log_in_user(conn, user)
    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOTDEFERRED",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "10",
        "shipper_quantity" => "5"
      }
    })
    |> render_submit()

    render_async(lv)

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-step-labels.is-current")
    assert has_element?(lv, "#serial-generation-summary", "10 serials")

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{
          "order_intent" => "order",
          "order_number" => "",
          "to_gln" => "",
          "to_company_name" => "",
          "to_address" => ""
        }
      })

    batch =
      ThamaniDawa.Manufacturing.get_batch_by_product_and_no(
        organization.id,
        product.id,
        "LOTDEFERRED"
      )

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    operation =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOTDEFERRED"
      )

    assert {:ok, _allocated} =
             ThamaniDawa.Manufacturing.Operations.allocate_identifiers(operation.id)

    [{batch, 10}] = Manufacturing.list_batches(organization.id, product.id)
    assert batch.order_number in [nil, ""]
    assert batch.to_gln in [nil, ""]
    assert batch.to_company_name in [nil, ""]
    assert batch.to_address in [nil, ""]
    assert batch.from_gln == site.gln

    request =
      Enum.find(ThamaniDawa.GS1.MemberApiStub.serial_requests(), &(&1["barcode"] == product.gtin))

    assert request["create_shippers"] == false
    refute Map.has_key?(request, "to")
    refute Map.has_key?(request, "order_number")
    assert Manufacturing.list_sscc_groups(organization.id, product.id) == []
  end

  test "serial and SSCC eye links open org-scoped drill-downs", %{conn: conn} do
    %{organization: organization, site: site, user: user, product: product} =
      manufacturer_session(conn)

    batch = manufacturer_batch_fixture(organization.id, product.id)

    assert {:ok, %{serials: [_ | _]}} =
             Manufacturing.generate_primary_serials(
               organization.id,
               product,
               %{
                 "batch_no" => batch.batch_no,
                 "production_date" => Date.to_iso8601(batch.production_date),
                 "expiry_date" => Date.to_iso8601(batch.expiry_date)
               },
               3,
               manufacturer_session_gln(user)
             )

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{
        "gln" => "0614141000784",
        "description" => "Afya Test Org",
        "address" => "Nairobi, Kenya",
        "location" => "Nairobi",
        "company" => "Afya Test Org"
      }
    ])

    conn = log_in_user(conn, user)

    {:ok, serials, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials")
    await_gs1(serials)
    # Batches and serials come from the GS1 member API (stubbed here).
    refute has_element?(serials, "#manufacturer-serials-loading")
    assert has_element?(serials, "#serial-batch-#{batch.batch_no}", "3")
    assert has_element?(serials, "#primary-serial-batch-details")
    assert has_element?(serials, "#primary-serial-gtin", product.gtin)
    assert has_element?(serials, "#primary-serial-batch-number", batch.batch_no)

    assert has_element?(
             serials,
             "#primary-serial-batch-created-at",
             ThamaniDawaWeb.TimeFormat.datetime(batch.inserted_at)
           )

    assert has_element?(serials, "#primary-serial-production-date")
    assert has_element?(serials, "#primary-serial-expiry-date")

    assert has_element?(
             serials,
             "#serial-batch-created-at-#{batch.batch_no}",
             ThamaniDawaWeb.TimeFormat.datetime(batch.inserted_at)
           )

    # The batch shows ten serials at a time. View all serials sits in the
    # card header. The footer is the shared pager.
    assert has_element?(serials, "#serial-preview-card #view-all-serials", "View all serials")
    assert has_element?(serials, "#serial-preview-pager", "1 to 3 of 3 serials")
    refute has_element?(serials, "#serial-preview-more")
    assert has_element?(serials, "#serial-label-preview [phx-hook=DataMatrix]")
    assert has_element?(serials, "#serial-label-sample-datamatrix[data-gs1-text*='(17)']")

    assert has_element?(
             serials,
             "#serial-label-sample",
             "MFD #{Calendar.strftime(batch.production_date, "%d.%m.%Y")}"
           )

    assert has_element?(serials, "#export-batch-serials")
    assert has_element?(serials, "#export-serial-labels-svg[data-url*='/serials/labels']")
    refute has_element?(serials, "#export-serial-labels-svg[data-labels]")
    assert has_element?(serials, "#export-serial-labels-zip[phx-hook=SerialLabelsZip]")
    assert has_element?(serials, "#export-serial-labels-zip[data-url*='/serials/labels']")
    refute has_element?(serials, "#batch-shipper-ssccs")

    assert has_element?(
             serials,
             "#prepare-batch-shippers[href^='/manufacturer/aggregations/batches/#{batch.id}/prepare?']",
             "Create shippers"
           )

    return_path = ~p"/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}"

    {:ok, prepare, _html} =
      live(
        conn,
        ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare?#{%{return_to: return_path}}"
      )

    assert has_element?(
             prepare,
             "#prepare-shippers-back[href='#{return_path}']",
             "Back to Batches"
           )

    assert has_element?(prepare, "h1", "Create shippers")
    assert has_element?(prepare, "#prepare-batch-number", batch.batch_no)
    assert has_element?(prepare, "#prepare-batch-gtin", product.gtin)
    assert has_element?(prepare, "#prepare-batch-serials", "3")
    assert has_element?(prepare, "#prepare-batch-packed", "0 of 3")
    assert has_element?(prepare, "#prepare-shipment-parties-from", site.name)
    assert has_element?(prepare, "#prepare-shipment-parties.td-receive-route")
    assert has_element?(prepare, "#prepare-shipment-parties .td-receive-party", "Ship from")
    assert has_element?(prepare, "#prepare-shipment-parties .td-receive-route-arrow")
    assert has_element?(prepare, "#prepare-shipment-parties", site.gln)
    assert has_element?(prepare, "#prepare-shipment-parties-to", "Destination not selected")
    assert has_element?(prepare, "#registry-shipper-setup-modal", "Set up shipper packing")
    assert has_element?(prepare, "#gs1-create-sscc-warning[role='alert']", "Add a destination")

    assert has_element?(
             prepare,
             "#gs1-create-sscc-warning",
             "Choose a destination GLN or enter a delivery address"
           )

    assert has_element?(prepare, "#edit-missing-destination", "Edit destination")
    refute has_element?(prepare, "#shipper-quantity-form")
    assert has_element?(prepare, "#prepare-shipper-quantity", "Not set")
    assert has_element?(prepare, "#prepare-batch-shippers-count", "0 created")
    refute has_element?(prepare, "#view-created-shippers")
    assert has_element?(prepare, "#shipper-quantity-warning", "Set the units per shipper")
    assert has_element?(prepare, "#prepare-shipper-labels")
    assert has_element?(prepare, "#prepare-shippers-empty")
    refute has_element?(prepare, "#print-all-shipper-labels")

    prepare
    |> element("#registry-shipper-setup-modal button[aria-label='Close']")
    |> render_click()

    refute has_element?(prepare, "#registry-shipper-setup-modal")
    prepare |> element("#edit-missing-destination") |> render_click()
    assert has_element?(prepare, "#registry-shipper-setup-modal")

    prepare
    |> element("#prepare-destination-gln-input")
    |> render_keyup(%{"value" => "0614141000784"})

    render_async(prepare)

    prepare
    |> element("#prepare-destination-gln-option-0614141000784")
    |> render_click()

    prepare
    |> form("#registry-shipper-setup-form", %{
      "shipper_quantity" => %{"packs_per_shipper" => "3"}
    })
    |> render_submit()

    refute has_element?(prepare, "#registry-shipper-setup-modal")
    assert has_element?(prepare, "#prepare-shipment-parties-to", "Afya Test Org")
    assert has_element?(prepare, "#prepare-shipper-quantity", "3")
    assert has_element?(prepare, "#prepare-batch-shippers-count", "0 of 1 created")
    assert has_element?(prepare, "#change-registry-shipper-setup", "Edit shipment details")
    assert Manufacturing.get_batch!(organization.id, batch.id).packs_per_shipper == 3
    assert Manufacturing.get_batch!(organization.id, batch.id).to_gln == "0614141000784"

    {:ok, refreshed, _html} =
      live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    refute has_element?(refreshed, "#registry-shipper-setup-modal")
    assert has_element?(refreshed, "#prepare-shipment-parties-to", "Afya Test Org")
    assert has_element?(refreshed, "#prepare-shipper-quantity", "3")

    refreshed |> element("#change-registry-shipper-setup") |> render_click()
    assert has_element?(refreshed, "#registry-shipper-setup-modal")

    refreshed
    |> element("#registry-shipper-setup-modal button[aria-label='Close']")
    |> render_click()

    refute has_element?(refreshed, "#registry-shipper-setup-modal")

    assert has_element?(serials, "#manufacturer-serials th", "Serial")
    assert has_element?(serials, "#manufacturer-serial-0001", "0001")
    refute has_element?(serials, "#manufacturer-serial-0001", "(01)")
    assert has_element?(serials, "#manufacturer-serial-0003")
    assert has_element?(serials, "#primary-serial-packed", "0 of 3")

    {:ok, detailed, _html} =
      live(conn, ~p"/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}")

    await_gs1(detailed)

    assert has_element?(detailed, "#primary-serial-packs-per-shipper", "3")

    assert has_element?(serials, "#open-print-labels", "Print serial labels")
    refute has_element?(serials, "#print-batch-shipper-labels")

    serials |> element("#open-print-labels") |> render_click()
    assert has_element?(serials, "#print-labels-modal")
    # Labels are printed from the batch's full serial list, not drawn here.
    assert has_element?(
             serials,
             "#print-batch-labels[phx-hook=SerialLabelsPrint][data-expected='3']",
             "Print 3 labels"
           )

    assert has_element?(serials, "#print-batch-labels[data-url*='/serials/labels']")
    refute has_element?(serials, "#print-labels-sheet")

    serials |> element("#cancel-print-labels") |> render_click()
    refute has_element?(serials, "#print-labels-modal")

    {:ok, view, _html} =
      live(
        conn,
        ~p"/manufacturer/products/#{product.gtin}/serials?batch=#{batch.batch_no}&view=serials&return_to=/manufacturer/products"
      )

    await_gs1(view)

    assert has_element?(view, "#view-serials-back[href*='batch=#{batch.batch_no}']")
    assert has_element?(view, "#view-serials-count", "3")
    assert has_element?(view, "#manufacturer-serial-0002", "0002")
    refute has_element?(view, "#manufacturer-serial-0002", "(01)")
    assert has_element?(view, "#manufacturer-serial-0002", batch.batch_no)

    view |> element("#manufacturer-serial-0002") |> render_click()
    assert has_element?(view, "#serial-preview-modal", "Serial 0002")
    view |> element("#close-serial-preview") |> render_click()
    refute has_element?(view, "#serial-preview-modal")

    view |> form("#manufacturer-serial-search-form", search: "nope") |> render_change()
    assert has_element?(view, "#view-serials-empty")

    csv =
      conn
      |> get(
        ~p"/manufacturer/products/#{product.gtin}/batches/#{batch.batch_no}/serials/export?format=csv"
      )
      |> response(200)

    assert csv =~ "gtin,batch,production_date,expiry_date,serial,status,sscc,shipper_index"
    assert csv =~ "#{product.gtin},#{batch.batch_no},"
    assert csv =~ ",0003,"

    labels =
      conn
      |> get(~p"/manufacturer/products/#{product.gtin}/batches/#{batch.batch_no}/serials/labels")
      |> json_response(200)

    assert labels["serials"] == ["0001", "0002", "0003"]
    assert labels["gtin"] == product.gtin
    assert labels["batch"] == batch.batch_no

    {:ok, ssccs, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/ssccs")
    assert has_element?(ssccs, "#manufacturer-sscc-empty-state")
  end

  test "batch sections expose SSCCs and preserve the selected batch and return route", %{
    conn: conn
  } do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    batch = manufacturer_batch_fixture(organization.id, product.id)

    assert {:ok, _} =
             Manufacturing.generate_primary_serials(
               organization.id,
               product,
               %{
                 "batch_no" => batch.batch_no,
                 "production_date" => Date.to_iso8601(batch.production_date),
                 "expiry_date" => Date.to_iso8601(batch.expiry_date)
               },
               3,
               manufacturer_session_gln(user)
             )

    conn = log_in_user(conn, user)

    path =
      ~p"/manufacturer/products/#{product.gtin}/serials?#{[batch: batch.batch_no, return_to: "/manufacturer/products"]}"

    {:ok, view, _} = live(conn, path)
    await_gs1(view)

    assert has_element?(view, "#serial-batch-tab-serials[aria-current=page]")
    assert has_element?(view, "#batch-shipper-panel[hidden]")
    view |> element("#serial-batch-tab-shippers") |> render_click()
    assert has_element?(view, "#serial-batch-tab-shippers[aria-current=page]")
    refute has_element?(view, "#batch-shipper-panel[hidden]")
    assert has_element?(view, "#serial-batch-serials-panel[hidden]")
    assert has_element?(view, "#batch-shippers-empty", "No shipper SSCCs yet")

    assert has_element?(
             view,
             "#serial-batch-tab-details[href*='batch=#{batch.batch_no}'][href*='return_to=']"
           )

    assert has_element?(view, "#batch-shippers-create[href*='return_to=']")

    shipper =
      ThamaniDawa.Repo.insert!(%ThamaniDawa.Manufacturing.ShipperSscc{
        organization_id: organization.id,
        code: "261640050560000998",
        gtin: product.gtin,
        batch: batch.batch_no,
        count_of_trade_items: 3
      })

    {:ok, reloaded, _} = live(conn, path <> "&section=shippers")
    await_gs1(reloaded)
    refute has_element?(reloaded, "#batch-shipper-panel[hidden]")
    refute has_element?(reloaded, "#batch-shippers-empty")
    assert has_element?(reloaded, "#batch-shipper-#{shipper.id}", shipper.code)

    assert has_element?(
             reloaded,
             "#batch-shipper-view-#{shipper.id}[href^='/manufacturer/aggregations/ssccs/#{shipper.id}'][href*='return_to=']"
           )

    refute has_element?(reloaded, "#batch-shipper-ship-#{shipper.id}")

    ThamaniDawa.Repo.update!(Ecto.Changeset.change(shipper, status: "completed"))
    {:ok, shippable, _} = live(conn, path <> "&section=shippers")
    await_gs1(shippable)

    assert has_element?(
             shippable,
             "#batch-shipper-ship-#{shipper.id}[href*='shipper_id=#{shipper.id}'][href*='return_to=']"
           )

    reloaded |> element("#serial-batch-tab-details") |> render_click()
    refute has_element?(reloaded, "#serial-batch-details-panel[hidden]")
    assert has_element?(reloaded, "#batch-shipper-panel[hidden]")
    assert has_element?(reloaded, "#primary-serial-batch-number", batch.batch_no)
  end

  test "shippers tab pages 50 SSCCs at a time", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    batch = manufacturer_batch_fixture(organization.id, product.id)

    assert {:ok, _} =
             Manufacturing.generate_primary_serials(
               organization.id,
               product,
               %{
                 "batch_no" => batch.batch_no,
                 "production_date" => Date.to_iso8601(batch.production_date),
                 "expiry_date" => Date.to_iso8601(batch.expiry_date)
               },
               1,
               manufacturer_session_gln(user)
             )

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert_all(
      ShipperSscc,
      Enum.map(1..51, fn n ->
        %{
          organization_id: organization.id,
          code: "PGS#{batch.id}#{String.pad_leading(Integer.to_string(n), 3, "0")}",
          gtin: product.gtin,
          batch: batch.batch_no,
          count_of_trade_items: 1,
          status: "available",
          trackiq_status: "not_started",
          packed_serials: [],
          inserted_at: DateTime.add(now, n, :second),
          updated_at: now
        }
      end)
    )

    newest = "PGS#{batch.id}051"
    oldest = "PGS#{batch.id}001"
    conn = log_in_user(conn, user)

    path =
      ~p"/manufacturer/products/#{product.gtin}/serials?#{[batch: batch.batch_no, section: "shippers"]}"

    {:ok, view, _} = live(conn, path)
    await_gs1(view)

    assert has_element?(view, "#serial-batch-tab-shippers", "51")
    assert has_element?(view, "#batch-shippers-pager", "1 to 50 of 51 shippers")
    assert has_element?(view, "#batch-shipper-ssccs", newest)
    refute has_element?(view, "#batch-shipper-ssccs", oldest)
    assert shipper_row_count(view) == 50

    view |> element("#batch-shippers-pager a[aria-label='Next page']") |> render_click()

    assert_patch(
      view,
      ~p"/manufacturer/products/#{product.gtin}/serials?#{[batch: batch.batch_no, section: "shippers", shipper_page: 2]}"
    )

    assert has_element?(view, "#serial-batch-tab-shippers", "51")
    assert has_element?(view, "#batch-shippers-pager", "51 to 51 of 51 shippers")
    assert has_element?(view, "#batch-shipper-ssccs", oldest)
    refute has_element?(view, "#batch-shipper-ssccs", newest)
    assert shipper_row_count(view) == 1
  end

  defp shipper_row_count(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#batch-shipper-ssccs tbody tr")
    |> Enum.count()
  end

  test "destination gln input shows only the gln when the company name is blank", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    conn = log_in_user(conn, user)

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        to_gln: "0614141000784",
        to_company_name: ""
      })

    {:ok, prepare, _html} =
      live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    assert has_element?(prepare, "#registry-shipper-setup-modal")
    assert has_element?(prepare, "#prepare-destination-gln-selected", "0614141000784")
    assert has_element?(prepare, "#prepare-shipment-parties-to", "0614141000784")
  end

  test "label resolves From/To names from GLNs for older shippers", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    site = ThamaniDawa.Sites.get_site!(user.organization_id, user.current_site_id)

    ThamaniDawa.GS1.MemberApiStub.put_glns([
      %{
        "gln" => "0614141000784",
        "description" => "Test Licensee",
        "address" => "Nairobi, Kenya",
        "location" => "Nairobi",
        "company" => "Afya Test Org"
      },
      %{
        "gln" => site.gln,
        "description" => site.name,
        "address" => site.address,
        "location" => "Nairobi",
        "company" => site.name
      }
    ])

    shipper =
      ThamaniDawa.Repo.insert!(%ThamaniDawa.Manufacturing.ShipperSscc{
        organization_id: organization.id,
        code: "261640050560000999",
        gtin: product.gtin,
        batch: "B1",
        from_gln: site.gln,
        to_gln: "0614141000784",
        count_of_trade_items: 5
      })

    {:ok, label, _html} =
      live(log_in_user(conn, user), ~p"/manufacturer/sscc/#{shipper.id}/label")

    assert has_element?(label, "#sscc-label-from-#{shipper.id}", site.name)
    gs = <<29>>
    assert has_element?(label, "#sscc-label-barcode-#{shipper.id}[data-barcode^='#{gs}00']")
    assert has_element?(label, "#sscc-label-barcode-#{shipper.id}[data-barcode*='#{gs}01']")
    refute has_element?(label, "#sscc-label-barcode-#{shipper.id}[data-barcode*='#{gs}02']")

    saved = ThamaniDawa.Repo.get!(ThamaniDawa.Manufacturing.ShipperSscc, shipper.id)
    assert saved.from_company_name == site.name
    assert saved.to_company_name not in [nil, ""]
    assert has_element?(label, "#sscc-label-to-#{shipper.id}", saved.to_company_name)
    assert has_element?(label, "#sscc-label-content-#{shipper.id}")
    assert has_element?(label, "#sscc-label-quantity-#{shipper.id}", "5")
  end

  test "serial generation redirects to the product serials page and updates when allocation completes",
       %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    organization = allow_stock_serialization(organization)
    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026GEN",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    render_async(lv)
    assert has_element?(lv, "#serial-wizard-subtitle", "Order details")
    assert has_element?(lv, ~s(input[name="serial_generation[order_intent]"][value="order"]))

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{"order_intent" => "stock"}
      })

    batch =
      ThamaniDawa.Manufacturing.get_batch_by_product_and_no(
        organization.id,
        product.id,
        "LOT2026GEN"
      )

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026GEN"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    {:ok, serials_lv, _html} = live(conn, expected_path)
    assert has_element?(serials_lv, "#serial-allocation-pending", "LOT2026GEN")
    refute has_element?(serials_lv, "#serial-batches-empty")

    op =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT2026GEN"
      )

    assert {:ok, _updated} = ThamaniDawa.Manufacturing.Operations.allocate_identifiers(op.id)
    await_gs1(serials_lv)

    assert has_element?(serials_lv, "#selected-serial-batch", "LOT2026GEN")
    refute has_element?(serials_lv, "#serial-allocation-pending")

    # Arming SSCC allocation reuses the operation, but must not resurrect the
    # serial-generation banner after product serials are already complete.
    operation =
      ThamaniDawa.Repo.get!(ThamaniDawa.Manufacturing.GenerationOperation, op.id)

    operation
    |> Ecto.Changeset.change(status: "allocating", sscc_allocation_status: "pending")
    |> ThamaniDawa.Repo.update!()

    {:ok, sscc_phase_lv, _html} = live(conn, expected_path)
    refute has_element?(sscc_phase_lv, "#serial-allocation-pending")
    refute has_element?(sscc_phase_lv, "#serial-allocation-error")
  end

  test "reconciles an uncertain serial check from the serials page", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    organization = allow_stock_serialization(organization)
    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026GS1CHECK",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{"order_intent" => "stock"}
      })

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026GS1CHECK"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    serials_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026GS1CHECK"
    {:ok, serials_lv, _html} = live(conn, serials_path)

    op =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT2026GS1CHECK"
      )

    ThamaniDawa.GS1.MemberApiStub.fail_next(:unavailable)
    assert {:ok, _result} = ThamaniDawa.Manufacturing.Operations.allocate_identifiers(op.id)
    await_gs1(serials_lv)

    if has_element?(serials_lv, "#reconcile-serial-allocation") do
      assert has_element?(
               serials_lv,
               "#serial-allocation-error",
               "couldn't confirm whether GS1 created"
             )

      serials_lv
      |> element("#reconcile-serial-allocation")
      |> render_click()
    end

    assert has_element?(serials_lv, "#selected-serial-batch", "LOT2026GS1CHECK")
    refute has_element?(serials_lv, "#serial-allocation-error")
    refute has_element?(serials_lv, "#reconcile-serial-allocation")
  end

  test "shows the GS1 rejection reason and a way back to generation when serials fail", %{
    conn: conn
  } do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    organization = allow_stock_serialization(organization)
    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOT2026GS1FAILED",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    lv
    |> form("#manufacturer-serial-generation-form")
    |> render_submit()

    assert has_element?(lv, "#serial-wizard-subtitle", "Labels")

    redirect =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{
        "serial_generation" => %{"order_intent" => "stock"}
      })

    expected_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026GS1FAILED"
    assert {:error, {:live_redirect, %{to: ^expected_path}}} = redirect

    serials_path = "/manufacturer/products/#{product.gtin}/serials?batch=LOT2026GS1FAILED"
    {:ok, serials_lv, _html} = live(conn, serials_path)

    op =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOT2026GS1FAILED"
      )

    ThamaniDawa.GS1.MemberApiStub.fail_next({:invalid, "GTIN is not registered"})

    assert {:ok, _failed} = ThamaniDawa.Manufacturing.Operations.allocate_identifiers(op.id)
    await_gs1(serials_lv)

    assert has_element?(
             serials_lv,
             "#serial-allocation-error",
             "Serials rejected the request: GTIN is not registered"
           )

    assert has_element?(serials_lv, "#retry-failed-generation", "Set up serials again")
    refute has_element?(serials_lv, "#reconcile-serial-allocation")
  end

  test "print label opens and closes the modal without leaving the SSCC list", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    sscc =
      Repo.insert!(%ShipperSscc{
        organization_id: organization.id,
        code: "061600000000000018",
        gtin: product.gtin,
        batch: "LISTLABEL",
        count_of_trade_items: 3
      })

    conn = log_in_user(conn, user)

    {:ok, lv, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/ssccs")

    assert has_element?(lv, "#shipper-row-#{sscc.id}")
    refute has_element?(lv, "#shipper-label-modal")

    lv |> element("#print-label-#{sscc.id}") |> render_click()

    assert has_element?(lv, "#shipper-label-modal")
    assert has_element?(lv, "#print-manufacturer-label")
    assert has_element?(lv, "#manufacturer-product-ssccs")
    assert has_element?(lv, "#ssccs-back")

    lv |> element("#shipper-label-modal button[aria-label='Close']") |> render_click()

    refute has_element?(lv, "#shipper-label-modal")
    assert has_element?(lv, "#manufacturer-product-ssccs")
  end

  test "a view-only user cannot reconcile serials with GS1", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)
    organization = allow_stock_serialization(organization)
    admin_conn = log_in_user(conn, user)

    {:ok, lv, _html} =
      live(admin_conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")

    lv
    |> form("#manufacturer-serial-generation-form", %{
      "serial_generation" => %{
        "batch_no" => "LOTVIEWERCHECK",
        "production_date" => "2026-11-20",
        "expiry_date" => "2027-11-20",
        "primary_quantity" => "4",
        "shipper_quantity" => "2"
      }
    })
    |> render_submit()

    lv |> form("#manufacturer-serial-generation-form") |> render_submit()

    {:error, {:live_redirect, _}} =
      lv
      |> element("#manufacturer-serial-generation-form")
      |> render_submit(%{"serial_generation" => %{"order_intent" => "stock"}})

    op =
      ThamaniDawa.Manufacturing.Operations.generation_status_for_product(
        organization.id,
        product.id,
        "LOTVIEWERCHECK"
      )

    ThamaniDawa.Manufacturing.GenerationOperation
    |> Repo.get!(op.id)
    |> Ecto.Changeset.change(
      status: "reconciliation_required",
      serial_allocation_status: "reconciliation_required"
    )
    |> Repo.update!()

    viewer = view_only_manufacturer_user(organization)
    viewer_conn = log_in_user(build_conn(), viewer)

    {:ok, serials_lv, _html} =
      live(viewer_conn, ~p"/manufacturer/products/#{product.gtin}/serials?batch=LOTVIEWERCHECK")

    refute has_element?(serials_lv, "#reconcile-serial-allocation")

    assert render_click(serials_lv, "reconcile_serials", %{}) =~
             "You do not have permission for that action."

    assert Repo.get!(ThamaniDawa.Manufacturing.GenerationOperation, op.id).status ==
             "reconciliation_required"
  end

  test "the bare create-shippers route sends the user back to aggregation", %{conn: conn} do
    %{user: user} = manufacturer_session(conn)
    conn = log_in_user(conn, user)

    assert {:error, {:live_redirect, %{to: "/manufacturer/aggregations"}}} =
             live(conn, ~p"/manufacturer/aggregations/prepare")
  end

  defp view_only_manufacturer_user(organization) do
    import Ecto.Query

    admin = user_fixture(%{organization_id: organization.id})
    admin_scope = ThamaniDawa.Authorization.scope_for_user(admin)
    viewer = staff_fixture(%{organization_id: organization.id, role: :manufacturer})

    Repo.delete_all(
      from ur in ThamaniDawa.Authorization.UserOrgRole, where: ur.user_id == ^viewer.id
    )

    {:ok, role} =
      ThamaniDawa.Authorization.create_role(admin_scope, %{
        "name" => "Viewer #{System.unique_integer([:positive])}",
        "capabilities" => [ThamaniDawa.Authorization.Catalog.key_string(:mfg_view)]
      })

    {:ok, _} = ThamaniDawa.Authorization.assign_roles(admin_scope, viewer, [role.id])
    viewer
  end

  defp manufacturer_session_gln(user) do
    ThamaniDawa.Sites.get_site!(user.organization_id, user.current_site_id).gln
  end

  test "a batch made in another system is stored locally and can be exported", %{conn: conn} do
    %{organization: organization, user: user, product: product} = manufacturer_session(conn)

    ThamaniDawa.GS1.MemberApiStub.post_create_serials(%{
      "barcode" => product.gtin,
      "batch" => "EXTUI",
      "production" => "260101",
      "expiry" => "280101",
      "trade_item_qty" => "3",
      "create_shippers" => false
    })

    conn = log_in_user(conn, user)

    {:ok, serials, _html} =
      live(conn, ~p"/manufacturer/products/#{product.gtin}/serials?batch=EXTUI")

    await_gs1(serials)

    batch =
      Repo.get_by!(Manufacturing.Batch,
        organization_id: organization.id,
        manufacturer_product_id: product.id,
        batch_no: "EXTUI"
      )

    assert batch.source == "external"
    assert has_element?(serials, "#export-batch-serials[href*='format=xlsx']")
    assert has_element?(serials, "#export-batch-serials-csv[href*='format=csv']")
    refute has_element?(serials, "#export-unavailable-reason")
    assert has_element?(serials, "#export-serial-labels-svg[data-url*='/serials/labels']")
  end
end
