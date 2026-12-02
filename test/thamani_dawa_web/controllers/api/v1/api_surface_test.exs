defmodule ThamaniDawaWeb.Api.V1.ApiSurfaceTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.BatchesFixtures
  import ThamaniDawa.LabOrdersFixtures
  import ThamaniDawa.LabTestsFixtures
  import ThamaniDawa.PatientVisitsFixtures
  import ThamaniDawa.PatientsFixtures
  import ThamaniDawa.PaymentsFixtures
  import ThamaniDawa.PrescriptionsFixtures
  import ThamaniDawa.ProductsFixtures
  import ThamaniDawa.RequisitionsFixtures
  import ThamaniDawa.SitesFixtures
  import ThamaniDawa.SuppliersFixtures

  alias Decimal
  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Gln

  @protected_paths [
    "/api/v1/products",
    "/api/v1/lab/dashboard",
    "/api/v1/org/dashboard",
    "/api/v1/org/team",
    "/api/v1/pharmacy/patients",
    "/api/v1/pharmacy/prescriptions",
    "/api/v1/pharmacy/requisitions"
  ]

  @site_required_paths [
    "/api/v1/lab/dashboard",
    "/api/v1/pharmacy/patients",
    "/api/v1/pharmacy/prescriptions",
    "/api/v1/pharmacy/requisitions"
  ]

  setup do
    admin = user_fixture()
    org_id = admin.organization_id
    pharmacy = site_fixture(%{organization_id: org_id, activities: [:pharmacy]})
    lab = site_fixture(%{organization_id: org_id, activities: [:laboratory]})

    pharmacy_admin = user_fixture(%{organization_id: org_id})
    lab_admin = user_fixture(%{organization_id: org_id})
    {:ok, _} = Accounts.switch_current_site(Scope.for_user(pharmacy_admin), pharmacy.id)
    {:ok, _} = Accounts.switch_current_site(Scope.for_user(lab_admin), lab.id)

    %{
      admin: admin,
      org_id: org_id,
      pharmacy: pharmacy,
      lab: lab,
      pharmacy_admin: pharmacy_admin,
      lab_admin: lab_admin
    }
  end

  test "every API surface requires a bearer token", %{conn: conn} do
    for path <- @protected_paths do
      assert json_response(get(conn, path), 401)["error"]["code"] == "unauthorized", path

      bad_conn =
        conn
        |> put_req_header("authorization", "Bearer not-a-real-token")
        |> get(path)

      assert json_response(bad_conn, 401)["error"]["code"] == "unauthorized", path
    end
  end

  test "staff are kept out of portals they do not own", %{
    admin: admin,
    org_id: org_id,
    pharmacy: pharmacy,
    lab: lab
  } do
    pharmacist =
      staff_fixture(%{
        organization_id: org_id,
        invited_by_id: admin.id,
        site_id: pharmacy.id,
        role: :pharmacist
      })

    technician =
      staff_fixture(%{
        organization_id: org_id,
        invited_by_id: admin.id,
        site_id: lab.id,
        role: :lab_technician
      })

    checks = [
      {"/api/v1/products", pharmacist},
      {"/api/v1/org/dashboard", pharmacist},
      {"/api/v1/org/team", pharmacist},
      {"/api/v1/org/requisitions", pharmacist},
      {"/api/v1/lab/dashboard", pharmacist},
      {"/api/v1/pharmacy/patients", technician},
      {"/api/v1/pharmacy/prescriptions", technician},
      {"/api/v1/pharmacy/requisitions", technician}
    ]

    for {path, user} <- checks do
      resp = get(auth(user), path)
      assert json_response(resp, 403)["error"]["code"] == "forbidden", path
    end
  end

  test "site-scoped endpoints ask for a site before anything else", %{admin: admin} do
    for path <- @site_required_paths do
      resp = get(auth(admin), path)
      assert json_response(resp, 422)["error"]["code"] == "site_required", path
    end
  end

  test "writes require an idempotency key", %{
    admin: admin,
    pharmacy_admin: pharmacy_admin,
    lab_admin: lab_admin
  } do
    writes = [
      {admin, "/api/v1/products"},
      {lab_admin, "/api/v1/lab/tests"},
      {pharmacy_admin, "/api/v1/pharmacy/patients"},
      {pharmacy_admin, "/api/v1/pharmacy/prescriptions"},
      {pharmacy_admin, "/api/v1/pharmacy/requisitions"},
      {admin, "/api/v1/org/team"}
    ]

    for {user, path} <- writes do
      resp = post(auth(user), path)
      assert json_response(resp, 400)["error"]["code"] == "idempotency_key_required", path
    end
  end

  test "catalogue products are listed, shown, created and updated", %{
    admin: admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    product = product_fixture(%{organization_id: org_id})

    batch =
      batch_fixture(%{organization_id: org_id, product_id: product.id, site_id: pharmacy.id})

    body = json_response(get(auth(admin), ~p"/api/v1/products"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == product.id))
    assert %{"page" => 1, "per_page" => 25, "total" => total} = body["meta"]
    assert is_integer(total) and total >= 1

    body = json_response(get(auth(admin), ~p"/api/v1/products/#{product.id}"), 200)
    assert body["data"]["product"]["id"] == product.id
    assert Enum.any?(body["data"]["batches"], &(&1["id"] == batch.id))

    attrs = %{
      "generic_name" => "Amoxicillin",
      "uom" => "U2",
      "gtin" => unique_gtin(),
      "price" => 250
    }

    created = json_response(post(with_key(auth(admin)), ~p"/api/v1/products", attrs), 201)["data"]
    assert created["generic_name"] == "Amoxicillin"
    assert is_integer(created["id"])

    updated =
      json_response(
        patch(with_key(auth(admin)), ~p"/api/v1/products/#{created["id"]}", %{"price" => 300}),
        200
      )["data"]

    assert updated["price"] == 300

    invalid =
      json_response(
        post(with_key(auth(admin)), ~p"/api/v1/products", Map.put(attrs, "price", -1)),
        422
      )

    assert invalid["error"]["code"] == "validation_failed"
    assert is_map(invalid["error"]["fields"])
  end

  test "replaying an idempotency key returns the original response", %{admin: admin} do
    attrs = %{
      "generic_name" => "Idempotent Product",
      "uom" => "U2",
      "gtin" => unique_gtin(),
      "price" => 120
    }

    key = "product-key-#{System.unique_integer([:positive])}"
    conn = with_key(auth(admin), key)

    first = json_response(post(conn, ~p"/api/v1/products", attrs), 201)

    assert json_response(post(conn, ~p"/api/v1/products", attrs), 201) == first

    conflict =
      json_response(
        post(conn, ~p"/api/v1/products", Map.put(attrs, "price", 999)),
        409
      )

    assert conflict["error"]["code"] == "idempotency_conflict"
  end

  test "catalogue batches can be shown and dispatched", %{
    admin: admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    product = product_fixture(%{organization_id: org_id})

    batch =
      batch_fixture(%{organization_id: org_id, product_id: product.id, site_id: pharmacy.id})

    shown = json_response(get(auth(admin), ~p"/api/v1/batches/#{batch.id}"), 200)
    assert shown["data"]["id"] == batch.id
    assert shown["data"]["site_id"] == pharmacy.id
    assert is_binary(shown["data"]["datamatrix"])

    missing_site =
      json_response(
        post(with_key(auth(admin)), ~p"/api/v1/products/#{product.id}/batches", %{}),
        422
      )

    # Like the web's add-batch flow, a single-site organization receives a
    # batch without `site_id` at its only site, so the empty body is refused
    # on its fields; an unreadable `site_id` is refused outright.
    assert missing_site["error"]["code"] == "validation_failed"

    bad_site =
      json_response(
        post(with_key(auth(admin)), ~p"/api/v1/products/#{product.id}/batches", %{
          site_id: "abc"
        }),
        422
      )

    assert bad_site["error"]["code"] == "invalid_site_id"

    source = org_batch_fixture(%{organization_id: org_id, product_id: product.id, quantity: 20})

    dispatched =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/batches/#{source.id}/dispatch",
          %{"site_id" => pharmacy.id, "quantity" => 5}
        ),
        201
      )["data"]

    assert dispatched["site_id"] == pharmacy.id
    assert dispatched["source_batch_id"] == source.id

    bad_quantity =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/batches/#{source.id}/dispatch",
          %{"site_id" => pharmacy.id, "quantity" => "abc"}
        ),
        422
      )

    # The sync branch names the bad field instead of a bare 400.
    assert bad_quantity["error"]["code"] == "invalid_quantity"
  end

  test "catalogue suppliers and sites are managed through the API", %{
    admin: admin,
    org_id: org_id
  } do
    supplier = supplier_fixture(%{organization_id: org_id})

    body = json_response(get(auth(admin), ~p"/api/v1/suppliers"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == supplier.id))

    supplier_attrs = %{
      "name" => "New Supplier",
      "phone" => "+254700000001",
      "email" => "orders-#{System.unique_integer([:positive])}@example.test"
    }

    created =
      json_response(post(with_key(auth(admin)), ~p"/api/v1/suppliers", supplier_attrs), 201)[
        "data"
      ]

    assert created["name"] == "New Supplier"

    updated =
      json_response(
        patch(
          with_key(auth(admin)),
          ~p"/api/v1/suppliers/#{created["id"]}",
          %{"name" => "Renamed Supplier"}
        ),
        200
      )["data"]

    assert updated["name"] == "Renamed Supplier"

    invalid =
      json_response(
        post(with_key(auth(admin)), ~p"/api/v1/suppliers", %{"name" => "No phone"}),
        422
      )

    assert invalid["error"]["code"] == "validation_failed"

    site = site_fixture(%{organization_id: org_id, activities: [:pharmacy]})

    body = json_response(get(auth(admin), ~p"/api/v1/sites"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == site.id))

    assert json_response(get(auth(admin), ~p"/api/v1/sites/#{site.id}"), 200)["data"]["id"] ==
             site.id

    site_attrs = %{
      "name" => "New Site",
      "activities" => ["pharmacy"],
      "address" => "1 Test Road",
      "gln" => Gln.generate!()
    }

    created_site =
      json_response(post(with_key(auth(admin)), ~p"/api/v1/sites", site_attrs), 201)["data"]

    assert created_site["name"] == "New Site"

    updated_site =
      json_response(
        patch(
          with_key(auth(admin)),
          ~p"/api/v1/sites/#{created_site["id"]}",
          %{"name" => "Renamed Site"}
        ),
        200
      )["data"]

    assert updated_site["name"] == "Renamed Site"
  end

  test "lab dashboard, orders and tests are readable", %{
    lab_admin: lab_admin,
    org_id: org_id,
    lab: lab
  } do
    order = lab_order_fixture(%{organization_id: org_id, site_id: lab.id})
    result = lab_order_result_fixture(%{organization_id: org_id, lab_order_id: order.id})
    test = lab_test_fixture(%{organization_id: org_id})

    body = json_response(get(auth(lab_admin), ~p"/api/v1/lab/dashboard"), 200)
    assert is_map(body["data"]["stats"])
    assert is_list(body["data"]["by_status"])

    body = json_response(get(auth(lab_admin), ~p"/api/v1/lab/orders"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == order.id))
    assert body["meta"]["total"] >= 1

    body = json_response(get(auth(lab_admin), ~p"/api/v1/lab/orders/#{order.id}"), 200)
    assert body["data"]["id"] == order.id
    assert Enum.any?(body["data"]["results"], &(&1["id"] == result.id))

    body = json_response(get(auth(lab_admin), ~p"/api/v1/lab/tests"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == test.id))
  end

  test "lab tests and orders are created and validated", %{
    lab_admin: lab_admin,
    org_id: org_id,
    lab: lab
  } do
    patient = patient_fixture(%{organization_id: org_id})
    category = lab_test_category_fixture(%{organization_id: org_id})

    test_attrs = %{
      "name" => "Rapid Test",
      "price" => "250.00",
      "category_id" => category.id,
      "field_definitions" => %{"result" => %{"type" => "text"}}
    }

    created =
      json_response(post(with_key(auth(lab_admin)), ~p"/api/v1/lab/tests", test_attrs), 201)[
        "data"
      ]

    assert created["name"] == "Rapid Test"

    updated =
      json_response(
        patch(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/tests/#{created["id"]}",
          %{"name" => "Rapid Test v2"}
        ),
        200
      )["data"]

    assert updated["name"] == "Rapid Test v2"

    invalid =
      json_response(
        post(with_key(auth(lab_admin)), ~p"/api/v1/lab/tests", Map.drop(test_attrs, ["name"])),
        422
      )

    assert invalid["error"]["code"] == "validation_failed"

    order_attrs = %{
      "patient_id" => patient.id,
      "payment_type" => "Cash",
      "tests" => [%{"lab_test_id" => created["id"]}]
    }

    order =
      json_response(post(with_key(auth(lab_admin)), ~p"/api/v1/lab/orders", order_attrs), 201)[
        "data"
      ]

    assert order["site_id"] == lab.id
    assert length(order["results"]) == 1

    bad_patient =
      json_response(
        post(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/orders",
          Map.put(order_attrs, "patient_id", "nope")
        ),
        400
      )

    assert bad_patient["error"]["code"] == "bad_request"
  end

  test "lab receipts, specimens, results and payments are recorded", %{
    lab_admin: lab_admin,
    org_id: org_id,
    lab: lab
  } do
    order = lab_order_fixture(%{organization_id: org_id, site_id: lab.id})
    result = lab_order_result_fixture(%{organization_id: org_id, lab_order_id: order.id})
    product = product_fixture(%{organization_id: org_id})

    pending =
      batch_fixture(%{
        organization_id: org_id,
        site_id: lab.id,
        product_id: product.id,
        pending: true
      })

    receipts = json_response(get(auth(lab_admin), ~p"/api/v1/lab/receipts"), 200)
    assert Enum.any?(receipts["data"], &(&1["id"] == pending.id))

    stock = json_response(get(auth(lab_admin), ~p"/api/v1/lab/stock"), 200)
    assert is_list(stock["data"])

    received =
      json_response(
        post(with_key(auth(lab_admin)), ~p"/api/v1/lab/receipts/#{pending.id}/receive", %{}),
        200
      )["data"]

    assert received["id"] == pending.id
    assert received["received_at"]

    collected =
      json_response(
        post(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/orders/#{order.id}/specimens",
          %{"result_ids" => [result.id], "specimen_type" => "blood"}
        ),
        201
      )["data"]

    assert is_integer(collected["id"])

    completed =
      json_response(
        put(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/results/#{result.id}",
          %{"values" => %{"haemoglobin" => 13}}
        ),
        200
      )["data"]

    assert completed["id"] == result.id
    assert completed["status"] == "completed"

    bad_collect =
      json_response(
        post(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/orders/#{order.id}/specimens",
          %{"result_ids" => []}
        ),
        400
      )

    assert bad_collect["error"]["code"] == "bad_request"

    bad_consume =
      json_response(
        post(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/orders/#{order.id}/consumables",
          %{"batch_id" => "nope", "quantity" => 1}
        ),
        400
      )

    assert bad_consume["error"]["code"] == "bad_request"

    receipt_attrs = %{
      "product_id" => product.id,
      "gtin" => unique_gtin(),
      "batch_no" => "LAB-API-#{System.unique_integer([:positive])}",
      "expiry_date" => "2028-01-01",
      "quantity" => 10
    }

    created =
      json_response(post(with_key(auth(lab_admin)), ~p"/api/v1/lab/receipts", receipt_attrs), 201)[
        "data"
      ]

    assert created["site_id"] == lab.id

    payable = lab_order_fixture(%{organization_id: org_id, site_id: lab.id, total_amount: 500})

    payment =
      json_response(
        post(
          with_key(auth(lab_admin)),
          ~p"/api/v1/lab/orders/#{payable.id}/payments",
          %{"amount" => 500, "payment_type" => "Cash"}
        ),
        201
      )["data"]

    assert payment["lab_order_id"] == payable.id
    assert payment["amount"] == "500"
  end

  test "patients are listed, shown and created", %{
    pharmacy_admin: pharmacy_admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    patient = patient_fixture(%{organization_id: org_id})

    visit =
      patient_visit_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        patient_id: patient.id,
        user_id: pharmacy_admin.id,
        visit_type: :pharmacy
      })

    body = json_response(get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/patients"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == patient.id))
    assert body["meta"]["total"] >= 1

    body =
      json_response(get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/patients/#{patient.id}"), 200)

    assert body["data"]["patient"]["id"] == patient.id
    assert Enum.any?(body["data"]["visits"], &(&1["id"] == visit.id))

    attrs = %{
      "full_name" => "New Patient",
      "date_of_birth" => "1991-02-03",
      "gender" => "Male",
      "phone" => "0711111111",
      "gsrn" => System.unique_integer([:positive])
    }

    created =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/patients", attrs),
        201
      )["data"]

    assert created["full_name"] == "New Patient"

    invalid =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/patients",
          Map.drop(attrs, ["full_name"])
        ),
        422
      )

    assert invalid["error"]["code"] == "validation_failed"

    missing =
      json_response(
        get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/patients/not-a-number"),
        404
      )

    assert missing["error"]["code"] == "not_found"
  end

  test "prescriptions are listed, shown and created for each patient shape", %{
    pharmacy_admin: pharmacy_admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    patient = patient_fixture(%{organization_id: org_id})

    visit =
      patient_visit_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        patient_id: patient.id,
        user_id: pharmacy_admin.id,
        visit_type: :pharmacy
      })

    product = product_fixture(%{organization_id: org_id})

    _stock =
      batch_fixture(%{organization_id: org_id, site_id: pharmacy.id, product_id: product.id})

    prescription = prescription_fixture(%{organization_id: org_id, patient_visit_id: visit.id})

    item =
      prescription_item_fixture(%{
        organization_id: org_id,
        prescription_id: prescription.id,
        product_id: product.id
      })

    body = json_response(get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/prescriptions"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == prescription.id))

    body =
      json_response(
        get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/prescriptions/#{prescription.id}"),
        200
      )

    assert Enum.any?(body["data"]["items"], &(&1["id"] == item.id))

    attrs = %{
      "payment_type" => "Cash",
      "patient_id" => patient.id,
      "items" => [%{"product_id" => product.id, "quantity_prescribed" => 2}]
    }

    created =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/prescriptions", attrs),
        201
      )["data"]

    assert created["status"] == "pending"

    walk_in =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions",
          Map.drop(attrs, ["patient_id"])
        ),
        201
      )["data"]

    assert is_integer(walk_in["id"])

    new_patient_attrs = %{
      "payment_type" => "Cash",
      "patient" => %{
        "full_name" => "New Prescription Patient",
        "date_of_birth" => "1992-02-03",
        "gender" => "Female",
        "phone" => "0722222222",
        "gsrn" => System.unique_integer([:positive])
      },
      "items" => [%{"product_id" => product.id, "quantity_prescribed" => 1}]
    }

    with_patient =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions",
          new_patient_attrs
        ),
        201
      )["data"]

    assert is_integer(with_patient["id"])

    bad_patient =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions",
          Map.put(attrs, "patient_id", "nope")
        ),
        400
      )

    assert bad_patient["error"]["code"] == "bad_request"
  end

  test "prescription items are dispensed, verified and paid", %{
    pharmacy_admin: pharmacy_admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    patient = patient_fixture(%{organization_id: org_id})

    visit =
      patient_visit_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        patient_id: patient.id,
        user_id: pharmacy_admin.id,
        visit_type: :pharmacy
      })

    product = product_fixture(%{organization_id: org_id})

    _stock =
      batch_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        product_id: product.id,
        quantity: 20
      })

    prescription = prescription_fixture(%{organization_id: org_id, patient_visit_id: visit.id})

    item =
      prescription_item_fixture(%{
        organization_id: org_id,
        prescription_id: prescription.id,
        product_id: product.id
      })

    dispensed =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions/#{prescription.id}/items/#{item.id}/dispense",
          %{"quantity" => 2}
        ),
        200
      )["data"]

    assert dispensed["quantity_dispensed"] == 2

    verified =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions/#{prescription.id}/items/#{item.id}/verify",
          %{"gtin" => product.gtin}
        ),
        200
      )["data"]

    assert verified["is_verified"] == true

    invalid_gtin =
      json_response(
        post(
          auth(pharmacy_admin),
          ~p"/api/v1/pharmacy/prescriptions/#{prescription.id}/items/#{item.id}/verify",
          %{"gtin" => "abc"}
        ),
        422
      )

    assert invalid_gtin["error"]["code"] == "invalid_gtin"

    payable = prescription_fixture(%{organization_id: org_id, patient_visit_id: visit.id})
    ensure_prescription_payable(org_id, payable.id, Decimal.new("500"))

    payment =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions/#{payable.id}/payments",
          %{"amount" => 500, "payment_type" => "Cash"}
        ),
        201
      )["data"]

    assert payment["prescription_id"] == payable.id

    mismatch =
      json_response(
        post(
          with_key(auth(pharmacy_admin)),
          ~p"/api/v1/pharmacy/prescriptions/#{payable.id}/payments",
          %{"amount" => 1, "payment_type" => "Cash"}
        ),
        422
      )

    assert mismatch["error"]["code"] == "validation_failed"
  end

  test "pharmacy requisitions are listed, shown and created", %{
    pharmacy_admin: pharmacy_admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    product = product_fixture(%{organization_id: org_id})

    requisition =
      requisition_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        product_id: product.id
      })

    body = json_response(get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/requisitions"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == requisition.id))
    assert body["meta"]["total"] >= 1

    body =
      json_response(
        get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/requisitions/#{requisition.id}"),
        200
      )

    assert body["data"]["id"] == requisition.id

    attrs = %{"lines" => [%{"product_id" => product.id, "requested_quantity" => 8}]}

    created =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/requisitions", attrs),
        201
      )["data"]

    assert created["site_id"] == pharmacy.id
    assert length(created["lines"]) == 1

    no_lines =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/requisitions", %{}),
        422
      )

    assert no_lines["error"]["code"] == "validation_failed"

    other_site = site_fixture(%{organization_id: org_id, activities: [:pharmacy]})

    other =
      requisition_fixture(%{
        organization_id: org_id,
        site_id: other_site.id,
        product_id: product.id
      })

    missing =
      json_response(get(auth(pharmacy_admin), ~p"/api/v1/pharmacy/requisitions/#{other.id}"), 404)

    assert missing["error"]["code"] == "not_found"
  end

  test "org requisition queue reviews, rejects and fulfils", %{
    admin: admin,
    pharmacy_admin: pharmacy_admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    product = product_fixture(%{organization_id: org_id})
    attrs = %{"lines" => [%{"product_id" => product.id, "requested_quantity" => 10}]}

    created =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/requisitions", attrs),
        201
      )["data"]

    queue = json_response(get(auth(admin), ~p"/api/v1/org/requisitions"), 200)
    assert Enum.any?(queue["data"], &(&1["id"] == created["id"]))

    shown = json_response(get(auth(admin), ~p"/api/v1/org/requisitions/#{created["id"]}"), 200)
    assert shown["data"]["id"] == created["id"]

    line_id = hd(created["lines"])["id"]

    reviewed =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/requisitions/#{created["id"]}/review",
          %{"decisions" => %{to_string(line_id) => 10}}
        ),
        200
      )["data"]

    assert reviewed["status"] == "approved"

    rejected =
      requisition_fixture(%{
        organization_id: org_id,
        site_id: pharmacy.id,
        product_id: product.id
      })

    rejected_body =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/requisitions/#{rejected.id}/reject",
          %{"rejection_reason" => "Out of stock"}
        ),
        200
      )["data"]

    assert rejected_body["status"] == "rejected"
    assert rejected_body["rejection_reason"] == "Out of stock"

    no_reason =
      json_response(
        post(with_key(auth(admin)), ~p"/api/v1/org/requisitions/#{rejected.id}/reject", %{}),
        400
      )

    assert no_reason["error"]["code"] == "bad_request"

    fulfill_request =
      json_response(
        post(with_key(auth(pharmacy_admin)), ~p"/api/v1/pharmacy/requisitions", attrs),
        201
      )["data"]

    fulfill_line_id = hd(fulfill_request["lines"])["id"]

    json_response(
      post(
        with_key(auth(admin)),
        ~p"/api/v1/org/requisitions/#{fulfill_request["id"]}/review",
        %{"decisions" => %{to_string(fulfill_line_id) => 6}}
      ),
      200
    )

    batch = org_batch_fixture(%{organization_id: org_id, product_id: product.id, quantity: 20})

    fulfilled =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/requisitions/#{fulfill_request["id"]}/fulfill",
          %{
            "dispatches" => [
              %{"line_id" => fulfill_line_id, "batch_id" => batch.id, "quantity" => 6}
            ]
          }
        ),
        200
      )["data"]

    assert fulfilled["status"] == "fulfilled"

    bad_dispatches =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/requisitions/#{created["id"]}/fulfill",
          %{"dispatches" => %{"bad" => true}}
        ),
        400
      )

    assert bad_dispatches["error"]["code"] == "bad_request"
  end

  test "team members are listed, invited and updated", %{
    admin: admin,
    org_id: org_id
  } do
    body = json_response(get(auth(admin), ~p"/api/v1/org/team"), 200)
    assert Enum.any?(body["data"], &(&1["id"] == admin.id))
    assert body["meta"]["total"] >= 1

    email = valid_user_email()

    invited =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/team",
          %{"name" => "New Staff", "email" => email, "roles" => ["pharmacist"]}
        ),
        201
      )["data"]

    assert invited["email"] == email
    assert "pharmacy" in invited["portals"]

    member = staff_fixture(%{organization_id: org_id, invited_by_id: admin.id, role: :pharmacist})

    deactivated =
      json_response(
        patch(with_key(auth(admin)), ~p"/api/v1/org/team/#{member.id}", %{"is_active" => false}),
        200
      )["data"]

    assert deactivated["id"] == member.id

    reactivated =
      json_response(
        patch(with_key(auth(admin)), ~p"/api/v1/org/team/#{member.id}", %{"is_active" => "true"}),
        200
      )["data"]

    assert reactivated["id"] == member.id

    updated =
      json_response(
        patch(
          with_key(auth(admin)),
          ~p"/api/v1/org/team/#{member.id}",
          %{"roles" => ["lab_technician"]}
        ),
        200
      )["data"]

    assert updated["id"] == member.id

    duplicate =
      json_response(
        post(
          with_key(auth(admin)),
          ~p"/api/v1/org/team",
          %{"name" => "Duplicate", "email" => admin.email, "roles" => ["pharmacist"]}
        ),
        422
      )

    assert duplicate["error"]["code"] == "validation_failed"
  end

  test "org dashboard and earnings return report shapes", %{
    admin: admin,
    org_id: org_id,
    pharmacy: pharmacy
  } do
    _payment = payment_fixture(%{organization_id: org_id, amount: Decimal.new("500")})

    body = json_response(get(auth(admin), ~p"/api/v1/org/dashboard"), 200)
    assert {:ok, _} = Date.from_iso8601(body["data"]["from"])
    assert {:ok, _} = Date.from_iso8601(body["data"]["to"])
    assert is_map(body["data"]["stats"])

    body =
      json_response(
        get(
          auth(admin),
          ~p"/api/v1/org/dashboard",
          %{"site_id" => pharmacy.id, "range" => "all_time", "search" => "patient"}
        ),
        200
      )

    assert is_map(body["data"]["stats"])

    body =
      json_response(
        get(auth(admin), ~p"/api/v1/org/dashboard", %{"from" => "bad", "to" => "bad"}),
        200
      )

    assert is_binary(body["data"]["from"])

    body = json_response(get(auth(admin), ~p"/api/v1/org/earnings"), 200)
    assert is_binary(body["data"]["total"])
    assert is_list(body["data"]["by_site"])
    assert is_list(body["data"]["by_payment_method"])
    assert is_list(body["data"]["profitability"])
  end

  defp auth(user) do
    conn =
      post(build_conn(), ~p"/api/v1/login", %{email: user.email, password: valid_user_password()})

    token = json_response(conn, 200)["access_token"]

    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
  end

  defp with_key(conn, key \\ "api-surface-#{System.unique_integer([:positive])}") do
    put_req_header(conn, "idempotency-key", key)
  end
end
