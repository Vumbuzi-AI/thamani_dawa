defmodule ThamaniDawa.Distributor.MobileUserSiteTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileUser

  test "distributor accounts cannot be created without a home site" do
    organization = distributor_organization_fixture()

    assert {:error, changeset} =
             Distributor.create_mobile_user(organization.id, %{
               name: "Receiver",
               username: "receiver",
               email: "receiver@example.com",
               capabilities: Catalog.default_mobile_capabilities(:distributor)
             })

    assert "can't be blank" in errors_on(changeset).site_id
  end

  test "a distributor account's home site cannot be cleared" do
    organization = distributor_organization_fixture()

    user =
      mobile_user_fixture(organization.id, %{
        "capabilities" => Catalog.default_mobile_capabilities(:distributor)
      })

    assert {:error, changeset} = Distributor.update_mobile_user(user, %{site_id: nil})
    assert "can't be blank" in errors_on(changeset).site_id
    assert Distributor.get_mobile_user!(organization.id, user.id).site_id == user.site_id
  end

  test "an existing distributor account without a site can be assigned one" do
    organization = distributor_organization_fixture()
    site = warehouse_fixture(organization.id)

    user =
      mobile_user_fixture(organization.id, %{
        "capabilities" => Catalog.default_mobile_capabilities(:distributor)
      })

    user =
      user
      |> Ecto.Changeset.change(site_id: nil)
      |> Repo.update!()

    assert {:ok, updated} = Distributor.update_mobile_user(user, %{site_id: site.id})
    assert updated.site_id == site.id
  end

  test "manufacturer-only accounts can still operate without a fixed home site" do
    changeset =
      Distributor.change_mobile_user(%MobileUser{}, %{
        name: "Manufacturer packer",
        username: "manufacturer.packer",
        email: "manufacturer@example.com",
        capabilities: Catalog.default_mobile_capabilities(:manufacturer)
      })

    assert changeset.valid?
  end
end
