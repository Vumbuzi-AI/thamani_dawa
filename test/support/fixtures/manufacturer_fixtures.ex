defmodule ThamaniDawa.ManufacturerFixtures do
  @moduledoc """
  Test helpers for the manufacturer portal: manufacturer organizations and
  users, manufacturing sites, and manufactured products/batches.
  """

  alias Ecto.UUID
  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.DistributorFixtures
  alias ThamaniDawa.Gln
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.PalletPacking
  alias ThamaniDawa.Manufacturing.PalletSite
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites

  @destination_gln "6164003000024"

  @doc "Creates an organization operating as a manufacturer, with a GS1 Company Prefix."
  def manufacturer_organization_fixture(attrs \\ %{}) do
    org =
      attrs
      |> Enum.into(%{operating_models: [:manufacturer]})
      |> OrganizationsFixtures.organization_fixture()

    {:ok, _prefix} = Organizations.add_gs1_prefix(org, %{prefix: "0614141"})

    org
  end

  @doc "Creates an active manufacturer-role user in a manufacturer organization."
  def manufacturer_user_fixture(attrs \\ %{}) do
    {organization_id, attrs} =
      Map.pop_lazy(attrs, :organization_id, fn -> manufacturer_organization_fixture().id end)

    {site_id, attrs} =
      Map.pop_lazy(attrs, :site_id, fn -> manufacturing_site_fixture(organization_id).id end)

    attrs
    |> Map.put(:organization_id, organization_id)
    |> Map.put(:site_id, site_id)
    |> Map.put(:role, :manufacturer)
    |> AccountsFixtures.staff_fixture()
  end

  def manufacturing_site_fixture(organization_id, attrs \\ %{}) do
    {:ok, site} =
      attrs
      |> Enum.into(%{
        name: "Plant #{System.unique_integer([:positive])}",
        activities: [:manufacturing],
        address: "#{System.unique_integer([:positive])} Industrial Area",
        gln: Gln.generate!(),
        is_active: true
      })
      |> then(&Sites.create_site(organization_id, &1))

    site
  end

  def manufacturer_product_fixture(organization_id, attrs \\ %{}) do
    n = rem(System.unique_integer([:positive]), 100_000)
    serial = String.pad_leading(Integer.to_string(n), 5, "0")

    body = "00614141" <> serial
    gtin = body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))

    {:ok, product} =
      attrs
      |> Enum.into(%{
        gtin: gtin,
        name: "Paracetamol 500mg",
        description: "Pain relief tablets"
      })
      |> then(&Manufacturing.create_product(organization_id, &1))

    product
  end

  @doc """
  A PIN packer on a manufacturing site. Returns `{mobile_user, pin}`.
  """
  def manufacturer_packer_fixture(organization_id, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{})
    pin = Map.get(attrs, :pin, "2411")
    site_id = Map.get(attrs, :site_id) || manufacturing_site_fixture(organization_id).id

    mobile_user =
      organization_id
      |> DistributorFixtures.mobile_user_fixture(
        attrs
        |> Map.drop([:pin, :site_id])
        |> Map.put("site_id", site_id)
      )
      |> MobileUser.pin_changeset(pin)
      |> Repo.update!()

    {Repo.preload(mobile_user, [:organization, :site]), pin}
  end

  def manufacturer_batch_fixture(organization_id, product_id, attrs \\ %{}) do
    {:ok, batch} =
      attrs
      |> Enum.into(%{
        batch_no: "B#{System.unique_integer([:positive])}",
        production_date: Date.utc_today(),
        expiry_date: Date.add(Date.utc_today(), 365)
      })
      |> then(&Manufacturing.create_batch(organization_id, product_id, &1))

    batch
  end

  @doc """
  A manually created shipper with a valid SSCC and batch details, suitable
  for GS1 pallet minting and shipper-to-pallet aggregation tests.
  """
  def pallet_ready_shipper_fixture(organization_id, opts \\ []) do
    product = manufacturer_product_fixture(organization_id)

    batch =
      manufacturer_batch_fixture(organization_id, product.id, %{
        batch_no: Keyword.get(opts, :batch, "LOT-A")
      })

    serial = Integer.to_string(System.unique_integer([:positive]))
    serial = String.pad_leading(serial, 9, "0")
    body = "06160000" <> serial

    code =
      Keyword.get(
        opts,
        :code,
        body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))
      )

    status = Keyword.get(opts, :status, "completed")
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    lifecycle =
      if status == "completed" do
        %{
          "assigned_at" => now,
          "label_prepared_at" => now,
          "verified_at" => now,
          "completed_at" => now,
          "trackiq_status" => "accepted"
        }
      else
        %{}
      end

    {:ok, shipper} =
      manufacturer_shipper_fixture(
        organization_id,
        Keyword.get(opts, :pallet),
        Map.merge(
          %{
            "code" => code,
            "gtin" => product.gtin,
            "batch" => batch.batch_no,
            "production_date" => Date.to_iso8601(batch.production_date),
            "expiry_date" => Date.to_iso8601(batch.expiry_date),
            "count_of_trade_items" => Keyword.get(opts, :count, 4),
            "from_gln" => Keyword.get(opts, :from_gln, Gln.generate!()),
            "from_company_name" => "Factory",
            "from_address" => "12 Industrial Road, Nairobi",
            "to_gln" => Keyword.get(opts, :to_gln, @destination_gln),
            "to_company_name" => "Warehouse",
            "to_address" => "8 Port Road, Mombasa",
            "order_number" => Keyword.get(opts, :order_number, "PO-24109"),
            "status" => status
          },
          lifecycle
        )
      )

    shipper
  end

  @doc "Rewrites a shipper's origin so it can be palletised at the given site."
  def move_shipper_to_site(shipper, site) do
    shipper
    |> Ecto.Changeset.change(from_gln: site.gln)
    |> Repo.update!()
  end

  @doc "Creates and saves a pallet draft containing the given shippers for a web user."
  def manufacturer_shipper_fixture(organization_id, pallet, attrs) do
    attrs =
      if pallet do
        Map.merge(attrs, %{
          "from_gln" => pallet.from_gln,
          "from_company_name" => pallet.from_company_name,
          "from_address" => pallet.from_address,
          "to_gln" => pallet.to_gln,
          "to_company_name" => pallet.to_company_name,
          "to_address" => pallet.to_address
        })
      else
        attrs
      end

    %ThamaniDawa.Manufacturing.ShipperSscc{
      organization_id: organization_id,
      manufacturer_pallet_id: pallet && pallet.id
    }
    |> ThamaniDawa.Manufacturing.ShipperSscc.changeset(attrs)
    |> ThamaniDawa.Repo.insert()
  end

  def manufacturer_pallet_fixture(organization_id, attrs) do
    %ThamaniDawa.Manufacturing.Pallet{organization_id: organization_id}
    |> ThamaniDawa.Manufacturing.Pallet.changeset(attrs)
    |> ThamaniDawa.Repo.insert()
  end

  def pallet_from_shippers_fixture(organization_id, user, shippers, po \\ "PO-24109") do
    owner = {:user, user}
    {:ok, site} = PalletSite.resolve(organization_id, owner)
    shippers = Enum.map(shippers, &move_shipper_to_site(&1, site))
    {:ok, :created, box} = PalletPacking.open_pallet(organization_id, owner)

    Enum.each(shippers, fn shipper ->
      {:ok, :created, _scan} =
        PalletPacking.claim_shipper(organization_id, box.id, shipper.code, owner)
    end)

    {:ok, saved} =
      PalletPacking.save_pallet(
        organization_id,
        box.id,
        UUID.generate(),
        po,
        owner
      )

    organization_id
    |> Manufacturing.list_pallets()
    |> Enum.find(&(&1.code == saved.sscc))
  end
end
