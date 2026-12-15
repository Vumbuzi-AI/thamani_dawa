defmodule ThamaniDawa.Manufacturing.PalletPackingTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{PalletBox, PalletPacking, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    other_user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    Process.put(:origin_gln, site.gln)

    %{
      organization: organization,
      site: site,
      user: user,
      other_user: other_user,
      owner: {:user, user},
      other_owner: {:user, other_user}
    }
  end

  test "open creates a draft, resumes it, and isolates owners", %{
    organization: organization,
    site: site,
    owner: owner,
    other_owner: other_owner,
    user: user
  } do
    {:ok, :created, first} = PalletPacking.open_pallet(organization.id, owner)
    {:ok, :existing, again} = PalletPacking.open_pallet(organization.id, owner)
    assert again.id == first.id

    {:ok, :created, second} = PalletPacking.open_pallet(organization.id, other_owner)
    refute second.id == first.id

    assert {:error, :not_found} =
             PalletPacking.get_pallet_box(organization.id, first.id, other_owner)

    {mobile, _pin} = manufacturer_packer_fixture(organization.id, site_id: site.id)
    mobile_owner = {:mobile_user, mobile}
    {:ok, :created, mobile_box} = PalletPacking.open_pallet(organization.id, mobile_owner)

    assert {:error, :not_found} =
             PalletPacking.get_pallet_box(organization.id, mobile_box.id, owner)

    assert {:error, :not_found} =
             PalletPacking.get_pallet_box(organization.id, first.id, mobile_owner)

    assert user.id == box!(first).user_id
  end

  test "claim locks the destination, repeats safely, and release clears it", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    assert {:ok, :created, scan} =
             PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    assert scan.sscc == shipper.code
    assert scan.count == shipper.count_of_trade_items

    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert loaded.to_gln == shipper.to_gln
    assert Enum.map(loaded.shippers, & &1.sscc) == [shipper.code]

    assert {:ok, :repeat, _scan} =
             PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert length(loaded.shippers) == 1

    assert :ok = PalletPacking.release_shipper(organization.id, box.id, shipper.code, owner)

    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert loaded.to_gln == shipper.to_gln
    assert loaded.shippers == []
  end

  test "rejects a second destination and a shipper claimed by another draft", %{
    organization: organization,
    owner: owner,
    other_owner: other_owner
  } do
    first = local_shipper(organization.id)
    second = local_shipper(organization.id, to_gln: Gln.generate!())
    third = local_shipper(organization.id)

    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, first.code, owner)

    assert {:error, :different_destination} =
             PalletPacking.claim_shipper(organization.id, box.id, second.code, owner)

    {:ok, :created, other_box} = PalletPacking.open_pallet(organization.id, other_owner)

    assert {:error, :already_claimed} =
             PalletPacking.claim_shipper(organization.id, other_box.id, first.code, other_owner)

    assert {:ok, :created, _scan} =
             PalletPacking.claim_shipper(organization.id, other_box.id, third.code, other_owner)
  end

  test "the pick list follows this draft's eligibility", %{
    organization: organization,
    owner: owner,
    other_owner: other_owner
  } do
    picked = local_shipper(organization.id)
    available = local_shipper(organization.id)
    claimed_elsewhere = local_shipper(organization.id)
    other_destination = local_shipper(organization.id, to_gln: Gln.generate!())

    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, picked.code, owner)

    {:ok, :created, other_box} = PalletPacking.open_pallet(organization.id, other_owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(
        organization.id,
        other_box.id,
        claimed_elsewhere.code,
        other_owner
      )

    eligible =
      organization.id
      |> PalletPacking.list_eligible_shippers(box!(box))
      |> Enum.map(& &1.id)
      |> Enum.sort()

    assert eligible == [available.id]
    refute picked.id in eligible
    refute other_destination.id in eligible
    refute claimed_elsewhere.id in eligible
  end

  test "suggests a PO only when every shipper shares one", %{
    organization: organization,
    owner: owner
  } do
    first = local_shipper(organization.id)
    second = local_shipper(organization.id)
    mixed = local_shipper(organization.id, order_number: "PO-OTHER")

    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _one} =
      PalletPacking.claim_shipper(organization.id, box.id, first.code, owner)

    {:ok, :created, _two} =
      PalletPacking.claim_shipper(organization.id, box.id, second.code, owner)

    assert PalletPacking.suggested_po(box!(box)) == "PO-24109"

    {:ok, :created, _three} =
      PalletPacking.claim_shipper(organization.id, box.id, mixed.code, owner)

    assert PalletPacking.suggested_po(box!(box)) == nil
  end

  test "save requires a key but not a PO", %{organization: organization, owner: owner} do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    assert {:error, :bad_request} =
             PalletPacking.save_pallet(organization.id, box.id, "", "PO-1", owner)

    assert {:ok, %{status: "saved"}} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "  ",
               owner
             )
  end

  test "save rejects an empty draft", %{organization: organization, owner: owner} do
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    assert {:error, :empty_pallet} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-1",
               owner
             )
  end

  test "save mints once, is idempotent, and persists the pallet", %{
    organization: organization,
    owner: owner
  } do
    first = local_shipper(organization.id, batch: "LOTA")
    second = local_shipper(organization.id, batch: "LOTB")

    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _one} =
      PalletPacking.claim_shipper(organization.id, box.id, first.code, owner)

    {:ok, :created, _two} =
      PalletPacking.claim_shipper(organization.id, box.id, second.code, owner)

    requests_before = length(MemberApiStub.pallet_requests())
    events_before = length(Outbox.list_events(organization.id))
    key = Ecto.UUID.generate()

    assert {:ok, saved} =
             PalletPacking.save_pallet(organization.id, box.id, key, "PO-PALLET", owner)

    assert saved.status == "saved"
    assert String.match?(saved.sscc, ~r/^\d{18}$/)
    assert saved.order_number == "PO-PALLET"
    assert length(MemberApiStub.pallet_requests()) == requests_before + 1

    pallet =
      organization.id
      |> Manufacturing.list_pallets()
      |> Enum.find(&(&1.code == saved.sscc))

    assert pallet.status == "completed"
    assert pallet.order_number == "PO-PALLET"
    assert pallet.trackiq_status == "pending"

    assert pallet.shipper_ssccs |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.sort([first.id, second.id])

    events = Outbox.list_events(organization.id)
    assert length(events) == events_before + 1
    assert Enum.any?(events, &(&1.event_type == "pallet_packing" and &1.source_id == pallet.id))

    {:ok, again} = PalletPacking.save_pallet(organization.id, box.id, key, "PO-PALLET", owner)
    assert again.sscc == saved.sscc
    assert length(MemberApiStub.pallet_requests()) == requests_before + 1

    {:ok, other_key} =
      PalletPacking.save_pallet(organization.id, box.id, Ecto.UUID.generate(), "PO-OTHER", owner)

    assert other_key.sscc == saved.sscc
    assert other_key.order_number == "PO-PALLET"
    assert length(MemberApiStub.pallet_requests()) == requests_before + 1
  end

  test "a different key on an unsaved draft is an idempotency conflict", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    draft = box!(box)

    draft
    |> PalletBox.changeset(%{idempotency_key: Ecto.UUID.generate()})
    |> Repo.update!()

    assert {:error, :idempotency_conflict} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-PALLET",
               owner
             )
  end

  test "a different key on an empty draft with a saved key is a conflict", %{
    organization: organization,
    owner: owner
  } do
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    draft = box!(box)

    draft
    |> PalletBox.changeset(%{idempotency_key: Ecto.UUID.generate()})
    |> Repo.update!()

    assert {:error, :idempotency_conflict} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-PALLET",
               owner
             )
  end

  test "a GS1 failure leaves the draft and claims intact", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    requests_before = length(MemberApiStub.pallet_requests())
    MemberApiStub.fail_next(:unavailable)

    assert {:error, :unavailable} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-PALLET",
               owner
             )

    assert length(MemberApiStub.pallet_requests()) == requests_before + 1

    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert loaded.status == "draft"
    assert Enum.map(loaded.shippers, & &1.sscc) == [shipper.code]
    assert is_nil(box!(loaded).idempotency_key)
  end

  test "a shipper that becomes ineligible fails save", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    {1, _} =
      from(s in ShipperSscc, where: s.id == ^shipper.id and s.organization_id == ^organization.id)
      |> Repo.update_all(set: [status: "in_transit"])

    assert {:error, :shipper_in_transit} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-PALLET",
               owner
             )

    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert loaded.status == "draft"
    assert length(loaded.shippers) == 1
  end

  test "claim and save reject a shipper packed at another site", %{
    organization: organization,
    owner: owner
  } do
    elsewhere = local_shipper(organization.id, from_gln: Gln.generate!())
    local = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    assert {:error, :different_origin} =
             PalletPacking.claim_shipper(organization.id, box.id, elsewhere.code, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, local.code, owner)

    local |> Ecto.Changeset.change(from_gln: elsewhere.from_gln) |> Repo.update!()

    assert {:error, :different_origin} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-1",
               owner
             )

    assert Manufacturing.list_pallets(organization.id) == []
  end

  test "a web draft keeps a chosen destination until the pallet is cleared", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)
    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)

    assert {:error, :no_shippers_for_destination} =
             PalletPacking.set_destination(organization.id, box.id, Gln.generate!(), owner)

    assert :ok = PalletPacking.set_destination(organization.id, box.id, shipper.to_gln, owner)

    {:ok, :created, _scan} =
      PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    assert {:error, :destination_locked} =
             PalletPacking.set_destination(organization.id, box.id, shipper.to_gln, owner)

    assert :ok = PalletPacking.release_shipper(organization.id, box.id, shipper.code, owner)
    {:ok, loaded} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert loaded.to_gln == shipper.to_gln

    assert :ok = PalletPacking.clear_pallet(organization.id, box.id, owner)
    {:ok, cleared} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert cleared.to_gln == nil
    assert cleared.shippers == []
  end

  test "choosing a destination links the pallet draft to the saved customer", %{
    organization: organization,
    owner: owner
  } do
    shipper = local_shipper(organization.id)

    {:ok, customer} =
      Customers.create_customer(organization.id, %{
        "name" => "Lake Region Chemists",
        "gln" => shipper.to_gln,
        "customer_type" => "pharmacy"
      })

    {:ok, :created, box} = PalletPacking.open_pallet(organization.id, owner)
    assert :ok = PalletPacking.set_destination(organization.id, box.id, shipper.to_gln, owner)

    saved_box = box!(box)
    assert saved_box.customer_id == customer.id

    {:ok, payload} = PalletPacking.get_pallet_box(organization.id, box.id, owner)
    assert payload.customer_id == customer.id
    assert payload.customer_name == customer.name

    assert {:ok, :created, _scan} =
             PalletPacking.claim_shipper(organization.id, box.id, shipper.code, owner)

    assert {:ok, completed} =
             PalletPacking.save_pallet(
               organization.id,
               box.id,
               Ecto.UUID.generate(),
               "PO-CUSTOMER",
               owner
             )

    pallet = Repo.get_by!(ThamaniDawa.Manufacturing.Pallet, code: completed.sscc)
    assert pallet.customer_id == customer.id
  end

  test "pallet details refuse mixed origins", %{organization: organization} do
    shippers = [
      local_shipper(organization.id),
      local_shipper(organization.id, from_gln: Gln.generate!())
    ]

    assert {:error, :different_origin} =
             Manufacturing.pallet_context(organization.id, shippers, %{order_number: "PO-1"})
  end

  test "each site keeps its own draft", %{organization: organization, site: site, user: user} do
    other_site = manufacturing_site_fixture(organization.id)

    {mobile, _pin} = manufacturer_packer_fixture(organization.id, site_id: site.id)
    owner = {:mobile_user, mobile}
    {:ok, :created, first} = PalletPacking.open_pallet(organization.id, owner)

    mobile |> Ecto.Changeset.change(site_id: other_site.id) |> Repo.update!()

    assert {:error, :not_found} = PalletPacking.get_pallet_box(organization.id, first.id, owner)
    assert {:ok, :created, second} = PalletPacking.open_pallet(organization.id, owner)
    assert second.from_gln == other_site.gln

    user |> Ecto.Changeset.change(current_site_id: nil) |> Repo.update!()

    assert {:error, :manufacturing_site_required} =
             PalletPacking.open_pallet(organization.id, {:user, user})
  end

  test "a user cannot build at a manufacturing site they are not assigned to", %{
    organization: organization,
    user: user
  } do
    unassigned = manufacturing_site_fixture(organization.id)
    user |> Ecto.Changeset.change(current_site_id: unassigned.id) |> Repo.update!()

    assert {:error, :manufacturing_site_required} =
             PalletPacking.open_pallet(organization.id, {:user, user})
  end

  describe "build_pallet/5 and list_batch_pallet_candidates/4" do
    test "lists a batch's free shippers and builds a pallet in one step", %{
      organization: organization,
      user: user,
      owner: owner
    } do
      shipper = local_shipper(organization.id, batch: "BUILDLOT")
      scope = ThamaniDawa.Authorization.scope_for_user(user)

      assert [%{shippers: [listed]}] =
               PalletPacking.list_batch_pallet_candidates(
                 organization.id,
                 owner,
                 shipper.gtin,
                 "BUILDLOT"
               )

      assert listed.id == shipper.id

      assert {:ok, saved} =
               PalletPacking.build_pallet(scope, organization.id, owner, [shipper.id], "PO-9")

      assert String.match?(saved.sscc, ~r/^\d{18}$/)
      assert Repo.get!(ShipperSscc, shipper.id).manufacturer_pallet_id
      assert PalletPacking.list_drafts(organization.id, owner) == []

      assert [] =
               PalletPacking.list_batch_pallet_candidates(
                 organization.id,
                 owner,
                 shipper.gtin,
                 "BUILDLOT"
               )
    end

    test "rejects an empty selection", %{organization: organization, user: user, owner: owner} do
      scope = ThamaniDawa.Authorization.scope_for_user(user)

      assert {:error, :empty_pallet} =
               PalletPacking.build_pallet(scope, organization.id, owner, [], nil)
    end
  end

  defp local_shipper(organization_id, opts \\ []) do
    pallet_ready_shipper_fixture(
      organization_id,
      Keyword.put_new(opts, :from_gln, Process.get(:origin_gln))
    )
  end

  defp box!(payload), do: Repo.get!(PalletBox, payload.id)
end
