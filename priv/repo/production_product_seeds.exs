import Ecto.Query, warn: false

alias ThamaniDawa.Manufacturing
alias ThamaniDawa.Manufacturing.Product
alias ThamaniDawa.Organizations.Organization
alias ThamaniDawa.Repo

organization_name =
  System.get_env("SEED_MANUFACTURER_ORGANIZATION", "Test GS1 company Ltd")
  |> String.trim()

organization =
  Repo.one!(
    from organization in Organization,
      where: fragment("lower(?)", organization.name) == ^String.downcase(organization_name)
  )

products = [
  %{
    gtin: "6161101493062",
    name: "Nelgra-100 (Sildenafil 100mg Tablets) 1 x 4",
    description:
      "Sildenafil 100mg tablets, 1 x 4 tablets, POM. Kenya reg. H2009/20875/730, Zambia reg. 283/073",
    brand_owner: "Universal Corporation Ltd",
    brand_owner_address: "Club Road, Plot No. 13777, P.O. Box 1748-00902, Kikuyu, Kenya",
    status: "active"
  }
]

for attrs <- products do
  case Repo.get_by(Product, organization_id: organization.id, gtin: attrs.gtin) do
    nil ->
      {:ok, product} = Manufacturing.create_product(organization.id, attrs)
      IO.puts("Created #{product.name} (#{product.gtin}) in #{organization.name}")

    %Product{} = product ->
      {:ok, product} = Manufacturing.update_product(product, attrs)
      IO.puts("Updated #{product.name} (#{product.gtin}) in #{organization.name}")
  end
end
