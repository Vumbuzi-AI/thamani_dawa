defmodule ThamaniDawaWeb.Api.V1.LabControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.LabOrdersFixtures
  import ThamaniDawa.LabTestsFixtures
  import ThamaniDawa.PaymentsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.LabOrders

  setup do
    admin = user_fixture()
    org_id = admin.organization_id
    lab = site_fixture(%{organization_id: org_id, activities: [:laboratory]})
    other_lab = site_fixture(%{organization_id: org_id, activities: [:laboratory]})
    pharmacy = site_fixture(%{organization_id: org_id, activities: [:pharmacy]})

    technician =
      staff_fixture(%{
        organization_id: org_id,
        invited_by_id: admin.id,
        site_id: lab.id,
        role: :lab_technician
      })

    pharmacist =
      staff_fixture(%{
        organization_id: org_id,
        invited_by_id: admin.id,
        site_id: pharmacy.id,
        role: :pharmacist
      })

    lab_test = lab_test_fixture(%{organization_id: org_id, name: "Full blood count"})
    order = lab_order_fixture(%{organization_id: org_id, site_id: lab.id})

    _result =
      lab_order_result_fixture(%{
        organization_id: org_id,
        lab_order_id: order.id,
        lab_test_id: lab_test.id
      })

    payment =
      payment_fixture(%{organization_id: org_id, lab_order_id: order.id})

    other_order = lab_order_fixture(%{organization_id: org_id, site_id: other_lab.id})

    elsewhere =
      payment_fixture(%{organization_id: org_id, lab_order_id: other_order.id})

    {:ok,
     technician: technician,
     pharmacist: pharmacist,
     lab: lab,
     pharmacy: pharmacy,
     lab_test: lab_test,
     order: order,
     payment: payment,
     elsewhere: elsewhere}
  end

  test "lists the current site's lab payments", ctx do
    body = ctx.technician |> auth() |> get(~p"/api/v1/lab/transactions") |> json_response(200)

    assert [%{"id" => id, "order_type" => "lab_order"}] = body["data"]
    assert id == ctx.payment.id
    assert body["meta"]["total"] == 1
  end

  test "a lab transaction shows its order reference, patient and test lines", ctx do
    body =
      ctx.technician
      |> auth()
      |> get(~p"/api/v1/lab/transactions/#{ctx.payment.id}")
      |> json_response(200)

    data = body["data"]
    assert data["payment"]["id"] == ctx.payment.id
    assert data["lab_order"]["reference"] == LabOrders.reference(ctx.order)
    assert data["lab_order"]["reference"] =~ ~r/^LO-\d{4}-\d{4,}$/
    assert data["patient"]["id"]
    assert [%{"name" => "Full blood count", "qty" => 1}] = data["items"]
    assert data["time"]
  end

  test "another site's lab payment is not found", ctx do
    ctx.technician
    |> auth()
    |> get(~p"/api/v1/lab/transactions/#{ctx.elsewhere.id}")
    |> json_response(404)
  end

  test "lab orders carry the LO reference", ctx do
    body =
      ctx.technician
      |> auth()
      |> get(~p"/api/v1/lab/orders/#{ctx.order.id}")
      |> json_response(200)

    assert body["data"]["reference"] == LabOrders.reference(ctx.order)
  end

  test "pharmacy transactions leave out lab payments", ctx do
    org_id = ctx.pharmacist.organization_id
    order = lab_order_fixture(%{organization_id: org_id, site_id: ctx.pharmacy.id})
    lab_payment = payment_fixture(%{organization_id: org_id, lab_order_id: order.id})
    assert lab_payment.site_id == ctx.pharmacy.id

    body =
      ctx.pharmacist |> auth() |> get(~p"/api/v1/pharmacy/transactions") |> json_response(200)

    refute lab_payment.id in Enum.map(body["data"]["transactions"], & &1["id"])
  end

  defp auth(user) do
    conn =
      post(build_conn(), ~p"/api/v1/login", %{email: user.email, password: valid_user_password()})

    token = json_response(conn, 200)["access_token"]

    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
  end
end
