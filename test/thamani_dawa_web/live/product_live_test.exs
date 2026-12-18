defmodule ThamaniDawaWeb.ProductLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ProductsFixtures
  import ThamaniDawa.SitesFixtures
  import ThamaniDawa.BatchesFixtures
  import ThamaniDawa.SuppliersFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Products

  setup do
    admin = user_fixture()
    site = site_fixture(%{organization_id: admin.organization_id})
    admin = admin |> Ecto.Changeset.change(current_site_id: site.id) |> ThamaniDawa.Repo.update!()
    {:ok, admin: admin, site: site}
  end

  defp skip_gtin_scan(lv) do
    lv |> form("#gtin-scan-form", gtin_search: "") |> render_submit()
  end

  describe "index" do
    test "lists products for the organization", %{conn: conn, admin: admin} do
      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Test Aspirin"
        })

      {:ok, lv, html} = live(log_in_user(conn, admin), ~p"/org/products")

      assert html =~ "Test Aspirin"
      assert has_element?(lv, "#products-#{product.id}")
      assert has_element?(lv, "#btn-add-stock-#{product.id}")
      assert has_element?(lv, "#btn-edit-#{product.id}")

      assert has_element?(lv, "#stock-total-#{product.id}")
      assert has_element?(lv, "#products-#{product.id} [data-label='Org-wide stock']")
      refute has_element?(lv, "#stock-breakdown-#{product.id}")
    end

    test "renders sidebar with correct hook for persistence", %{conn: conn, admin: admin} do
      {:ok, lv, html} = live(log_in_user(conn, admin), ~p"/org/products")

      assert has_element?(lv, "#sidebar-shell")
      assert has_element?(lv, "#sidebar-toggle")
      assert has_element?(lv, "#sidebar-aside")
      assert html =~ "Sidebar"
    end

    test "hides Sync from GS1 until the organization has a GS1 API key", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      refute has_element?(lv, "#sync-org-products")
      refute has_element?(lv, "#products-empty-sync")
      assert has_element?(lv, "#products-empty-new", "Add product")
    end

    test "syncs GTINs from GS1 into the empty catalogue", %{conn: conn, admin: admin} do
      save_gs1_key(admin)
      gtin = unique_gtin()

      MemberApiStub.put_products([
        %{
          "gtin" => gtin,
          "name" => "GS1 Panadol",
          "description" => "Paracetamol 500mg",
          "status" => "active"
        }
      ])

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      assert has_element?(lv, "#sync-org-products")
      assert has_element?(lv, "#products-empty-sync", "Sync from GS1")
      assert has_element?(lv, ~s(#products-empty-sync[phx-disable-with="Syncing"]))
      assert has_element?(lv, ~s(#sync-org-products[phx-disable-with="Syncing"]))
      assert has_element?(lv, "#products-empty", "Products come from your GS1 member account")

      lv |> element("#products-empty-sync") |> render_click()
      html = render_async(lv)
      assert html =~ "Synced 1 product from GS1."
      assert html =~ "Paracetamol 500mg"
      assert html =~ gtin
      refute has_element?(lv, "#products-empty")

      product = Products.get_product_by_gtin(admin.organization_id, gtin)
      assert product.brand_name == "GS1 Panadol"
    end

    test "opens the add-product modal and closes it again on cancel", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      assert has_element?(lv, "#product-new-button")
      refute has_element?(lv, "#product-modal")

      html = lv |> element("#product-new-button") |> render_click()

      assert has_element?(lv, "#product-modal")
      assert html =~ "Add a product"
      assert has_element?(lv, "#product-new-button")

      lv |> element("#product-modal button[aria-label='Cancel']") |> render_click()

      refute has_element?(lv, "#product-modal")
      assert has_element?(lv, "#product-new-button")
    end

    test "creates a new product", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()
      skip_gtin_scan(lv)

      lv
      |> form("form[phx-submit='save']",
        product: %{
          generic_name: "New Panadol",
          brand_name: "Panadol",
          category: "Painkiller",
          uom: "PK",
          gtin: unique_gtin(),
          price: "50"
        }
      )
      |> render_submit()

      html = render(lv)
      assert html =~ "Product created."
      assert html =~ "New Panadol"
    end

    test "edits an existing product without duplicating it in the stream", %{
      conn: conn,
      admin: admin
    } do
      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Old Name"
        })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#products-#{product.id} a", "Edit") |> render_click()

      lv
      |> form("form[phx-submit='save']",
        product: %{
          price: "100",
          generic_name: "Updated Name"
        }
      )
      |> render_submit()

      html = render(lv)
      assert html =~ "Product updated."
      assert html =~ "Updated Name"
      refute html =~ "Old Name"

      assert html |> String.split("id=\"products-#{product.id}\"") |> length() == 2
    end

    test "searches products", %{conn: conn, admin: admin} do
      product_fixture(%{organization_id: admin.organization_id, generic_name: "Panadol"})
      product_fixture(%{organization_id: admin.organization_id, generic_name: "Amoxil"})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      assert render(lv) =~ "Panadol"
      assert render(lv) =~ "Amoxil"

      lv |> form("form[phx-change='search']", search: "panadol") |> render_change()

      html = render(lv)
      assert html =~ "Panadol"
      refute html =~ "Amoxil"
    end

    test "clearing the search box shows every product again", %{conn: conn, admin: admin} do
      product_fixture(%{organization_id: admin.organization_id, generic_name: "Panadol"})
      product_fixture(%{organization_id: admin.organization_id, generic_name: "Amoxil"})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> form("form[phx-change='search']", search: "panadol") |> render_change()
      refute render(lv) =~ "Amoxil"

      lv |> form("form[phx-change='search']", search: "") |> render_change()

      html = render(lv)
      assert html =~ "Panadol"
      assert html =~ "Amoxil"
    end

    test "filters by category", %{conn: conn, admin: admin} do
      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Panadol",
        category: "Painkiller"
      })

      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Amoxil",
        category: "Antibiotic"
      })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      render_click(lv, "set_filter", %{"field" => "category", "value" => "Painkiller"})

      html = render(lv)
      assert html =~ "Panadol"
      refute html =~ "Amoxil"
      assert has_element?(lv, "#products-chip-category", "Painkiller")
    end

    test "filters by status", %{conn: conn, admin: admin} do
      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Panadol",
        is_active: true
      })

      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Amoxil",
        is_active: false
      })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      refute has_element?(lv, "#products-filters-form")
      refute render(lv) =~ "Over-the-counter"
      refute render(lv) =~ "Dangerous drug"

      render_click(lv, "set_filter", %{"field" => "status", "value" => "inactive"})

      html = render(lv)
      assert html =~ "Amoxil"
      refute html =~ "Panadol"
      assert has_element?(lv, "#products-chip-status", "Inactive")
    end

    test "clearing a category filter shows every product again", %{conn: conn, admin: admin} do
      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Panadol",
        category: "Painkiller"
      })

      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Amoxil",
        category: "Antibiotic"
      })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      render_click(lv, "set_filter", %{"field" => "category", "value" => "Painkiller"})

      refute render(lv) =~ "Amoxil"

      render_click(lv, "set_filter", %{"field" => "category", "value" => ""})

      html = render(lv)
      assert html =~ "Panadol"
      assert html =~ "Amoxil"
    end

    test "search and category filters combine", %{conn: conn, admin: admin} do
      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Panadol Extra",
        category: "Painkiller"
      })

      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Panadol Kids",
        category: "Painkiller"
      })

      product_fixture(%{
        organization_id: admin.organization_id,
        generic_name: "Amoxil",
        category: "Antibiotic"
      })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      render_click(lv, "set_filter", %{"field" => "category", "value" => "Painkiller"})

      lv |> form("form[phx-change='search']", search: "extra") |> render_change()

      html = render(lv)
      assert html =~ "Panadol Extra"
      refute html =~ "Panadol Kids"
      refute html =~ "Amoxil"
    end

    test "live-validates the new product form", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()
      skip_gtin_scan(lv)

      html =
        lv
        |> form("form[phx-submit='save']", product: %{generic_name: "Panadol", price: ""})
        |> render_change()

      assert html =~ "can&#39;t be blank"
    end

    test "a non-numeric GTIN shows a validation error instead of crashing", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()
      skip_gtin_scan(lv)

      html =
        lv
        |> form("form[phx-submit='save']",
          product: %{generic_name: "Panadol", uom: "U2", price: "50", gtin: "abc"}
        )
        |> render_change()

      assert html =~ "is not a valid GTIN"
    end

    test "shows an error and does not create a product when required fields are missing", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()
      skip_gtin_scan(lv)

      html =
        lv
        |> form("form[phx-submit='save']", product: %{generic_name: "No Price Drug", price: ""})
        |> render_submit()

      assert html =~ "can&#39;t be blank"

      refute Enum.any?(
               ThamaniDawa.Products.list_products(admin.organization_id),
               &(&1.generic_name == "No Price Drug")
             )
    end

    test "shows an error and does not create a product with no name at all", %{
      conn: conn,
      admin: admin
    } do
      before_count = length(ThamaniDawa.Products.list_products(admin.organization_id))

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()
      skip_gtin_scan(lv)

      html =
        lv
        |> form("form[phx-submit='save']", product: %{price: "50"})
        |> render_submit()

      assert html =~ "enter a generic or brand name"
      assert length(ThamaniDawa.Products.list_products(admin.organization_id)) == before_count
    end

    test "shows an error and does not persist an invalid edit", %{conn: conn, admin: admin} do
      product =
        product_fixture(%{organization_id: admin.organization_id, generic_name: "Keep Me"})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#products-#{product.id} a", "Edit") |> render_click()

      html =
        lv
        |> form("form[phx-submit='save']", product: %{price: ""})
        |> render_submit()

      assert html =~ "can&#39;t be blank"

      assert %{generic_name: "Keep Me"} =
               ThamaniDawa.Products.get_product!(admin.organization_id, product.id)
    end
  end

  describe "GTIN lookup" do
    test "adding a product starts at the scan step, not the form", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()

      assert has_element?(lv, "#gtin-scan-step")
      refute has_element?(lv, "#product-form")
    end

    test "editing an existing product skips the scan step and goes straight to the form", %{
      conn: conn,
      admin: admin
    } do
      product = product_fixture(%{organization_id: admin.organization_id})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/edit")

      refute has_element?(lv, "#gtin-scan-step")
      assert has_element?(lv, "#product-form")
    end

    test "the scan box echoes back what's typed", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()

      html =
        lv
        |> form("#gtin-scan-form", gtin_search: "123")
        |> render_change()

      assert html =~ ~s(value="123")
    end

    test "a crashed lookup task shows the provider-error state", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      Req.Test.allow(ThamaniDawa.GtinLookup, self(), lv.pid)

      Req.Test.stub(ThamaniDawa.GtinLookup, fn _conn -> raise "boom" end)

      lv |> element("#product-new-button") |> render_click()

      lv
      |> form("#gtin-scan-form", gtin_search: unique_gtin())
      |> render_submit()

      html = render_async(lv, 1_000)

      assert html =~ "Couldn&#39;t reach the lookup service"
    end

    test "a match prefills only the supported fields for review before save", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      Req.Test.allow(ThamaniDawa.GtinLookup, self(), lv.pid)

      Req.Test.stub(ThamaniDawa.GtinLookup, fn conn ->
        Req.Test.json(conn, [
          %{
            "brandName" => [%{"value" => "Panadol"}],
            "productDescription" => [%{"value" => "Paracetamol 500mg Tablets"}],
            "gs1Licence" => %{"licenseeName" => "GlaxoSmithKline"},
            "netContent" => [%{"value" => "100", "unitCode" => "H87"}]
          }
        ])
      end)

      lv |> element("#product-new-button") |> render_click()

      lv
      |> form("#gtin-scan-form", gtin_search: unique_gtin())
      |> render_submit()

      html = render_async(lv, 1_000)

      assert has_element?(lv, "#product-form")
      refute has_element?(lv, "#gtin-scan-step")
      assert html =~ "Match found"
      assert html =~ "Panadol"
      assert html =~ "Paracetamol 500mg Tablets"
      assert html =~ "GlaxoSmithKline"

      refute Enum.any?(
               ThamaniDawa.Products.list_products(admin.organization_id),
               &(&1.brand_name == "Panadol")
             )
    end

    test "no match still advances to the form, prefilled with just the scanned GTIN", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      Req.Test.allow(ThamaniDawa.GtinLookup, self(), lv.pid)

      Req.Test.stub(ThamaniDawa.GtinLookup, fn conn -> Req.Test.json(conn, []) end)

      gtin = unique_gtin()

      lv |> element("#product-new-button") |> render_click()

      lv
      |> form("#gtin-scan-form", gtin_search: gtin)
      |> render_submit()

      html = render_async(lv, 1_000)

      assert html =~ "No match found for this GTIN"
      assert has_element?(lv, "#product-form")
      assert html =~ gtin
      assert ThamaniDawa.Products.list_products(admin.organization_id) == []
    end

    test "a provider error still advances to the form, no product created", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      Req.Test.allow(ThamaniDawa.GtinLookup, self(), lv.pid)

      Req.Test.stub(ThamaniDawa.GtinLookup, fn conn -> Plug.Conn.send_resp(conn, 500, "") end)

      lv |> element("#product-new-button") |> render_click()

      lv
      |> form("#gtin-scan-form", gtin_search: unique_gtin())
      |> render_submit()

      html = render_async(lv, 1_000)

      assert html =~ "Couldn&#39;t reach the lookup service"
      assert has_element?(lv, "#product-form")
      assert ThamaniDawa.Products.list_products(admin.organization_id) == []
    end

    test "a timed-out lookup still advances to the form, no product created", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      Req.Test.allow(ThamaniDawa.GtinLookup, self(), lv.pid)

      Req.Test.stub(ThamaniDawa.GtinLookup, fn conn ->
        Req.Test.transport_error(conn, :timeout)
      end)

      lv |> element("#product-new-button") |> render_click()

      lv
      |> form("#gtin-scan-form", gtin_search: unique_gtin())
      |> render_submit()

      html = render_async(lv, 1_000)

      assert html =~ "Lookup timed out"
      assert has_element?(lv, "#product-form")
      assert ThamaniDawa.Products.list_products(admin.organization_id) == []
    end

    test "an invalid GTIN shows a validation message instantly and stays on the scan step", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()

      html =
        lv
        |> form("#gtin-scan-form", gtin_search: "not-a-gtin")
        |> render_submit()

      assert html =~ "Please enter a valid GTIN"
      assert has_element?(lv, "#gtin-scan-step")
      refute has_element?(lv, "#product-form")
    end

    test "continuing without a GTIN advances straight to the form for manual entry", %{
      conn: conn,
      admin: admin
    } do
      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")

      lv |> element("#product-new-button") |> render_click()

      html =
        lv
        |> form("#gtin-scan-form", gtin_search: "")
        |> render_submit()

      assert has_element?(lv, "#product-form")
      refute has_element?(lv, "#gtin-scan-step")
      refute html =~ "is not a valid GTIN"
    end
  end

  describe "active-state behavior" do
    test "deactivates an active product", %{conn: conn, admin: admin} do
      product = product_fixture(%{organization_id: admin.organization_id})
      assert product.is_active

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      render_click(lv, "toggle_active", %{"id" => to_string(product.id)})

      assert %{is_active: false} =
               ThamaniDawa.Products.get_product!(admin.organization_id, product.id)
    end

    test "reactivates an inactive product", %{conn: conn, admin: admin} do
      product = product_fixture(%{organization_id: admin.organization_id})
      {:ok, _} = ThamaniDawa.Products.update_product(product, %{is_active: false})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products")
      render_click(lv, "toggle_active", %{"id" => to_string(product.id)})

      assert %{is_active: true} =
               ThamaniDawa.Products.get_product!(admin.organization_id, product.id)
    end
  end

  describe "show" do
    test "displays product details and active batches", %{conn: conn, admin: admin, site: site} do
      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Show Me Product",
          manufacturer: "GlaxoSmithKline",
          price: 99
        })

      _batch =
        batch_fixture(%{
          organization_id: admin.organization_id,
          site_id: site.id,
          product_id: product.id,
          batch_no: "BATCH001",
          remaining_quantity: 50
        })

      {:ok, lv, html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}")

      assert html =~ "Show Me Product"
      assert html =~ "99"
      assert html =~ "GlaxoSmithKline"
      assert Enum.count(Regex.scan(~r/Back to Products/, html)) == 1
      assert has_element?(lv, "#page-back", "Back to Products")
      refute has_element?(lv, ".td-back")
      assert has_element?(lv, "#product-details")
      assert has_element?(lv, "#btn-add-product-stock")
      assert has_element?(lv, "#btn-edit-product")
      assert has_element?(lv, "#btn-toggle-active-product")

      render_click(lv, "switch_stock_tab", %{"tab" => "sites"})

      assert has_element?(lv, "#batches", "BATCH001")
      assert has_element?(lv, "#batches", "Active")
    end

    test "stock tabs expose and switch their associated panels", %{conn: conn, admin: admin} do
      site_fixture(%{organization_id: admin.organization_id})
      product = product_fixture(%{organization_id: admin.organization_id})

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}")

      assert has_element?(lv, "#warehouse-stock-tab[role=tab][aria-selected=true]")
      assert has_element?(lv, "#warehouse-stock-panel[role=tabpanel]")

      lv |> element("#sites-stock-tab") |> render_click()

      assert has_element?(lv, "#sites-stock-tab[role=tab][aria-selected=true]")
      assert has_element?(lv, "#sites-stock-panel[role=tabpanel]")
      # The inactive panel stays mounted (just visually hidden) rather than
      # being removed from the DOM — removing it would also tear down its
      # LiveView stream container, silently dropping any stream_insert sent
      # while that tab wasn't active.
      assert has_element?(lv, "#warehouse-stock-panel.hidden")
    end

    test "pending batch shows Pending receipt status", %{conn: conn, admin: admin, site: site} do
      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Pending Drug"
        })

      _pending =
        batch_fixture(%{
          organization_id: admin.organization_id,
          site_id: site.id,
          product_id: product.id,
          batch_no: "PENDINGLOT",
          pending: true
        })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}")
      render_click(lv, "switch_stock_tab", %{"tab" => "sites"})

      assert has_element?(lv, "#batches", "PENDINGLOT")
      assert has_element?(lv, "#batches", "Pending receipt")
    end

    test "admin can add stock and dispatch it to a site from the show page", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      site_fixture(%{organization_id: admin.organization_id})

      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Batchable Drug",
          gtin: unique_gtin()
        })

      {:ok, lv, _html} =
        live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/batches/new")

      lv
      |> form("#batch-form",
        batch: %{
          gtin: product.gtin,
          batch_no: "LOTADMIN1",
          expiry_date: "2027-06-01",
          quantity: 200
        }
      )
      |> render_submit()

      assert_patch(lv, ~p"/org/products/#{product.id}")
      html = render(lv)
      assert html =~ "Batch recorded as stock"
      assert html =~ "LOTADMIN1"
      assert html =~ "200"

      org_batch =
        hd(
          ThamaniDawa.Batches.list_undispatched_batches_for_product(
            admin.organization_id,
            product.id
          )
        )

      assert has_element?(lv, "#undispatched_batches-#{org_batch.id}")
      assert has_element?(lv, "#btn-dispatch-batch-#{org_batch.id}")

      {:ok, lv, _html} =
        live(
          log_in_user(conn, admin),
          ~p"/org/products/#{product.id}/batches/#{org_batch.id}/dispatch"
        )

      lv
      |> form("#dispatch-batch-form", dispatch: %{site_id: site.id, quantity: 200})
      |> render_submit()

      assert_patch(lv, ~p"/org/products/#{product.id}")
      html = render(lv)
      assert html =~ "Batch dispatched"
      assert html =~ "LOTADMIN1"
    end

    test "dispatching the same batch/lot to a site that already has it succeeds as a separate delivery",
         %{conn: conn, admin: admin, site: site} do
      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          gtin: unique_gtin()
        })

      org_batch =
        org_batch_fixture(%{
          organization_id: admin.organization_id,
          product_id: product.id,
          gtin: product.gtin,
          batch_no: "LOTREPEAT",
          quantity: 100
        })

      # First dispatch of 20 units to the site succeeds.
      assert {:ok, _first} = ThamaniDawa.Batches.dispatch_to_site(org_batch, site.id, 20)

      org_batch = ThamaniDawa.Batches.get_batch!(admin.organization_id, org_batch.id)

      {:ok, lv, _html} =
        live(
          log_in_user(conn, admin),
          ~p"/org/products/#{product.id}/batches/#{org_batch.id}/dispatch"
        )

      # A second dispatch of more of the same batch/lot to the same site is a
      # legitimate second delivery (e.g. fulfilling a different requisition
      # from the same warehouse lot) — it must not collide with the first.
      html =
        lv
        |> form("#dispatch-batch-form", dispatch: %{site_id: site.id, quantity: 20})
        |> render_submit()

      assert_patch(lv, ~p"/org/products/#{product.id}")
      html = render(lv) <> html
      assert html =~ "Batch dispatched"

      site_batches =
        ThamaniDawa.Batches.list_pending_batches_for_site(admin.organization_id, site.id)

      assert Enum.count(site_batches, &(&1.source_batch_id == org_batch.id)) == 2
      assert Enum.any?(site_batches, &(&1.batch_no == "LOTREPEAT"))
      assert Enum.any?(site_batches, &(&1.batch_no == "LOTREPEATD2"))
    end

    test "dispatching a batch captures serial, manufacture date, and supplier, and displays them",
         %{conn: conn, admin: admin, site: site} do
      site_fixture(%{organization_id: admin.organization_id})

      product =
        product_fixture(%{
          organization_id: admin.organization_id,
          generic_name: "Traceable Drug",
          gtin: unique_gtin()
        })

      supplier = supplier_fixture(%{organization_id: admin.organization_id, name: "Acme Supply"})

      {:ok, lv, _html} =
        live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/batches/new")

      lv
      |> form("#batch-form",
        batch: %{
          gtin: product.gtin,
          batch_no: "LOTTRACE1",
          serial: "SN-12345",
          manufacture_date: "2026-01-01",
          expiry_date: "2027-06-01",
          quantity: 100,
          supplier_id: supplier.id
        }
      )
      |> render_submit()

      org_batch =
        hd(
          ThamaniDawa.Batches.list_undispatched_batches_for_product(
            admin.organization_id,
            product.id
          )
        )

      {:ok, lv, _html} =
        live(
          log_in_user(conn, admin),
          ~p"/org/products/#{product.id}/batches/#{org_batch.id}/dispatch"
        )

      lv
      |> form("#dispatch-batch-form", dispatch: %{site_id: site.id})
      |> render_submit()

      assert_patch(lv, ~p"/org/products/#{product.id}")
      html = render_click(lv, "switch_stock_tab", %{"tab" => "sites"})
      assert html =~ "SN-12345"
      assert html =~ "2026-01-01"
      assert html =~ "Acme Supply"

      assert %{serial: "SN-12345", manufacture_date: ~D[2026-01-01], supplier_id: supplier_id} =
               hd(ThamaniDawa.Batches.list_batches(admin.organization_id))

      assert supplier_id == supplier.id
    end

    test "batches table omits optional details when serial and manufacture date are absent", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      product = product_fixture(%{organization_id: admin.organization_id})

      batch_fixture(%{
        organization_id: admin.organization_id,
        site_id: site.id,
        product_id: product.id,
        batch_no: "LOTBARE1"
      })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}")
      render_click(lv, "switch_stock_tab", %{"tab" => "sites"})

      assert has_element?(lv, "#batches td", "LOTBARE1")
      refute has_element?(lv, "#batches td", "Serial")
      refute has_element?(lv, "#batches td", "Mfd")
    end

    test "shows an error recording the same batch_no as stock twice", %{
      conn: conn,
      admin: admin
    } do
      site_fixture(%{organization_id: admin.organization_id})

      product =
        product_fixture(%{organization_id: admin.organization_id, gtin: unique_gtin()})

      org_batch_fixture(%{
        organization_id: admin.organization_id,
        product_id: product.id,
        gtin: product.gtin,
        batch_no: "LOTREPEAT"
      })

      {:ok, lv, _html} =
        live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/batches/new")

      html =
        lv
        |> form("#batch-form",
          batch: %{
            gtin: product.gtin,
            batch_no: "LOTREPEAT",
            expiry_date: "2027-06-01",
            quantity: 50
          }
        )
        |> render_submit()

      assert html =~ "already recorded as org stock for this product"

      assert length(
               ThamaniDawa.Batches.list_undispatched_batches_for_product(
                 admin.organization_id,
                 product.id
               )
             ) == 1
    end

    test "live-validates the add stock form", %{conn: conn, admin: admin} do
      product = product_fixture(%{organization_id: admin.organization_id})

      {:ok, lv, _html} =
        live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/batches/new")

      html =
        lv
        |> form("#batch-form", batch: %{batch_no: ""})
        |> render_change()

      assert html =~ "can&#39;t be blank"
    end

    test "shows an error and does not add stock with an invalid GTIN", %{
      conn: conn,
      admin: admin
    } do
      product = product_fixture(%{organization_id: admin.organization_id})

      {:ok, lv, _html} =
        live(log_in_user(conn, admin), ~p"/org/products/#{product.id}/batches/new")

      html =
        lv
        |> form("#batch-form",
          batch: %{
            gtin: "00614141000011",
            batch_no: "LOTBADGTIN",
            expiry_date: "2027-06-01",
            quantity: 10
          }
        )
        |> render_submit()

      assert html =~ "is not a valid GTIN"

      assert ThamaniDawa.Batches.list_undispatched_batches_for_product(
               admin.organization_id,
               product.id
             ) == []
    end

    test "dispatched batch opens GS1 Data Matrix print modal", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      product = product_fixture(%{organization_id: admin.organization_id})
      gtin = unique_gtin()

      org_batch =
        org_batch_fixture(%{
          organization_id: admin.organization_id,
          product_id: product.id,
          gtin: gtin,
          batch_no: "LOTDM001"
        })

      {:ok, lv, _html} =
        live(
          log_in_user(conn, admin),
          ~p"/org/products/#{product.id}/batches/#{org_batch.id}/dispatch"
        )

      html =
        lv
        |> form("#dispatch-batch-form", dispatch: %{site_id: site.id})
        |> render_submit()

      assert html =~ "Batch dispatched"
      assert html =~ "Batch GS1 Data Matrix Label"
      assert html =~ "LOTDM001"
      assert html =~ "Print Label"
    end

    test "clicking Data Matrix print button on batch row opens modal", %{
      conn: conn,
      admin: admin,
      site: site
    } do
      product = product_fixture(%{organization_id: admin.organization_id})

      batch =
        batch_fixture(%{
          organization_id: admin.organization_id,
          product_id: product.id,
          site_id: site.id,
          batch_no: "LOTPRINTME"
        })

      {:ok, lv, _html} = live(log_in_user(conn, admin), ~p"/org/products/#{product.id}")
      render_click(lv, "switch_stock_tab", %{"tab" => "sites"})

      html = lv |> element("#btn-datamatrix-#{batch.id}") |> render_click()

      assert html =~ "Batch GS1 Data Matrix Label"
      assert html =~ "LOTPRINTME"
      assert html =~ "Print Label"
    end
  end

  defp save_gs1_key(admin) do
    {:ok, _} =
      Organizations.set_gs1_api_key(
        Organizations.get_organization!(admin.organization_id),
        "gs1-secret-key-9876"
      )

    :ok
  end
end
