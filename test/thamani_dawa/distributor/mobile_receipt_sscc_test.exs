defmodule ThamaniDawa.Distributor.MobileReceiptSsccTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Repo

  setup do
    distributor = distributor_organization_fixture()
    site = warehouse_fixture(distributor.id)
    other_site = warehouse_fixture(distributor.id)

    user =
      mobile_user_fixture(distributor.id, %{
        "site_id" => site.id,
        "capabilities" => [Catalog.key_string(:dist_receive)]
      })

    sscc = sscc("00000000000000001")
    other_sscc = sscc("00000000000000002")

    receipt =
      receipt_at(distributor.id, site.id, user.id, %{
        number: "GRN-SSCC",
        origin_gln: "6164005056890",
        origin_company: "Afya Sender",
        sscc: sscc
      })

    elsewhere =
      receipt_at(distributor.id, other_site.id, user.id, %{
        number: "GRN-OTHER",
        origin_gln: "6164005056753",
        origin_company: "Other Site",
        sscc: other_sscc
      })

    %{user: user, sscc: sscc, other_sscc: other_sscc, receipt: receipt, elsewhere: elsewhere}
  end

  test "a receiver can attach the site receipt that holds an SSCC", %{
    user: user,
    sscc: sscc,
    other_sscc: other_sscc,
    receipt: receipt
  } do
    auth = sign_in(user)

    found =
      auth.()
      |> get(~p"/api/v1/distributor/receiving/receipts/by-sscc?sscc=#{sscc}")
      |> json_response(200)
      |> Map.fetch!("data")

    assert found["id"] == receipt.id
    assert found["number"] == "GRN-SSCC"
    assert found["origin_gln"] == "6164005056890"
    assert found["origin_company"] == "Afya Sender"

    missing =
      auth.()
      |> get(~p"/api/v1/distributor/receiving/receipts/by-sscc?sscc=#{other_sscc}")
      |> json_response(404)

    assert missing["error"]["code"] == "not_found"
  end

  defp receipt_at(org_id, site_id, mobile_user_id, attrs) do
    receipt =
      %GoodsReceipt{}
      |> GoodsReceipt.changeset(%{
        number: attrs.number,
        posting_key: Ecto.UUID.generate(),
        received_at: DateTime.utc_now(:second),
        received_by_mobile_user_id: mobile_user_id
      })
      |> Ecto.Changeset.put_change(:organization_id, org_id)
      |> Ecto.Changeset.put_change(:origin_gln, attrs.origin_gln)
      |> Ecto.Changeset.put_change(:origin_company, attrs.origin_company)
      |> Ecto.Changeset.put_change(:sscc, attrs.sscc)
      |> Repo.insert!()

    %StockSerial{}
    |> Ecto.Changeset.change(%{
      organization_id: org_id,
      site_id: site_id,
      goods_receipt_id: receipt.id,
      gtin: "00012345678905",
      serial: "SN#{receipt.id}",
      status: :in_stock
    })
    |> Repo.insert!()

    {:ok, _unit} =
      %LogisticUnit{}
      |> LogisticUnit.changeset(%{
        organization_id: org_id,
        site_id: site_id,
        goods_receipt_id: receipt.id,
        sscc: attrs.sscc,
        kind: :case,
        source: :inbound
      })
      |> Repo.insert()

    receipt
  end

  defp sscc(body) do
    digits = body |> String.pad_leading(17, "0") |> String.slice(-17, 17)
    digits <> Integer.to_string(Sscc.mod10_check_digit(digits))
  end

  defp sign_in(user) do
    user = user |> MobileUser.pin_changeset("4321") |> Repo.update!()

    login =
      build_conn()
      |> put_req_header("x-device-id", "receipt-sscc-device")
      |> post(~p"/api/v1/distributor/login", %{
        "username" => user.username,
        "pin" => "4321"
      })

    token = json_response(login, 200)["access_token"]

    fn ->
      build_conn()
      |> put_req_header("x-device-id", "receipt-sscc-device")
      |> put_req_header("authorization", "Bearer " <> token)
    end
  end
end
