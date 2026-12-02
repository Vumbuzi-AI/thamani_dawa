defmodule ThamaniDawaWeb.Api.SerializerResponseTest do
  use ThamaniDawaWeb.ConnCase, async: true

  alias ThamaniDawa.GS1Encoder
  alias ThamaniDawa.Patients.Patient
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Requisitions
  alias ThamaniDawa.Sales.Sale
  alias ThamaniDawa.Sales.SaleItem
  alias ThamaniDawaWeb.Api.{Response, Serializer}

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.BatchesFixtures
  import ThamaniDawa.LabOrdersFixtures
  import ThamaniDawa.LabTestsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.PatientVisitsFixtures
  import ThamaniDawa.PatientsFixtures
  import ThamaniDawa.PaymentsFixtures
  import ThamaniDawa.PrescriptionsFixtures
  import ThamaniDawa.ProductsFixtures
  import ThamaniDawa.RequisitionsFixtures
  import ThamaniDawa.SitesFixtures
  import ThamaniDawa.SuppliersFixtures

  describe "Serializer.session/2 and user/1" do
    test "session/2 returns tokens plus the safe admin user shape" do
      organization = organization_fixture(%{operating_models: [:pharmacy]})
      user = user_fixture(%{organization_id: organization.id})
      user = Repo.preload(user, :organization)
      tokens = %{access_token: "access-abc", refresh_token: "refresh-xyz", expires_in: 3600}

      assert Serializer.session(tokens, user) == %{
               access_token: "access-abc",
               refresh_token: "refresh-xyz",
               token_type: "Bearer",
               expires_in: 3600,
               user: expected_admin_user(user, organization)
             }
    end

    test "user/1 serializes a loaded current site and a non-admin portal set" do
      organization = organization_fixture(%{operating_models: [:laboratory]})
      site = site_fixture(%{organization_id: organization.id, activities: [:laboratory]})

      staff =
        staff_fixture(%{
          organization_id: organization.id,
          role: :lab_technician,
          site_id: site.id
        })

      staff = Repo.preload(staff, :organization)

      assert Serializer.user(staff) == %{
               id: staff.id,
               name: staff.name,
               email: staff.email,
               roles: ["lab_technician"],
               organization: %{
                 id: organization.id,
                 name: organization.name,
                 operating_models: ["laboratory"],
                 is_active: true
               },
               current_site: nil,
               portals: ["lab"],
               # From the "Operator (legacy)" role staff_fixture assigns; a
               # lab-only organization has no manufacturer or distributor ones.
               capabilities: ["integrations.retry", "integrations.view"]
             }

      with_site = %{staff | current_site: site}

      assert %{current_site: current_site} = Serializer.user(with_site)
      assert current_site == expected_site(site)
    end

    test "user/1 renders an explicitly assigned current site" do
      organization = organization_fixture(%{operating_models: [:pharmacy]})
      site = site_fixture(%{organization_id: organization.id, activities: [:pharmacy]})
      user = user_fixture(%{organization_id: organization.id})
      user = Repo.preload(user, :organization)

      assert Serializer.user(%{user | current_site: site}) ==
               Map.put(
                 expected_admin_user(user, organization),
                 :current_site,
                 expected_site(site)
               )
    end

    test "organization/1 exposes only public organization fields" do
      organization = organization_fixture(%{operating_models: [:pharmacy, :distributor]})

      assert Serializer.organization(organization) == %{
               id: organization.id,
               name: organization.name,
               operating_models: [:pharmacy, :distributor],
               is_active: true
             }
    end
  end

  describe "Serializer.site/1, product/2, batch/2 and supplier/1" do
    test "site/1 converts enums to strings and keeps optional values" do
      site =
        site_fixture(%{
          activities: [:pharmacy, :laboratory],
          address: "12 Main Street",
          gln: "0614141000012"
        })

      assert Serializer.site(site) == expected_site(site)
    end

    test "product/1 serializes a product struct with all declared fields" do
      product =
        product_fixture(%{
          organization_id: organization_fixture().id,
          brand_name: "Panadol",
          category: "analgesic",
          manufacturer: "GSK",
          inventory_type: :lab_consumable,
          reorder_level: 5,
          is_dangerous_drug: true,
          is_active: false
        })

      assert Serializer.product(product) == %{
               id: product.id,
               generic_name: product.generic_name,
               brand_name: "Panadol",
               strength: product.strength,
               category: "Analgesic",
               manufacturer: "GSK",
               uom: "U2",
               pack_uom: product.pack_uom,
               units_per_pack: product.units_per_pack,
               net_content_quantity: product.net_content_quantity,
               net_content_uom: product.net_content_uom,
               gtin: product.gtin,
               inventory_type: "lab_consumable",
               is_otc: true,
               is_dangerous_drug: true,
               reorder_level: 5,
               price: 100,
               is_active: false
             }
    end

    test "product/2 accepts plain rows and JSON-safes nested values" do
      row = %{
        id: 7,
        generic_name: "Paracetamol",
        brand_name: nil,
        category: "Analgesic",
        gtin: "01234567890128",
        price: Decimal.new("9.50"),
        stock: 3,
        ignored: :secret
      }

      assert Serializer.product(row) == %{
               id: 7,
               generic_name: "Paracetamol",
               brand_name: nil,
               category: "Analgesic",
               gtin: "01234567890128",
               price: "9.50",
               stock: 3
             }
    end

    test "batch/2 serializes dates, decimals and identifiers" do
      organization = organization_fixture()
      site = site_fixture(%{organization_id: organization.id})
      product = product_fixture(%{organization_id: organization.id})
      supplier = supplier_fixture(%{organization_id: organization.id})

      batch =
        batch_fixture(%{
          organization_id: organization.id,
          site_id: site.id,
          product_id: product.id,
          supplier_id: supplier.id,
          serial: "SER-0001",
          manufacturer: "Acme",
          manufacture_date: ~D[2025-06-15],
          expiry_date: ~D[2027-06-15],
          cost_per_unit: Decimal.new("12.50")
        })

      assert Serializer.batch(batch) == %{
               id: batch.id,
               product_id: product.id,
               site_id: site.id,
               gtin: batch.gtin,
               batch_no: batch.batch_no,
               status: Atom.to_string(batch.status),
               serial: "SER-0001",
               serials: batch.serials,
               sscc: batch.sscc,
               logistic_unit_id: batch.logistic_unit_id,
               zone: Atom.to_string(batch.zone),
               bin: batch.bin,
               manufacturer: "Acme",
               manufacture_date: "2025-06-15",
               expiry_date: "2027-06-15",
               quantity: 100,
               remaining_quantity: 100,
               cost_per_unit: "12.50",
               supplier_id: supplier.id,
               received_at: DateTime.to_iso8601(batch.received_at),
               approver_id: batch.approver_id,
               source_batch_id: nil
             }
    end

    test "batch/2 adds GS1 labels only when requested" do
      batch = batch_fixture(%{serial: "SER-LABEL", expiry_date: ~D[2027-06-15]})
      plain = Serializer.batch(batch)

      refute Map.has_key?(plain, :datamatrix)
      refute Map.has_key?(plain, :hri)

      labeled = Serializer.batch(batch, label: true)

      assert labeled.datamatrix == GS1Encoder.encode_raw(batch)
      assert labeled.hri == GS1Encoder.human_readable(batch)

      unlabelable = %{batch | batch_no: :invalid}

      assert Map.take(Serializer.batch(unlabelable, label: true), [:datamatrix, :hri]) == %{
               datamatrix: nil,
               hri: nil
             }
    end

    test "supplier/1 includes the optionally set GLN" do
      supplier = supplier_fixture(%{contact: "Jane Doe", location: "Nairobi"})
      supplier = Map.put(supplier, :gln, "0614141000012")

      assert Serializer.supplier(supplier) == %{
               id: supplier.id,
               name: supplier.name,
               contact: "Jane Doe",
               phone: "+254700000000",
               email: supplier.email,
               gln: "0614141000012",
               location: "Nairobi",
               is_active: true
             }
    end
  end

  describe "Serializer.patient/1 and sale serializers" do
    test "patient/1 derives the age and formats the date of birth" do
      patient = patient_fixture(%{date_of_birth: ~D[1990-01-01]})

      assert Serializer.patient(patient) == %{
               id: patient.id,
               full_name: patient.full_name,
               date_of_birth: "1990-01-01",
               age: Patient.age(patient),
               gender: "Female",
               phone: "0712345678",
               national_id: "12345678",
               gsrn: patient.gsrn
             }

      with_unknown_dob = %{patient | date_of_birth: nil}
      assert Serializer.patient(with_unknown_dob).age == nil
      assert Serializer.patient(with_unknown_dob).date_of_birth == nil
    end

    test "sale/1 handles unloaded items and a preloaded item list" do
      {sale, item} = sale_with_item()

      assert Serializer.sale(sale) == %{
               id: sale.id,
               status: "completed",
               has_paid: true,
               total_amount: "250",
               site_id: sale.site_id,
               user_id: sale.user_id,
               inserted_at: DateTime.to_iso8601(sale.inserted_at),
               items: nil
             }

      assert Serializer.sale(%{sale | items: [item]}) == %{
               id: sale.id,
               status: "completed",
               has_paid: true,
               total_amount: "250",
               site_id: sale.site_id,
               user_id: sale.user_id,
               inserted_at: DateTime.to_iso8601(sale.inserted_at),
               items: [expected_sale_item(item)]
             }
    end

    test "sale_item/1 exposes only the item fields" do
      {_sale, item} = sale_with_item()

      assert Serializer.sale_item(item) == expected_sale_item(item)
    end
  end

  describe "Serializer prescription and payment serializers" do
    test "prescription/1 handles unloaded items and absent virtual columns" do
      prescription = prescription_fixture()

      assert Serializer.prescription(prescription) == %{
               id: prescription.id,
               status: "pending",
               payment_type: "Cash",
               has_paid: false,
               total_amount: "0",
               notes: nil,
               patient_visit_id: prescription.patient_visit_id,
               site_id: nil,
               patient_name: nil,
               patient_phone: nil,
               items_count: nil,
               inserted_at: DateTime.to_iso8601(prescription.inserted_at),
               items: nil
             }
    end

    test "prescription/1 includes virtual columns and loaded items" do
      prescription = prescription_fixture(%{notes: "Take after meals"})

      item =
        prescription_item_with_stock(%{
          dosage_instructions: "One tablet daily",
          is_verified: true
        })

      enriched = %{
        prescription
        | site_id: 42,
          patient_name: "Jane Doe",
          patient_phone: "0712345678",
          items_count: 1,
          items: [item]
      }

      assert Serializer.prescription(enriched) == %{
               id: prescription.id,
               status: "pending",
               payment_type: "Cash",
               has_paid: false,
               total_amount: "0",
               notes: "Take after meals",
               patient_visit_id: prescription.patient_visit_id,
               site_id: 42,
               patient_name: "Jane Doe",
               patient_phone: "0712345678",
               items_count: 1,
               inserted_at: DateTime.to_iso8601(prescription.inserted_at),
               items: [
                 %{
                   id: item.id,
                   product_id: item.product_id,
                   quantity_prescribed: 10,
                   quantity_dispensed: 0,
                   dosage_instructions: "One tablet daily",
                   is_verified: true
                 }
               ]
             }
    end

    test "prescription_item/1 reads optional fields through Map.get/2" do
      item =
        prescription_item_with_stock(%{dosage_instructions: "Twice a day", is_verified: true})

      assert Serializer.prescription_item(item) == %{
               id: item.id,
               product_id: item.product_id,
               quantity_prescribed: 10,
               quantity_dispensed: 0,
               dosage_instructions: "Twice a day",
               is_verified: true
             }

      plain_item = prescription_item_with_stock(%{})
      assert Serializer.prescription_item(plain_item).dosage_instructions == nil
      assert Serializer.prescription_item(plain_item).is_verified == false
    end

    test "payment/1 formats amounts and timestamps" do
      payment = payment_fixture(%{provider_reference: "PAY-REF-1"})
      payment = Map.put(payment, :paid_at, ~U[2026-01-02T03:04:05Z])

      assert Serializer.payment(payment) == %{
               id: payment.id,
               amount: "500",
               payment_type: "Cash",
               status: "pending",
               provider_reference: "PAY-REF-1",
               paid_at: "2026-01-02T03:04:05Z",
               site_id: payment.site_id,
               order_type: Atom.to_string(payment.order_type),
               prescription_id: nil,
               lab_order_id: payment.lab_order_id,
               sale_id: nil,
               inserted_at: DateTime.to_iso8601(payment.inserted_at)
             }
    end
  end

  describe "Serializer requisition and lab serializers" do
    test "requisition/1 and requisition_line/1 serialize lines and defaults" do
      organization = organization_fixture()
      site = site_fixture(%{organization_id: organization.id})
      product = product_fixture(%{organization_id: organization.id})
      user = user_fixture(%{organization_id: organization.id})

      {:ok, requisition} =
        Requisitions.create_multi_requisition(organization.id, user.id, %{
          site_id: site.id,
          notes: "Rush",
          lines: [%{product_id: product.id, requested_quantity: 7}]
        })

      [line] = requisition.lines

      assert Serializer.requisition(requisition) == %{
               id: requisition.id,
               number: requisition.number,
               status: "pending",
               quantity: nil,
               notes: "Rush",
               rejection_reason: nil,
               site_id: site.id,
               product_id: nil,
               inserted_at: DateTime.to_iso8601(requisition.inserted_at),
               lines: [
                 %{
                   id: line.id,
                   product_id: product.id,
                   requested_quantity: 7,
                   approved_quantity: nil,
                   status: "pending",
                   rejection_reason: nil
                 }
               ]
             }

      assert Serializer.requisition_line(line) == %{
               id: line.id,
               product_id: product.id,
               requested_quantity: 7,
               approved_quantity: nil,
               status: "pending",
               rejection_reason: nil
             }

      assert Serializer.requisition(requisition_fixture()).lines == nil
    end

    test "lab_order/1 and lab_result/1 handle missing and loaded results" do
      order = lab_order_fixture()

      assert Serializer.lab_order(order) == %{
               id: order.id,
               reference: ThamaniDawa.LabOrders.reference(order),
               status: "pending",
               site_id: order.site_id,
               payment_type: nil,
               has_paid: false,
               total_amount: "100",
               prescriber_name: "Dr. Jane Doe",
               is_referral: false,
               referring_facility: "General Hospital",
               referring_doctor: "Dr. Jane Doe",
               inserted_at: DateTime.to_iso8601(order.inserted_at),
               results: nil
             }

      result =
        lab_order_result_fixture(%{
          organization_id: order.organization_id,
          lab_order_id: order.id,
          results: %{"hgb" => 12, "unit" => "g/dL", "normal" => true}
        })

      expected_result = %{
        id: result.id,
        lab_test_id: result.lab_test_id,
        status: "pending",
        results: %{"hgb" => 12, "unit" => "g/dL", "normal" => true}
      }

      assert Serializer.lab_result(result) == expected_result

      assert Serializer.lab_order(%{order | lab_order_results: [result]}).results == [
               expected_result
             ]
    end

    test "lab_test/1 keeps field definitions and formats the price" do
      test = lab_test_fixture(%{price: Decimal.new("500")})

      assert Serializer.lab_test(test) == %{
               id: test.id,
               name: test.name,
               price: "500",
               is_active: true,
               category_id: test.category_id,
               field_definitions: %{"haemoglobin" => %{"type" => "number", "unit" => "g/dL"}}
             }
    end
  end

  describe "Serializer.scan/1, stats/1 and series/1" do
    test "scan/1 serializes a full payload" do
      product = product_fixture()
      site = site_fixture(%{organization_id: product.organization_id})

      batch =
        batch_fixture(%{
          organization_id: product.organization_id,
          product_id: product.id,
          site_id: site.id
        })

      payload = %{
        state: :verified,
        decoded: %{"gtin" => product.gtin},
        product: product,
        site: site,
        total_quantity: Decimal.new("25.5"),
        batches: [batch]
      }

      assert Serializer.scan(payload) == %{
               state: "verified",
               decoded: %{"gtin" => product.gtin},
               product: Serializer.product(product),
               site: Serializer.site(site),
               total_quantity: "25.5",
               batches: [Serializer.batch(batch)]
             }
    end

    test "scan/1 omits optional associations" do
      assert Serializer.scan(%{state: :unknown, decoded: %{}, product: nil, batches: []}) == %{
               state: "unknown",
               decoded: %{},
               product: nil,
               site: nil,
               total_quantity: nil,
               batches: []
             }
    end

    test "stats/1 JSON-safes every supported value type" do
      input = %{
        decimal: Decimal.new("12.50"),
        date: ~D[2026-01-02],
        datetime: ~U[2026-01-02T03:04:05Z],
        naive_datetime: ~N[2026-01-02T03:04:05],
        atom: :active,
        boolean: true,
        number: 3,
        binary: "ok",
        list: [:a, Decimal.new("1.5")],
        nested: %{inner: ~D[2026-01-03]},
        struct: URI.parse("https://example.test")
      }

      assert Serializer.stats(input) == %{
               decimal: "12.50",
               date: "2026-01-02",
               datetime: "2026-01-02T03:04:05Z",
               naive_datetime: "2026-01-02T03:04:05",
               atom: "active",
               boolean: true,
               number: 3,
               binary: "ok",
               list: ["a", "1.5"],
               nested: %{inner: "2026-01-03"},
               struct: URI.parse("https://example.test")
             }
    end

    test "series/1 handles all date, name and type clauses" do
      assert Serializer.series([
               {~D[2026-01-02], 3},
               {~U[2026-01-02T03:04:05Z], Decimal.new("4.5")},
               {~N[2026-01-02T03:04:05], nil},
               {"Paracetamol", 7},
               {:cash, Decimal.new("10")}
             ]) == [
               %{date: "2026-01-02", quantity: 3},
               %{date: "2026-01-02T03:04:05Z", quantity: "4.5"},
               %{date: "2026-01-02T03:04:05", quantity: nil},
               %{name: "Paracetamol", quantity: 7},
               %{payment_type: "cash", amount: "10"}
             ]
    end
  end

  describe "Response envelopes" do
    test "data/2 and data/3 wrap payloads with the right status" do
      conn = Response.data(build_conn(), %{"ok" => true})
      assert conn.status == 200
      assert json_response(conn, 200) == %{"data" => %{"ok" => true}}

      conn = Response.data(build_conn(), [1, 2], 201)
      assert conn.status == 201
      assert json_response(conn, 201) == %{"data" => [1, 2]}
    end

    test "page/3 adds meta to the data envelope" do
      conn = Response.page(build_conn(), [%{"id" => 1}], %{"page" => 2, "total" => 5})

      assert conn.status == 200

      assert json_response(conn, 200) == %{
               "data" => [%{"id" => 1}],
               "meta" => %{"page" => 2, "total" => 5}
             }
    end

    test "error/4 and error/5 merge extra fields into the error" do
      conn = Response.error(build_conn(), 400, "bad_request", "Missing value.")
      assert conn.status == 400

      assert json_response(conn, 400) == %{
               "error" => %{"code" => "bad_request", "message" => "Missing value."}
             }

      conn = Response.error(build_conn(), 409, "conflict", "Try again.", %{"retry" => true})
      assert conn.status == 409

      assert json_response(conn, 409) == %{
               "error" => %{"code" => "conflict", "message" => "Try again.", "retry" => true}
             }
    end

    test "field_errors/1 interpolates option values into messages" do
      changeset =
        %ThamaniDawa.Suppliers.Supplier{}
        |> Ecto.Changeset.change(%{name: "ab"})
        |> Ecto.Changeset.validate_required(:contact)
        |> Ecto.Changeset.validate_length(:name,
          min: 3,
          message: "should be at least %{count} characters"
        )

      assert Response.field_errors(changeset) == %{
               name: ["should be at least 3 characters"],
               contact: ["can't be blank"]
             }
    end

    test "changeset/2 returns validation errors in the error envelope" do
      changeset =
        %ThamaniDawa.Suppliers.Supplier{}
        |> Ecto.Changeset.change(%{name: "ab"})
        |> Ecto.Changeset.validate_length(:name,
          min: 3,
          message: "should be at least %{count} characters"
        )

      conn = Response.changeset(build_conn(), changeset)

      assert conn.status == 422

      assert json_response(conn, 422) == %{
               "error" => %{
                 "code" => "validation_failed",
                 "message" => "Some fields are invalid.",
                 "fields" => %{"name" => ["should be at least 3 characters"]}
               }
             }
    end

    test "reason/2 maps every known atom to its status, code and message" do
      reasons = [
        {:bad_request, 400, "bad_request", "The request is missing a required value."},
        {:device_required, 400, "bad_request", "Missing X-Device-Id."},
        {:invalid_credentials, 401, "invalid_credentials", "Invalid email or password."},
        {:invalid_token, 401, "invalid_token", "Sign in again."},
        {:unauthorized, 401, "unauthorized", "Sign in again."},
        {:account_inactive, 403, "account_inactive", "This account is disabled."},
        {:account_locked, 423, "account_locked", "This account is locked. Try again later."},
        {:rate_limited, 429, "rate_limited", "Too many attempts. Try again later."},
        {:forbidden, 403, "forbidden", "You cannot do that."},
        {:not_assigned, 403, "not_assigned", "You are not assigned to that site."},
        {:not_found, 404, "not_found", "Not found."},
        {:unknown_lot, 404, "not_found", "No batch on this line matches that code."},
        {:parties_required, 409, "parties_required", "Set From and To before opening a box."},
        {:no_unpacked, 409, "no_unpacked", "No loose serials on this batch."},
        {:already_claimed, 409, "already_claimed", "That serial is already in another box."},
        {:not_editable, 409, "not_editable", "This box is already saved."},
        {:idempotency_conflict, 409, "idempotency_conflict",
         "That idempotency key was already used with a different request."},
        {:invalid_gln, 422, "invalid_gln", "Enter a 13-digit GLN."},
        {:same_party, 422, "same_party", "From and To must be different."},
        {:wrong_batch, 422, "wrong_batch", "That serial is not from this batch."},
        {:not_unpacked, 422, "not_unpacked", "That serial is already packed."},
        {{:gs1_rejected, "to.gln not found."}, 422, "gs1_rejected",
         "GS1 rejected the shipper: to.gln not found."},
        {:unreadable, 422, "unreadable", "Could not read that scan."},
        {:empty_box, 422, "empty_box", "Scan at least one serial before saving."},
        {:empty_pallet, 422, "empty_pallet", "Add at least one shipper before saving."},
        {:po_required, 422, "po_required", "Enter the order number for this pallet."},
        {:shipper_full, 422, "shipper_full",
         "This shipper already has its packs. Save it and start the next one."},
        {:out_of_stock, 422, "insufficient_stock", "There is not enough stock."},
        {:insufficient_quantity, 422, "insufficient_stock", "There is not enough stock."},
        {:insufficient_stock, 422, "insufficient_stock", "There is not enough stock."},
        {:invalid_gtin, 422, "invalid_gtin", "That is not a valid GTIN or GS1 scan."},
        {:site_required, 422, "site_required", "Choose a site first."},
        {:no_lines, 422, "validation_failed", "Add at least one line."},
        {:duplicate_products, 422, "validation_failed", "Each product can only appear once."},
        {:reason_required, 422, "validation_failed",
         "A reason is required to change a completed result."},
        {:unsupported_preparation_method, 422, "unsupported_preparation_method",
         "This batch can only be prepared during packing. Choose that option and try again."},
        {:serialization_not_completed, 422, "serialization_not_completed",
         "Generate product serials before creating shippers for this batch."},
        {:preparation_method_locked, 422, "preparation_method_locked",
         "This batch has already started packing. Refresh it and continue from the current step."},
        {:sscc_prerequisites_missing, 422, "sscc_prerequisites_missing",
         "A valid ship-from and ship-to GLN is needed before a shipper can be created."},
        {:sscc_unavailable, 503, "unavailable",
         "GS1 couldn't create the shipper label right now. Try again."},
        {:reconciliation_required, 422, "reconciliation_required",
         "We couldn't confirm whether GS1 created the label. Check your GS1 account before trying again."},
        {:not_actionable, 422, "not_actionable",
         "That step is no longer available. Refresh the batch and continue from the current step."},
        {:unconfigured, 422, "unconfigured",
         "GS1 isn't set up for your organization. Add your GS1 key in organization settings."},
        {:unavailable, 503, "unavailable", "We couldn't reach GS1. Try again in a moment."},
        {:unknown_serial, 422, "unknown_serial", "That serial is not in this batch."},
        {:already_aggregated, 422, "already_aggregated", "That item is already packed."},
        {:unknown_shipper, 422, "unknown_shipper", "No shipper with that label was found."},
        {:no_shippers_captured, 422, "no_shippers_captured",
         "Scan at least one shipper before continuing."},
        {:capacity_not_reached, 422, "capacity_not_reached",
         "Scan more items before finishing this shipper."},
        {:capacity_reached, 422, "capacity_reached",
         "This shipper is full. Request its label first."},
        {:parent_mismatch, 422, "parent_mismatch",
         "That label does not match the one on this batch."},
        {:invalid_scan, 422, "invalid_scan", "That code could not be used here. Scan it again."},
        {:duplicate_scan, 422, "duplicate_scan", "That item has already been scanned."},
        {:invalid_product_identifier, 422, "invalid_product_identifier",
         "That product code is not valid for this batch."},
        {:wrong_product_or_batch, 422, "wrong_product_or_batch",
         "That item belongs to a different product or batch."},
        {:invalid_sscc, 422, "invalid_sscc", "That shipper label is not valid."},
        {:shipper_in_transit, 422, "shipper_in_transit",
         "That shipper is already on a shipment."},
        {:shipper_not_completed, 422, "shipper_not_completed",
         "That shipper has not been packed yet."},
        {:shipper_blocked, 422, "shipper_blocked", "That shipper label is blocked."},
        {:on_shipment, 422, "on_shipment", "That shipper is already on a shipment."},
        {:empty_shipper, 422, "empty_shipper", "That shipper has no confirmed contents."},
        {:missing_destination, 422, "missing_destination", "That shipper has no destination."},
        {:different_destination, 422, "different_destination",
         "That shipper is going to a different destination."},
        {:different_origin, 422, "different_origin", "That shipper is at a different site."},
        {:manufacturing_site_required, 422, "manufacturing_site_required",
         "Choose a manufacturing site with a GLN to build a pallet."},
        {:no_available_sscc, 422, "no_available_sscc",
         "There is no shipper label available right now."},
        {:batch_not_ready, 422, "batch_not_ready", "This batch is not ready for that step yet."},
        {:shipper_preparation_required, 422, "shipper_preparation_required",
         "Prepare this batch for shipper packing first."},
        {:invalid_session_stage, 422, "invalid_session_stage",
         "This step is no longer available. Refresh the batch and continue from the current step."},
        {:active_session_exists, 422, "active_session_exists",
         "This batch already has an active packing session."},
        {:batch_not_found, 404, "not_found", "That batch is no longer available."},
        {:missing_serials, 422, "missing_serials",
         "GS1 returned no serials for this batch. Try again."},
        {:not_reconcilable, 422, "not_reconcilable",
         "This batch does not need that check. Refresh it and continue."},
        {:missing_gs1_company_prefix, 422, "missing_gs1_company_prefix",
         "Your organization has no GS1 company prefix."},
        {:batch_completed, 409, "batch_completed", "This batch is already completed."},
        {:serial_not_available, 422, "serial_not_available",
         "That serial is damaged or unused and cannot be packed."},
        {:made_up_reason, 422, "made_up_reason", "The request could not be completed."}
      ]

      for {reason, status, code, message} <- reasons do
        conn = Response.reason(build_conn(), reason)

        assert conn.status == status

        assert json_response(conn, status) == %{
                 "error" => %{"code" => code, "message" => message}
               }
      end
    end

    test "reason/2 handles account_locked tuples with and without a DateTime" do
      locked_until = ~U[2026-01-02T03:04:05Z]

      conn = Response.reason(build_conn(), {:account_locked, locked_until})
      assert conn.status == 423

      assert json_response(conn, 423) == %{
               "error" => %{
                 "code" => "account_locked",
                 "message" => "This account is locked. Try again later.",
                 "locked_until" => "2026-01-02T03:04:05Z"
               }
             }

      for unlocked <- [nil, "later", ~N[2026-01-02T03:04:05]] do
        conn = Response.reason(build_conn(), {:account_locked, unlocked})
        assert conn.status == 423

        assert json_response(conn, 423)["error"] == %{
                 "code" => "account_locked",
                 "message" => "This account is locked. Try again later."
               }
      end
    end

    test "reason/2 expands tuple reasons and EPCIS detail branches" do
      base = "Reporting could not be prepared: "

      tuples = [
        {{:epcis_unbuildable, :missing_gs1_company_prefix}, 422, "epcis_unbuildable",
         base <> "sync your GS1 company prefixes in settings"},
        {{:epcis_unbuildable, {:biz_location_gln, :missing}}, 422, "epcis_unbuildable",
         base <> "set your site GLN"},
        {{:epcis_unbuildable, {:destination_gln, :missing}}, 422, "epcis_unbuildable",
         base <> "set the destination GLN"},
        {{:epcis_unbuildable, :something_else}, 422, "epcis_unbuildable",
         base <> ":something_else"},
        {{:biz_location_gln, :missing}, 422, "biz_location_gln_missing",
         "Set your site GLN before reporting this action."},
        {{:destination_gln, :missing}, 422, "destination_gln_missing",
         "Set a destination GLN before reporting this action."}
      ]

      for {reason, status, code, message} <- tuples do
        conn = Response.reason(build_conn(), reason)
        assert conn.status == status

        assert json_response(conn, status) == %{
                 "error" => %{"code" => code, "message" => message}
               }
      end

      for reason <- ["nope", {:unexpected, :tuple}, 42] do
        conn = Response.reason(build_conn(), reason)
        assert conn.status == 422

        assert json_response(conn, 422) == %{
                 "error" => %{
                   "code" => "validation_failed",
                   "message" => "The request could not be completed."
                 }
               }
      end
    end
  end

  defp expected_admin_user(user, organization) do
    %{
      id: user.id,
      name: user.name,
      email: user.email,
      roles: ["admin"],
      organization: %{
        id: organization.id,
        name: organization.name,
        operating_models: ["pharmacy"],
        is_active: true
      },
      current_site: nil,
      portals: ["org", "manufacturer", "pharmacy", "lab"],
      # An admin holds every org and integrations capability; a pharmacy-only
      # organization has no manufacturer or distributor ones.
      capabilities: [
        "integrations.manage",
        "integrations.retry",
        "integrations.view",
        "org.roles.manage",
        "org.settings",
        "org.team.manage",
        "org.team.view"
      ]
    }
  end

  defp expected_site(site) do
    %{
      id: site.id,
      name: site.name,
      activities: Enum.map(site.activities, &to_string/1),
      gln: site.gln,
      address: site.address,
      is_active: site.is_active
    }
  end

  defp expected_sale_item(item) do
    %{
      id: item.id,
      product_id: item.product_id,
      quantity: 2,
      unit_price: "125.5",
      is_verified: true
    }
  end

  defp prescription_item_with_stock(attrs) do
    organization = organization_fixture()
    site = site_fixture(%{organization_id: organization.id})
    product = product_fixture(%{organization_id: organization.id})

    batch_fixture(%{
      organization_id: organization.id,
      site_id: site.id,
      product_id: product.id,
      quantity: 100
    })

    visit = patient_visit_fixture(%{organization_id: organization.id, site_id: site.id})

    prescription =
      prescription_fixture(%{organization_id: organization.id, patient_visit_id: visit.id})

    defaults = %{
      organization_id: organization.id,
      prescription_id: prescription.id,
      product_id: product.id
    }

    prescription_item_fixture(Map.merge(defaults, attrs))
  end

  defp sale_with_item do
    organization = organization_fixture()
    site = site_fixture(%{organization_id: organization.id})
    user = user_fixture(%{organization_id: organization.id})
    product = product_fixture(%{organization_id: organization.id})

    sale =
      %Sale{}
      |> Sale.changeset(%{
        site_id: site.id,
        user_id: user.id,
        total_amount: Decimal.new("250"),
        status: :completed,
        has_paid: true
      })
      |> Ecto.Changeset.put_change(:organization_id, organization.id)
      |> Repo.insert!()

    item =
      %SaleItem{}
      |> SaleItem.changeset(%{
        sale_id: sale.id,
        product_id: product.id,
        quantity: 2,
        unit_price: Decimal.new("125.5"),
        is_verified: true
      })
      |> Ecto.Changeset.put_change(:organization_id, organization.id)
      |> Repo.insert!()

    {sale, item}
  end
end
