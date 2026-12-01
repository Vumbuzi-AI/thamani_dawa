defmodule ThamaniDawa.Manufacturing.PalletShipperEligibilityTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.AggregationSession
  alias ThamaniDawa.Manufacturing.AggregationSessionItem
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.{Pallet, PalletPacking, Shipment, ShipmentItem, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})

    %{organization: organization, site: site, user: user}
  end

  test "rejects a shipper from another organization", %{organization: organization} do
    other_org = manufacturer_organization_fixture()
    shipper = pallet_ready_shipper_fixture(other_org.id)

    assert {:error, :unknown_shipper} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects an in-transit shipper", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id, status: "in_transit")

    assert {:error, :shipper_in_transit} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects a blocked shipper", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id, status: "blocked")

    assert {:error, :shipper_blocked} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects a shipper that is not completed", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id, status: "available")

    assert {:error, :shipper_not_completed} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects a shipper already on a pallet", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id)
    pallet = insert_pallet(organization.id)

    {1, _} =
      from(s in ShipperSscc, where: s.id == ^shipper.id and s.organization_id == ^organization.id)
      |> Repo.update_all(set: [manufacturer_pallet_id: pallet.id])

    shipper = Repo.get!(ShipperSscc, shipper.id)

    assert {:error, :already_aggregated} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects a shipper already on a shipment", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id)
    insert_shipment_item(organization.id, shipper)

    assert {:error, :on_shipment} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects an empty shipper", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id, count: 0)

    assert {:error, :empty_shipper} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "rejects a shipper claimed by another draft and allows the current draft", %{
    organization: organization,
    site: site,
    user: user
  } do
    shipper = pallet_ready_shipper_fixture(organization.id, from_gln: site.gln)
    owner = {:user, user}
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    assert {:ok, :created, _scan} =
             PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    assert {:error, :already_claimed} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)

    assert {:error, :already_claimed} =
             Manufacturing.pallet_shipper_eligibility(
               organization.id,
               shipper,
               draft_id: Ecto.UUID.generate()
             )

    assert :ok =
             Manufacturing.pallet_shipper_eligibility(
               organization.id,
               shipper,
               draft_id: box.id
             )
  end

  test "rejects a shipper stored in an active pallet session", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id)
    session = insert_pallet_session(organization.id)
    insert_session_item(session.id, shipper)

    assert {:error, :already_claimed} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)

    assert :ok =
             Manufacturing.pallet_shipper_eligibility(
               organization.id,
               shipper,
               session_id: session.id
             )
  end

  test "rejects a different destination", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id)

    assert {:error, :different_destination} =
             Manufacturing.pallet_shipper_eligibility(
               organization.id,
               shipper,
               destination_gln: Gln.generate!()
             )
  end

  test "rejects a shipper with no destination", %{organization: organization} do
    shipper = pallet_ready_shipper_fixture(organization.id, to_gln: nil)

    assert {:error, :missing_destination} =
             Manufacturing.pallet_shipper_eligibility(organization.id, shipper)
  end

  test "accepts a completed, unclaimed shipper with a destination", %{
    organization: organization
  } do
    shipper = pallet_ready_shipper_fixture(organization.id)

    assert :ok =
             Manufacturing.pallet_shipper_eligibility(
               organization.id,
               shipper,
               destination_gln: shipper.to_gln
             )
  end

  test "a pallet session accepts a completed flow-A shipper", %{
    organization: organization,
    user: user
  } do
    shipper = pallet_ready_shipper_fixture(organization.id)
    {:ok, session} = Operations.start_pallet_session(organization.id, user.id)

    assert {:ok, summary} =
             Operations.capture_shipper_scan(organization.id, session.id, shipper.code)

    assert summary.captured_item_count == 1
  end

  test "a pallet session only accepts and keeps shippers from the given origin", %{
    organization: organization,
    site: site,
    user: user
  } do
    local = pallet_ready_shipper_fixture(organization.id, from_gln: site.gln)
    elsewhere = pallet_ready_shipper_fixture(organization.id, from_gln: Gln.generate!())
    {:ok, session} = Operations.start_pallet_session(organization.id, user.id)

    assert {:error, :different_origin} =
             Operations.capture_shipper_scan(organization.id, session.id, elsewhere.code,
               origin_gln: site.gln
             )

    assert {:ok, _summary} =
             Operations.capture_shipper_scan(organization.id, session.id, local.code,
               origin_gln: site.gln
             )

    assert :ok = Operations.ensure_session_origin(organization.id, session.id, site.gln)

    assert {:error, :different_origin} =
             Operations.ensure_session_origin(organization.id, session.id, elsewhere.from_gln)
  end

  test "shipper status no longer accepts assigned" do
    changeset =
      ShipperSscc.changeset(%ShipperSscc{}, %{
        "code" => "061600000000000001",
        "status" => "assigned"
      })

    assert Keyword.has_key?(changeset.errors, :status)
  end

  defp insert_pallet(organization_id) do
    number = rem(System.unique_integer([:positive]), 1_000_000_000)
    suffix = number |> Integer.to_string() |> String.pad_leading(9, "0")
    body = "06160000" <> suffix
    code = body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))

    Repo.insert!(%Pallet{organization_id: organization_id, code: code})
  end

  defp insert_shipment_item(organization_id, shipper) do
    shipment =
      Repo.insert!(%Shipment{
        organization_id: organization_id,
        reference: "SHP-#{System.unique_integer([:positive])}",
        order_number: "PO-24109",
        origin_gln: shipper.from_gln,
        origin_company: "Factory",
        origin_address: "Nairobi",
        destination_gln: shipper.to_gln,
        destination_company: "Warehouse",
        destination_address: "Mombasa"
      })

    Repo.insert!(%ShipmentItem{
      manufacturer_shipment_id: shipment.id,
      manufacturer_shipper_sscc_id: shipper.id
    })
  end

  defp insert_pallet_session(organization_id) do
    %AggregationSession{organization_id: organization_id}
    |> AggregationSession.changeset(%{
      "session_type" => "pallet",
      "status" => "scanning"
    })
    |> Repo.insert!()
  end

  defp insert_session_item(session_id, shipper) do
    %AggregationSessionItem{}
    |> AggregationSessionItem.changeset(%{
      "manufacturer_aggregation_session_id" => session_id,
      "manufacturer_shipper_sscc_id" => shipper.id,
      "raw_identifier" => shipper.code,
      "captured_at" => DateTime.utc_now() |> DateTime.truncate(:second)
    })
    |> Repo.insert!()
  end
end
