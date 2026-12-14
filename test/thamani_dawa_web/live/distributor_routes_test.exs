defmodule ThamaniDawaWeb.DistributorRoutesTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.ProductsFixtures
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.UserAuth

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    %{conn: log_in(conn, distributor), distributor: distributor}
  end

  describe "access" do
    test "a distributor in a distributor organization can open the portal", %{conn: conn} do
      assert {:ok, view, _html} = live(conn, ~p"/distributor")
      assert has_element?(view, "#sidebar-shell")
      assert has_element?(view, "#stat-shipments-submitted")
      assert has_element?(view, "#stat-ssccs-issued")
    end

    test "an admin is redirected away" do
      conn = log_in(build_conn(), user_fixture())

      assert {:error, {:redirect, %{to: "/org/dashboard", flash: flash}}} =
               live(conn, ~p"/distributor")

      assert flash["error"] == "You don't have access to the distributor portal."
    end

    test "a distributor-role user outside a distributor organization is redirected away" do
      pharmacy_org =
        ThamaniDawa.OrganizationsFixtures.organization_fixture(%{operating_models: [:pharmacy]})

      user = staff_fixture(%{organization_id: pharmacy_org.id, role: :distributor})

      assert {:error, {:redirect, %{to: "/"}}} =
               live(log_in(build_conn(), user), ~p"/distributor")
    end

    test "an anonymous visitor is redirected away" do
      assert {:error, {:redirect, %{to: "/"}}} = live(build_conn(), ~p"/distributor")
    end
  end

  describe "admin/distributor role separation" do
    setup %{conn: conn, distributor: admin} do
      staff =
        distributor_user_fixture(%{organization_id: admin.organization_id, roles: [:distributor]})

      prepay_allowance_fixture(admin.organization_id, admin, 100)

      %{conn: log_in(conn, staff), staff: staff}
    end

    test "non-admin staff can still reach day-to-day operations", %{conn: conn} do
      for path <- [~p"/distributor", ~p"/distributor/shipments", ~p"/distributor/products"] do
        assert {:ok, view, _html} = live(conn, path)
        refute has_element?(view, ~s(a[href="/distributor/settings"]))
        refute has_element?(view, ~s(#sidebar-shell a[href="/distributor/mobile-users"]))
        refute has_element?(view, ~s(#sidebar-shell a[href="/distributor/settings"]))
      end
    end

    test "non-admin staff are bounced back to the portal from admin-only pages", %{conn: conn} do
      for path <- [
            ~p"/distributor/mobile-users",
            ~p"/distributor/settings"
          ] do
        assert {:error, {:redirect, %{to: "/distributor"}}} = live(conn, path)
      end
    end
  end

  describe "portal basics" do
    test "products, receiving and settings render", %{
      conn: conn
    } do
      for {path, selector} <- [
            {~p"/distributor/products", "#distributor-products"},
            {~p"/distributor/receiving", "#distributor-receive-page"},
            {~p"/distributor/settings", "#distributor-gs1-settings-form"}
          ] do
        assert {:ok, view, _html} = live(conn, path)
        assert has_element?(view, selector)

        if path == ~p"/distributor/receiving" do
          assert has_element?(view, ~s(a[href="/distributor/receiving"][aria-current="page"]))
        end

        # Admins keep org settings in the sidebar (Gap pass 4).
        assert has_element?(view, ~s(a[href="/distributor/settings"]))
      end
    end

    test "settings toggles EPCIS submission mode, defaulting to automatic", %{
      conn: conn,
      distributor: distributor
    } do
      {:ok, view, _html} = live(conn, ~p"/distributor/settings?tab=integrations&section=tnt")

      assert has_element?(view, ~s(#settings-epcis-mode-automatic[aria-pressed="true"]))

      view |> element("#settings-epcis-mode-manual") |> render_click()
      assert has_element?(view, ~s(#settings-epcis-mode-manual[aria-pressed="true"]))

      assert ThamaniDawa.Organizations.get_organization!(distributor.organization_id).epcis_submission_mode ==
               :manual
    end

    test "products page has no batches tab", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/products")

      refute has_element?(view, "#distributor-batches-tab")
      assert has_element?(view, "#distributor-product-search")
      assert has_element?(view, "#distributor-product-search-form.is-full")
    end

    test "product detail links back to Products", %{conn: conn, distributor: distributor} do
      product = ProductsFixtures.product_fixture(%{organization_id: distributor.organization_id})

      {:ok, view, _html} = live(conn, ~p"/distributor/products/#{product.id}")

      assert has_element?(
               view,
               "#back-to-distributor-products[href='/distributor/products']",
               "Products"
             )
    end
  end

  test "shipment and mobile user screens need no local plan", %{conn: conn} do
    assert {:ok, view, _html} = live(conn, ~p"/distributor/shipments")
    assert has_element?(view, "#distributor-shipment-search")
    assert has_element?(view, "#shipments-date-chip")
    refute has_element?(view, "#shipments-customer-chip")
    refute has_element?(view, "#shipments-mobile_user_id-chip")
    assert {:ok, _view, _html} = live(conn, ~p"/distributor/mobile-users")
  end

  describe "shipments" do
    setup %{distributor: distributor} do
      organization_id = distributor.organization_id
      prepay_allowance_fixture(organization_id, distributor, 100)
      warehouse = warehouse_fixture(organization_id)
      destination = destination_fixture(organization_id)
      %{warehouse: warehouse, destination: destination}
    end

    test "a shipment packed on the portal names that person", %{
      conn: conn,
      distributor: distributor,
      destination: destination
    } do
      warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)

      shipment =
        shipment_fixture(distributor.organization_id, distributor, %{
          warehouse: warehouse,
          destination: destination,
          order_number: "PO-WEB-PACK"
        })

      now = DateTime.utc_now(:second)

      shipment
      |> ThamaniDawa.Repo.reload!()
      |> Ecto.Changeset.change(status: "submitted", submitted_at: now)
      |> ThamaniDawa.Repo.update!()

      ThamaniDawa.Repo.insert!(%ThamaniDawa.Distributor.ShipmentEvent{
        organization_id: distributor.organization_id,
        shipment_id: shipment.id,
        event: "submitted",
        user_id: distributor.id
      })

      {:ok, index, _html} = live(conn, ~p"/distributor/shipments")
      assert has_element?(index, "#distributor-shipments", "PO-WEB-PACK")
      assert has_element?(index, "#distributor-shipments", distributor.name)
    end

    test "creating a draft shipment", %{
      conn: conn,
      destination: destination
    } do
      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")

      send(
        view.pid,
        {:gln_selected, "destination-gln",
         %{gln: destination.gln, company: destination.name, address: destination.address}}
      )

      assert render(view) =~ destination.name

      assert {:error, {:live_redirect, %{to: "/distributor/shipments/" <> _id}}} =
               view
               |> form("#distributor-shipment-form", shipment: %{order_number: "PO-7781"})
               |> render_submit()
    end

    test "shipment tabs preserve navigation and separate contents from route and activity", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      return_to = "/distributor/shipments?status=submitted"
      path = ~p"/distributor/shipments/#{shipment.id}?#{%{return_to: return_to}}"
      {:ok, view, _} = live(conn, path)
      assert has_element?(view, "#shipment-tab-shippers[aria-current=page]")
      refute has_element?(view, "#shipment-shippers-panel[hidden]")
      assert has_element?(view, "#shipment-route-panel[hidden]")
      assert has_element?(view, "#shipment-activity-panel[hidden]")
      assert has_element?(view, "#approve-distributor-shipment")

      view |> element("#shipment-tab-units") |> render_click()
      refute has_element?(view, "#shipment-units-panel[hidden]")
      view |> element("#distributor-units button[phx-click=toggle_group]") |> render_click()
      assert has_element?(view, "#distributor-units", batch.serial)
      assert has_element?(view, "#shipment-shippers-panel[hidden]")
      view |> element("#shipment-tab-route") |> render_click()
      refute has_element?(view, "#shipment-route-panel[hidden]")
      assert has_element?(view, "#shipment-route", destination.name)
      assert has_element?(view, "#shipment-back[href='#{return_to}']")
      assert has_element?(view, "#shipment-tab-activity[href*='return_to=']")
      view |> element("#shipment-tab-activity") |> render_click()
      refute has_element?(view, "#shipment-activity-panel[hidden]")
      assert has_element?(view, "#approve-distributor-shipment")
      {:ok, reloaded, _} = live(conn, path <> "&section=activity")
      assert has_element?(reloaded, "#shipment-tab-activity[aria-current=page]")
      refute has_element?(reloaded, "#shipment-activity-panel[hidden]")
    end

    test "draft shipment show has scanned shippers and no products-to-pick card", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      shipment =
        shipment_fixture(distributor.organization_id, distributor, %{
          warehouse: warehouse,
          destination: destination
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")

      refute has_element?(view, "#distributor-pick-list")
      refute has_element?(view, "#distributor-add-line-item-form")
      refute has_element?(view, "#generate-shipment-pick-list")
      assert has_element?(view, "#distributor-shippers")
      assert has_element?(view, "#shippers-empty .td-empty-tile")
      assert has_element?(view, "#shippers-empty", "Ready for the first scan")
      assert has_element?(view, "#shippers-empty", shipment.order_number)
      view |> element("#shipment-tab-units") |> render_click()
      assert has_element?(view, "#shipment-units-empty", "No units packed yet")
      view |> element("#shipment-tab-labels") |> render_click()
      assert has_element?(view, "#shipment-labels-empty", "No SSCC labels yet")
      assert has_element?(view, "#shipment-tab-labels[aria-current=page]")
      assert has_element?(view, "#pack-distributor-shipment")
    end

    test "draft shipment details are edited in a modal", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      shipment =
        shipment_fixture(distributor.organization_id, distributor, %{
          warehouse: warehouse,
          destination: destination,
          order_number: "PO-BEFORE"
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")

      view |> element("#edit-distributor-shipment") |> render_click()
      assert has_element?(view, "#edit-distributor-shipment-modal")
      assert has_element?(view, "#edit-distributor-shipment-form")

      view
      |> element("#edit-distributor-shipment-modal button[aria-label='Close']")
      |> render_click()

      refute has_element?(view, "#edit-distributor-shipment-modal")

      view |> element("#edit-distributor-shipment") |> render_click()

      view
      |> form("#edit-distributor-shipment-form", shipment: %{order_number: "PO-AFTER"})
      |> render_submit()

      refute has_element?(view, "#edit-distributor-shipment-modal")
      assert has_element?(view, "#distributor-shipment-detail", "Order PO-AFTER")
    end

    test "new shipment infers ship-from from the current site", %{
      conn: conn,
      distributor: distributor
    } do
      origin = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
      {:ok, view, html} = live(conn, ~p"/distributor/shipments/new")

      refute has_element?(view, "#shipment_origin_gln")
      refute has_element?(view, "input[phx-click='toggle_transfer_mode']")
      assert has_element?(view, "#shipment-origin-gln[value='#{origin.gln}']")
      assert html =~ origin.name
    end

    test "destination search includes other org sites and excludes the origin", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse
    } do
      origin = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
      assert warehouse.gln != origin.gln

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")

      view
      |> element("#destination-gln-input")
      |> render_keyup(%{"value" => warehouse.gln})

      render_async(view)

      assert has_element?(view, "#destination-gln-option-#{warehouse.gln}", "Your site")
      refute has_element?(view, "#destination-gln-option-#{origin.gln}")
    end

    test "approving a submitted shipment issues SSCC labels", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      put_available(60)

      {:ok, index, _html} = live(conn, ~p"/distributor/shipments")
      assert has_element?(index, "#distributor-shipments")
      assert has_element?(index, "#tab-submitted")
      assert has_element?(index, "#tab-all")

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
      assert has_element?(view, "#approve-distributor-shipment")
      assert has_element?(view, "#reject-distributor-shipment")
      assert has_element?(view, "#export-distributor-shipment")

      view |> element("#approve-distributor-shipment") |> render_click()
      assert has_element?(view, "#distributor-approve-modal")
      assert has_element?(view, "#approval-order-number", shipment.order_number)
      assert has_element?(view, "#approval-shipper-count", "1")
      assert has_element?(view, "#approval-sscc-count", "1")
      assert has_element?(view, "#approval-credit-count", "1")
      render_async(view, 1_000)
      refute has_element?(view, "#confirm-approve-shipment[disabled]")
      assert has_element?(view, "#approval-current-allowance", "60")
      assert has_element?(view, "#approval-remaining-allowance", "59")
      refute has_element?(view, "#distributor-sscc-labels")

      view |> element("#confirm-approve-shipment") |> render_click()
      render_async(view, 1_000)

      assert has_element?(view, "#distributor-sscc-labels")
      assert has_element?(view, "#distributor-sscc-labels .printable-sscc-label.bg-white")
      assert has_element?(view, "#shipment-labels-panel.hidden")
      view |> element("#shipment-tab-labels") |> render_click()
      refute has_element?(view, "#shipment-labels-panel.hidden")

      assert has_element?(
               view,
               "#shipment-labels-panel #print-distributor-labels[phx-hook=PrintAllLabels]"
             )

      assert has_element?(view, "#download-all-distributor-labels-svg")
      refute has_element?(view, "#approve-distributor-shipment")
      refute has_element?(view, "#reject-distributor-shipment")
      refute has_element?(view, "#export-distributor-shipment")
    end

    test "cancel closes the approval modal without approving", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
      view |> element("#approve-distributor-shipment") |> render_click()
      view |> element("#cancel-approve-shipment") |> render_click()

      refute has_element?(view, "#distributor-approve-modal")
      assert has_element?(view, "#approve-distributor-shipment")
    end

    test "shows an insufficient allowance warning and ignores repeated confirmation", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      put_available(0)

      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
      view |> element("#approve-distributor-shipment") |> render_click()
      render_async(view, 1_000)
      assert has_element?(view, "#approval-current-allowance", "0")
      assert has_element?(view, "#approval-insufficient-allowance", "only 0 remain")

      view |> element("#confirm-approve-shipment") |> render_click()
      render_click(view, "approve", %{})
      render_async(view, 1_000)
      assert has_element?(view, "#approval-not-enough-serials")
      assert has_element?(view, "#buy-serials[href='https://gs1kenya.org/healthcare']")
      refute has_element?(view, "#distributor-sscc-labels")
    end

    test "non-distributor users cannot access a shipment approval screen", %{
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      unauthorized =
        staff_fixture(%{organization_id: distributor.organization_id, role: :pharmacist})

      assert {:error, {:redirect, %{to: "/pharmacy", flash: flash}}} =
               live(log_in(build_conn(), unauthorized), ~p"/distributor/shipments/#{shipment.id}")

      assert flash["error"] == "You don't have access to the distributor portal."
    end

    test "rejecting requires a reason", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
      view |> element("#reject-distributor-shipment") |> render_click()

      view
      |> form("#distributor-reject-form", reject: %{reason: "Shipper 1 holds expired stock"})
      |> render_submit()

      assert has_element?(view, "#distributor-rejection-reason")
    end

    test "CSV export lists scanned units", %{
      conn: conn,
      distributor: distributor,
      warehouse: warehouse,
      destination: destination
    } do
      batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

      shipment =
        submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
          warehouse: warehouse,
          destination: destination
        })

      conn = get(conn, ~p"/distributor/shipments/#{shipment.id}/export")
      assert response_content_type(conn, :csv)
      assert response(conn, 200) =~ batch.serial
    end

    test "adding a mobile user emails their PIN", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users/new")

      view
      |> form("#distributor-mobile-user-form",
        mobile_user: %{
          name: "Jane Packer",
          username: "jane.packer",
          email: "jane@example.com",
          capabilities: ["dist.pack.shipper"]
        }
      )
      |> render_submit()

      assert has_element?(view, "#distributor-mobile-users", "Jane Packer")
      assert_received {:email, %Swoosh.Email{subject: "Your Thamani Dawa mobile app PIN"}}
    end

    test "mobile user rows keep all actions in a non-shrinking action area", %{
      conn: conn,
      distributor: distributor
    } do
      mobile_user =
        mobile_user_fixture(distributor.organization_id, %{
          "capabilities" =>
            ThamaniDawa.Authorization.Catalog.default_mobile_capabilities(:distributor)
        })

      {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users")

      actions = "#mobile-user-actions-#{mobile_user.id}"

      assert has_element?(view, "#distributor-mobile-users tr")
      assert has_element?(view, "#{actions}.td-mobile-user-actions")
      assert has_element?(view, "#{actions} > #edit-mobile-user-#{mobile_user.id}")
      assert has_element?(view, "#{actions} > #resend-pin-#{mobile_user.id}")
      assert has_element?(view, "#{actions} > #deactivate-mobile-user-#{mobile_user.id}")
    end
  end

  describe "receiving" do
    test "receive stock with no warehouse warns instead of failing" do
      org = distributor_organization_fixture()
      user = staff_fixture(%{organization_id: org.id, roles: [:admin, :distributor]})
      conn = log_in(build_conn(), user)

      assert {:error, {:live_redirect, %{to: "/distributor/receiving", flash: flash}}} =
               live(conn, ~p"/distributor/receiving/new")

      assert flash["warning"] == "Select a warehouse before receiving stock."
    end

    test "an unknown SSCC opens manual entry", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")

      view |> form("#scan-form", %{"scan" => %{"sscc" => valid_sscc()}}) |> render_submit()
      _ = render_async(view)

      assert has_element?(view, "#manual-form")
      assert has_element?(view, "#receive-manual[disabled]")
    end

    test "a GS1 SSCC shows its serials and is received once the sender is verified", %{
      conn: conn,
      distributor: distributor
    } do
      product = ProductsFixtures.product_fixture(%{organization_id: distributor.organization_id})
      sscc = valid_sscc()

      ThamaniDawa.GS1.MemberApiStub.put_contents(
        sscc,
        gs1_contents([
          %{
            gtin: product.gtin,
            product_name: "Amoxil",
            batch: "LOTR1",
            production_date: nil,
            expiry_date: Date.add(Date.utc_today(), 400),
            serial: "SN-R1"
          }
        ])
      )

      {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")
      view |> form("#scan-form", %{"scan" => %{"sscc" => sscc}}) |> render_submit()
      _ = render_async(view)

      assert has_element?(view, "[id^=contents-tree-]")
      assert has_element?(view, "#receive-summary")
      assert has_element?(view, "#receive-route")
      assert has_element?(view, "#receive-documents")
      assert has_element?(view, "#receive-confirmation", "will be added")
      refute has_element?(view, "#receive-steps")
      refute has_element?(view, "#receive-checks")
      refute has_element?(view, "#change-sender")
      assert has_element?(view, "[id^=gs1-flat-note-]")
      assert has_element?(view, "#receive-sscc[disabled]")

      warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
      render_change(view, "check_origin", %{"origin" => %{"gln" => warehouse.gln}})
      assert has_element?(view, "#receive-sscc[disabled]")

      other = warehouse_fixture(distributor.organization_id)
      render_change(view, "check_origin", %{"origin" => %{"gln" => other.gln}})
      _ = render_async(view)

      view |> element("#receive-sscc") |> render_click()

      [receipt] = GoodsReceipts.list_distributor_receipts(distributor.organization_id)
      assert_redirect(view, ~p"/distributor/receiving?new=#{receipt.id}")
      refute receipt.needs_review
    end

    test "the list separates receipts that need review", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/receiving")

      assert has_element?(view, "#receipts-empty")
      assert has_element?(view, "#receive-stock[href='/distributor/receiving/new']")

      view |> element("#tab-review") |> render_click()
      assert_patch(view, ~p"/distributor/receiving?tab=review")
      assert has_element?(view, "#receipts-empty", "Nothing to review")
    end
  end

  defp valid_sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))
  end

  defp gs1_contents(items) do
    items
    |> Enum.group_by(& &1.gtin)
    |> Enum.map(fn {gtin, grouped} ->
      %{
        "gtin" => gtin,
        "name" => hd(grouped).product_name,
        "batches" =>
          Enum.map(grouped, fn item ->
            %{
              "batch" => item.batch,
              "production_date" => iso_date(item.production_date),
              "expiry_date" => iso_date(item.expiry_date),
              "serials" => [%{"serial" => item.serial}]
            }
          end)
      }
    end)
  end

  defp iso_date(nil), do: nil
  defp iso_date(%Date{} = date), do: Date.to_iso8601(date)

  defp put_available(available) do
    alias ThamaniDawa.GS1.MemberApiStub

    MemberApiStub.put_balance(
      {:ok, MemberApiStub.balance(%{plan: "prepay", remaining: available, available: available})}
    )
  end
end
