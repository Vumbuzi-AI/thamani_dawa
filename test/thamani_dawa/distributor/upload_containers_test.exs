defmodule ThamaniDawa.Distributor.UploadContainersTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor.UploadContainers

  @parties %{
    "from_gln" => "0614141000784",
    "from_company_name" => "Origin Ltd",
    "from_address" => "Nairobi",
    "from_po_box" => "P.O. Box 1",
    "to_gln" => "0614141000456",
    "to_company_name" => "Destination Ltd",
    "to_address" => "Mombasa",
    "to_po_box" => "P.O. Box 2"
  }

  setup do
    %{org: distributor_organization_fixture()}
  end

  test "a pallet's shippers inherit its parties and SSCCs are unique per organization", %{
    org: org
  } do
    assert {:ok, pallet} =
             UploadContainers.create_pallet(
               org.id,
               Map.put(@parties, "sscc", "061600000000000029")
             )

    assert {:ok, shipper} =
             UploadContainers.create_shipper(org.id, pallet, %{"sscc" => "061600000000000012"})

    assert shipper.pallet_id == pallet.id
    assert shipper.from_gln == nil

    assert {:error, changeset} =
             UploadContainers.create_shipper(
               org.id,
               nil,
               Map.put(@parties, "sscc", "061600000000000029")
             )

    assert "has already been added" in errors_on(changeset).sscc

    assert %{pallets: [%{shippers: [_]}], loose_shippers: []} = UploadContainers.list(org.id)
  end

  test "loose shippers require parties and a valid SSCC", %{org: org} do
    assert {:error, changeset} = UploadContainers.create_shipper(org.id, nil, %{"sscc" => "123"})
    errors = errors_on(changeset)
    assert errors.sscc != []
    assert errors.from_gln != []
  end

  test "uploads a shipper, then only what was added afterwards", %{org: org} do
    {:ok, shipper} =
      UploadContainers.create_shipper(
        org.id,
        nil,
        Map.put(@parties, "sscc", "061600000000000012")
      )

    shipper = UploadContainers.get_shipper!(org.id, shipper.id)

    {:ok, line} =
      UploadContainers.add_line(shipper, %{
        "gtin" => "06160000000000",
        "batch" => "B-1",
        "production_date" => "2026-01-01",
        "expiry_date" => "2028-01-01"
      })

    assert {:error, _} = UploadContainers.add_serials(line, "bad serial with $")
    assert {:ok, line} = UploadContainers.add_serials(line, "S1, S2\nS2")
    assert line.serials == ["S1", "S2"]

    shipper = UploadContainers.get_shipper!(org.id, shipper.id)
    refute UploadContainers.fully_uploaded?(shipper)

    assert {:ok, shipper} = UploadContainers.upload_shipper(shipper)
    assert shipper.uploaded_at
    assert UploadContainers.fully_uploaded?(shipper)
    assert [%{uploaded_serials: ["S1", "S2"]}] = shipper.lines
    assert {:error, _} = UploadContainers.delete_shipper(shipper)

    [line] = shipper.lines
    {:ok, _} = UploadContainers.add_serials(line, "S3")
    shipper = UploadContainers.get_shipper!(org.id, shipper.id)
    refute UploadContainers.fully_uploaded?(shipper)

    assert {:ok, shipper} = UploadContainers.upload_shipper(shipper)
    assert [%{uploaded_serials: ["S1", "S2", "S3"]}] = shipper.lines
  end
end
