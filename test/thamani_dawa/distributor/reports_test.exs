defmodule ThamaniDawa.Distributor.ReportsTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Reports
  alias ThamaniDawa.GS1.MemberApiStub

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)
    prepay_allowance_fixture(organization.id, user, 100)

    %{organization: organization, user: user, warehouse: warehouse, destination: destination}
  end

  defp unit(ctx, attrs \\ %{}),
    do: received_unit_fixture(ctx.organization.id, ctx.warehouse.id, ctx.user.id, attrs)

  describe "shipper_labels/1" do
    test "includes the material description and sorted serials packed into each shipper", ctx do
      first = unit(ctx, %{serial: "SN-B"})
      second = unit(ctx, %{serial: "SN-A", product: first.product})

      shipment =
        shipment_fixture(ctx.organization.id, ctx.user, %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      mobile_user = mobile_user_fixture(ctx.organization.id)
      {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)

      {:ok, shipper} =
        Distributor.create_shipper(mobile_user, shipment.id, %{
          "material_description" => "Paracetamol 500mg"
        })

      Enum.each([first, second], fn batch ->
        {:ok, _item} =
          Distributor.scan_item(mobile_user, shipper.id, %{
            "raw_data_matrix" => data_matrix_for(batch)
          })
      end)

      {:ok, shipment} = Distributor.submit_shipment(mobile_user, shipment.id)
      {:ok, _approved} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)
      approved = Distributor.get_shipment!(ctx.organization.id, shipment.id)

      [label] = Reports.shipper_labels(approved)

      assert label.material_description == "Paracetamol 500mg"
      assert label.serials == ["SN-A", "SN-B"]
      assert label.unit_count == 2
    end

    test "a pallet label counts the units inside its shippers", ctx do
      first = unit(ctx, %{serial: "PAL-1"})
      second = unit(ctx, %{serial: "PAL-2", product: first.product})

      shipment =
        shipment_fixture(ctx.organization.id, ctx.user, %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      mobile_user = mobile_user_fixture(ctx.organization.id)
      {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
      {:ok, alpha} = Distributor.create_shipper(mobile_user, shipment.id, %{})
      {:ok, beta} = Distributor.create_shipper(mobile_user, shipment.id, %{})

      Enum.each([{alpha, first}, {beta, second}], fn {shipper, batch} ->
        {:ok, _} =
          Distributor.scan_item(mobile_user, shipper.id, %{
            "raw_data_matrix" => data_matrix_for(batch)
          })
      end)

      assert {:ok, _pallet} =
               Distributor.wrap_in_pallet(mobile_user, shipment.id, [alpha.id, beta.id])

      {:ok, shipment} = Distributor.submit_shipment(mobile_user, shipment.id)
      {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)
      approved = Distributor.get_shipment!(ctx.organization.id, shipment.id)

      assert [pallet] = Reports.pallet_labels(approved)
      assert pallet.shipper_count == 2
      assert pallet.unit_count == 2
      assert pallet.serials == []
      assert Enum.map(pallet.shippers, & &1.unit_count) == [1, 1]

      shippers = Reports.shipper_labels(approved)
      assert length(shippers) == 2
      assert Enum.sort(Enum.flat_map(shippers, & &1.serials)) == ["PAL-1", "PAL-2"]

      registered = MemberApiStub.shipper_sscc_requests()
      assert Enum.sort(Enum.flat_map(registered, & &1["serials"])) == ["PAL-1", "PAL-2"]
      assert MemberApiStub.create_requests() == []

      assert [pallet_request] = MemberApiStub.pallet_requests()
      assert Enum.sort(pallet_request["ssccs"]) == Enum.sort(Enum.map(shippers, & &1.sscc))
    end

    test "a pallet replaces logistic SSCCs GS1 will not aggregate", ctx do
      first = unit(ctx, %{serial: "PAL-3"})
      second = unit(ctx, %{serial: "PAL-4", product: first.product})

      shipment =
        shipment_fixture(ctx.organization.id, ctx.user, %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      mobile_user = mobile_user_fixture(ctx.organization.id)
      {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
      {:ok, alpha} = Distributor.create_shipper(mobile_user, shipment.id, %{})
      {:ok, beta} = Distributor.create_shipper(mobile_user, shipment.id, %{})

      Enum.each([{alpha, first}, {beta, second}], fn {shipper, batch} ->
        {:ok, _} =
          Distributor.scan_item(mobile_user, shipper.id, %{
            "raw_data_matrix" => data_matrix_for(batch)
          })
      end)

      assert {:ok, _pallet} =
               Distributor.wrap_in_pallet(mobile_user, shipment.id, [alpha.id, beta.id])

      {:ok, shipment} = Distributor.submit_shipment(mobile_user, shipment.id)

      stale = %{"616400505600000041" => alpha.id, "616400505600000058" => beta.id}

      Enum.each(stale, fn {code, id} ->
        Repo.update_all(
          from(s in ThamaniDawa.Distributor.Shipper, where: s.id == ^id),
          set: [sscc: code, sscc_assigned_at: DateTime.utc_now(:second)]
        )
      end)

      MemberApiStub.fail_next_pallet(
        {:invalid,
         "These shipper SSCCs aren't on your account: 616400505600000041, 616400505600000058"}
      )

      assert {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)
      approved = Distributor.get_shipment!(ctx.organization.id, shipment.id)

      fresh =
        approved.shippers
        |> Enum.filter(&(&1.id in [alpha.id, beta.id]))
        |> Map.new(&{&1.id, &1.sscc})

      refute fresh[alpha.id] == "616400505600000041"
      refute fresh[beta.id] == "616400505600000058"

      assert [rejected, accepted] = MemberApiStub.pallet_requests()
      assert Enum.sort(rejected["ssccs"]) == ["616400505600000041", "616400505600000058"]
      assert Enum.sort(accepted["ssccs"]) == Enum.sort(Map.values(fresh))
    end

    test "a pallet registers shippers by address when GS1 does not know the destination GLN",
         ctx do
      first = unit(ctx, %{serial: "PAL-5"})
      second = unit(ctx, %{serial: "PAL-6", product: first.product})

      shipment =
        shipment_fixture(ctx.organization.id, ctx.user, %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      mobile_user = mobile_user_fixture(ctx.organization.id)
      {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
      {:ok, alpha} = Distributor.create_shipper(mobile_user, shipment.id, %{})
      {:ok, beta} = Distributor.create_shipper(mobile_user, shipment.id, %{})

      Enum.each([{alpha, first}, {beta, second}], fn {shipper, batch} ->
        {:ok, _} =
          Distributor.scan_item(mobile_user, shipper.id, %{
            "raw_data_matrix" => data_matrix_for(batch)
          })
      end)

      assert {:ok, _pallet} =
               Distributor.wrap_in_pallet(mobile_user, shipment.id, [alpha.id, beta.id])

      {:ok, shipment} = Distributor.submit_shipment(mobile_user, shipment.id)

      Repo.update_all(
        from(s in ThamaniDawa.Distributor.Shipment, where: s.id == ^shipment.id),
        set: [
          destination_company: "Demo Care CBD Pharmacy",
          destination_address: "Kimathi Street, Nairobi CBD",
          destination_city: nil,
          destination_country: nil
        ]
      )

      MemberApiStub.fail_next({:invalid, "to.gln not found."})

      assert {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)

      requests = MemberApiStub.shipper_sscc_requests()
      assert length(requests) == 3

      address =
        Enum.find(requests, fn request ->
          request["to"]["company_name"] == "Demo Care CBD Pharmacy"
        end)

      assert address["to"] == %{
               "company_name" => "Demo Care CBD Pharmacy",
               "address" => "Kimathi Street",
               "city" => "Nairobi CBD",
               "country" => "KE"
             }

      refute Map.has_key?(address["to"], "gln")
    end

    test "returns an empty list for a shipment that hasn't been approved", ctx do
      shipment =
        submitted_shipment_fixture(ctx.organization.id, ctx.user, [unit(ctx)], %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      assert Reports.shipper_labels(shipment) == []
    end
  end
end
