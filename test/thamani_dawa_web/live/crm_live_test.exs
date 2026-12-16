defmodule ThamaniDawaWeb.CrmLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures

  alias ThamaniDawa.Crm

  setup do
    operator = user_fixture(%{email: "gs1@gs1kenya.org"})
    # A colleague in the GS1 organization, e.g. Roslyn.
    colleague = user_fixture(%{name: "Roslyn", organization_id: operator.organization_id})
    %{operator: operator, colleague: colleague}
  end

  test "the GS1 account adds a contact and lands on its page", %{conn: conn, operator: operator} do
    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/crm/new")

    assert {:error, {:live_redirect, %{to: "/admin/crm/" <> _id}}} =
             view
             |> form("#crm-contact-form",
               contact: %{name: "Dr. Achieng", company: "Afya Pharmacy", stage: "contacted"}
             )
             |> render_submit()

    [%{contact: contact}] = Crm.list_contacts()
    assert contact.name == "Dr. Achieng"
    assert contact.owner_id == operator.id
  end

  test "log a meeting and assign a task to a colleague", %{
    conn: conn,
    operator: operator,
    colleague: colleague
  } do
    {:ok, contact} = Crm.create_contact(%{name: "Mutua Distributors"}, operator)
    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/crm/#{contact.id}")

    view
    |> form("#crm-activity-form",
      activity: %{kind: "meeting", occurred_at: "2026-12-15T10:30", summary: "Demoed scanning"}
    )
    |> render_submit()

    view
    |> form("#crm-task-form",
      task: %{title: "Send pricing", assignee_id: colleague.id, due_on: "2026-12-20"}
    )
    |> render_submit()

    contact = Crm.get_contact!(contact.id)

    assert [%{summary: "Demoed scanning", occurred_at: ~U[2026-12-15 07:30:00Z]}] =
             contact.activities

    assert [%{title: "Send pricing", assignee_id: assignee_id} = task] = contact.tasks
    assert assignee_id == colleague.id
    assert has_element?(view, "#crm-task-#{task.id}")
  end

  test "a colleague sees their tasks and can mark them done", %{
    conn: conn,
    operator: operator,
    colleague: colleague
  } do
    {:ok, task} = Crm.create_task(%{title: "Call back", assignee_id: colleague.id}, operator)
    {:ok, mine} = Crm.create_task(%{title: "Operator task", assignee_id: operator.id}, operator)

    {:ok, view, _html} = live(log_in_user(conn, colleague), ~p"/admin/crm/tasks")

    assert has_element?(view, "#crm-task-#{task.id}")
    refute has_element?(view, "#crm-task-#{mine.id}")

    view |> element("#toggle-crm-task-#{task.id}") |> render_click()
    assert Crm.get_task!(task.id).status == :done
  end

  test "tasks can only go to the GS1 team", %{operator: operator} do
    outsider = user_fixture()

    assert {:error, changeset} =
             Crm.create_task(%{title: "Nope", assignee_id: outsider.id}, operator)

    assert changeset.errors[:assignee_id]
  end

  test "contacts can be classified and filtered by type", %{conn: conn, operator: operator} do
    {:ok, maker} = Crm.create_contact(%{name: "Maker Co", kind: "manufacturer"}, operator)
    {:ok, mover} = Crm.create_contact(%{name: "Mover Ltd", kind: "distributor"}, operator)

    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/crm?kind=manufacturer")

    assert has_element?(view, "#crm-contact-#{maker.id}")
    refute has_element?(view, "#crm-contact-#{mover.id}")
  end

  test "users outside the GS1 organization cannot open the CRM", %{conn: conn} do
    outsider = user_fixture()

    assert {:error, {:redirect, %{to: "/"}}} = live(log_in_user(conn, outsider), ~p"/admin/crm")
  end
end
