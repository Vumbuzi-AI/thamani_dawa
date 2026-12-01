defmodule ThamaniDawaWeb.ManufacturerSerialWizardBatchNumberTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Operations

  @form "#manufacturer-serial-generation-form"

  setup %{conn: conn} do
    MemberApiStub.reset()
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    %{
      conn: log_in_user(conn, user),
      organization: organization,
      site: site,
      product: product
    }
  end

  defp params(batch_no) do
    %{
      "batch_no" => batch_no,
      "production_date" => "2026-11-20",
      "expiry_date" => "2027-11-20",
      "primary_quantity" => "4",
      "shipper_quantity" => "2"
    }
  end

  defp open_wizard(conn, product) do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/products/#{product.gtin}/serials/new")
    view
  end

  defp change(view, batch_no) do
    view
    |> form(@form, %{"serial_generation" => params(batch_no)})
    |> render_change()

    render_async(view)
  end

  defp next(view, batch_no) do
    view
    |> form(@form, %{"serial_generation" => params(batch_no)})
    |> render_submit()

    render_async(view)
  end

  defp attrs(site, batch_no) do
    batch_no
    |> params()
    |> Map.drop(["primary_quantity", "shipper_quantity"])
    |> Map.merge(%{
      "pack_quantity" => "4",
      "packs_per_shipper" => "2",
      "create_shippers" => false,
      "from_gln" => site.gln
    })
  end

  defp create_local_batch(ctx, batch_no) do
    {:ok, %{batch: batch}} =
      Operations.prepare_generation(
        ctx.organization.id,
        ctx.product.id,
        attrs(ctx.site, batch_no)
      )

    batch
  end

  test "a local duplicate differing by case and spaces blocks Next", ctx do
    batch = create_local_batch(ctx, "TEST-1")
    view = open_wizard(ctx.conn, ctx.product)

    change(view, "  test-1 ")

    assert has_element?(view, ".td-field-error", "can't differ only by letter case")

    assert has_element?(
             view,
             ~s(#serial-wizard-existing-batch[href$="/serials?batch=#{batch.batch_no}"])
           )

    next(view, "  test-1 ")

    assert has_element?(view, "#serial-wizard-step-batch.is-current")
  end

  test "a batch only GS1 knows about blocks Next without a batch link", ctx do
    {:ok, _result} =
      MemberApi.create_serials(
        %{
          "barcode" => ctx.product.gtin,
          "batch" => "REMOTE-1",
          "production" => "2026-11-20",
          "expiry" => "2027-11-20",
          "trade_item_qty" => 1,
          "create_shippers" => false
        },
        api_token: "test"
      )

    view = open_wizard(ctx.conn, ctx.product)
    next(view, "remote-1")

    assert has_element?(view, ".td-field-error", "REMOTE-1 already exists")
    assert has_element?(view, "#serial-wizard-step-batch.is-current")
    refute has_element?(view, "#serial-wizard-existing-batch")
  end

  test "an unused number advances to the order step", ctx do
    view = open_wizard(ctx.conn, ctx.product)
    next(view, "FRESH-1")

    assert has_element?(view, "#serial-wizard-step-order.is-current")
  end

  test "spaces inside the number and numbers over 20 characters are rejected", ctx do
    view = open_wizard(ctx.conn, ctx.product)

    change(view, "AB 1")
    assert has_element?(view, ".td-field-error", "spaces or unsupported characters")

    change(view, String.duplicate("A", 21))
    assert has_element?(view, ".td-field-error", "20 characters or fewer")
  end

  test "a number taken after Next returns the user to step one on submit", ctx do
    view = open_wizard(ctx.conn, ctx.product)
    next(view, "RACE-1")
    create_local_batch(ctx, "race-1")

    view |> form(@form) |> render_submit()

    assert has_element?(view, "#serial-wizard-step-batch.is-current")
    assert has_element?(view, ".td-field-error", "already exists")
    assert has_element?(view, ~s(input[name="serial_generation[batch_no]"][value="RACE-1"]))
    assert [_only] = Manufacturing.list_batches(ctx.organization.id, ctx.product.id)
  end

  test "prepare_generation returns a changeset for duplicates on the same product only", ctx do
    create_local_batch(ctx, "DUP-1")

    for batch_no <- ["DUP-1", " dup-1 "] do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Operations.prepare_generation(
                 ctx.organization.id,
                 ctx.product.id,
                 attrs(ctx.site, batch_no)
               )

      assert Keyword.has_key?(changeset.errors, :batch_no)
    end

    other = manufacturer_product_fixture(ctx.organization.id)

    assert {:ok, _result} =
             Operations.prepare_generation(
               ctx.organization.id,
               other.id,
               attrs(ctx.site, "DUP-1")
             )
  end
end
