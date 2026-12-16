defmodule ThamaniDawa.NotificationsTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Notifications
  alias ThamaniDawa.Notifications.Wording

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  setup do
    org = manufacturer_organization_fixture()
    admin = staff_fixture(%{organization_id: org.id, role: :admin})
    operator = manufacturer_user_fixture(%{organization_id: org.id})

    %{
      org: org,
      scope: Authorization.scope_for_user(admin),
      operator_scope: Authorization.scope_for_user(operator)
    }
  end

  describe "drafts" do
    test "saves a draft with only a step", %{scope: scope} do
      assert {:ok, rule} = Notifications.create_draft(scope, %{trigger: "serials_created"})
      assert rule.status == "draft"
      assert rule.grouping == nil
      assert rule.created_by_id == scope.user.id
    end

    test "defaults shipper and pallet rules to all together", %{scope: scope} do
      assert {:ok, rule} = Notifications.create_draft(scope, %{trigger: "shipper_packed"})
      assert rule.grouping == "together"

      assert {:ok, rule} = Notifications.update_draft(scope, rule, %{trigger: "dispatched"})
      assert rule.grouping == nil
    end

    test "rejects an unknown step", %{scope: scope} do
      assert {:error, changeset} = Notifications.create_draft(scope, %{trigger: "arrived"})
      assert %{trigger: ["is invalid"]} = errors_on(changeset)
    end

    test "cleans recipients and flags bad spelling", %{scope: scope} do
      assert {:ok, rule} =
               Notifications.create_draft(scope, %{
                 trigger: "dispatched",
                 recipients: [" QA@AcmePharma.com ", "qa@acmepharma.com", ""]
               })

      assert rule.recipients == ["qa@acmepharma.com"]

      assert {:error, changeset} =
               Notifications.update_draft(scope, rule, %{recipients: ["qa@acmepharma"]})

      assert %{recipients: ["check the spelling of qa@acmepharma"]} = errors_on(changeset)
    end

    test "stores a blank message as no message", %{scope: scope} do
      assert {:ok, rule} =
               Notifications.create_draft(scope, %{trigger: "dispatched", message: "  "})

      assert rule.message == nil
      assert Wording.message(rule) == Wording.default_message("dispatched")
    end

    test "drops products from another organization", %{scope: scope, org: org} do
      mine = manufacturer_product_fixture(org.id)
      other = manufacturer_product_fixture(manufacturer_organization_fixture().id)

      assert {:ok, rule} =
               Notifications.create_draft(scope, %{
                 trigger: "dispatched",
                 all_products: false,
                 product_ids: [mine.id, other.id]
               })

      assert rule.product_ids == [mine.id]
    end

    test "needs the organization settings permission", %{operator_scope: scope} do
      assert {:error, :forbidden} =
               Notifications.create_draft(scope, %{trigger: "dispatched"})
    end
  end

  describe "turning rules on" do
    test "needs a recipient", %{scope: scope} do
      {:ok, rule} = Notifications.create_draft(scope, %{trigger: "dispatched"})
      assert {:error, changeset} = Notifications.activate_rule(scope, rule)
      assert %{recipients: ["add at least one email address"]} = errors_on(changeset)
    end

    test "needs a product when only some are picked", %{scope: scope} do
      {:ok, rule} =
        Notifications.create_draft(scope, %{
          trigger: "dispatched",
          recipients: ["qa@acmepharma.com"],
          all_products: false
        })

      assert {:error, changeset} = Notifications.activate_rule(scope, rule)
      assert %{product_ids: ["pick at least one product"]} = errors_on(changeset)
    end

    test "turns on, pauses and resumes", %{scope: scope} do
      {:ok, rule} =
        Notifications.create_draft(scope, %{trigger: "dispatched", recipients: ["a@b.co"]})

      assert {:ok, rule} = Notifications.activate_rule(scope, rule)
      assert rule.status == "active"
      assert {:ok, rule} = Notifications.pause_rule(scope, rule)
      assert rule.status == "paused"
      assert {:ok, rule} = Notifications.resume_rule(scope, rule)
      assert rule.status == "active"
    end

    test "refuses a rule from another organization", %{scope: scope} do
      other_admin =
        staff_fixture(%{organization_id: manufacturer_organization_fixture().id, role: :admin})

      {:ok, rule} =
        Notifications.create_draft(Authorization.scope_for_user(other_admin), %{
          trigger: "dispatched"
        })

      assert {:error, :forbidden} = Notifications.activate_rule(scope, rule)
    end
  end

  describe "matching_rules/3" do
    test "returns active rules for the step and product", %{scope: scope, org: org} do
      product = manufacturer_product_fixture(org.id)
      other = manufacturer_product_fixture(org.id)

      {:ok, all} =
        Notifications.create_draft(scope, %{trigger: "dispatched", recipients: ["a@b.co"]})

      {:ok, all} = Notifications.activate_rule(scope, all)

      {:ok, some} =
        Notifications.create_draft(scope, %{
          trigger: "dispatched",
          recipients: ["a@b.co"],
          all_products: false,
          product_ids: [product.id]
        })

      {:ok, some} = Notifications.activate_rule(scope, some)
      {:ok, _draft} = Notifications.create_draft(scope, %{trigger: "dispatched"})

      ids = &(&1 |> Enum.map(fn r -> r.id end) |> Enum.sort())

      assert ids.(Notifications.matching_rules(org.id, "dispatched", product.id)) ==
               Enum.sort([all.id, some.id])

      assert ids.(Notifications.matching_rules(org.id, "dispatched", other.id)) == [all.id]
      assert Notifications.matching_rules(org.id, "damaged", product.id) == []
    end
  end
end
