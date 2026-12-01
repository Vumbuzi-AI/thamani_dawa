defmodule ThamaniDawa.PatientVisitsTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.PatientVisits

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.PatientVisitsFixtures
  import ThamaniDawa.PatientsFixtures
  import ThamaniDawa.SitesFixtures

  setup do
    organization = organization_fixture()
    site = site_fixture(%{organization_id: organization.id})
    other_site = site_fixture(%{organization_id: organization.id})
    user = staff_fixture(%{organization_id: organization.id})

    patient =
      patient_fixture(%{
        organization_id: organization.id,
        full_name: "Alice Smith",
        phone: "0711111111"
      })

    other_patient = patient_fixture(%{organization_id: organization.id, full_name: "Bob Jones"})

    pharmacy =
      patient_visit_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        user_id: user.id,
        patient_id: patient.id,
        visit_type: :pharmacy
      })

    lab =
      patient_visit_fixture(%{
        organization_id: organization.id,
        site_id: other_site.id,
        user_id: user.id,
        patient_id: other_patient.id,
        visit_type: :lab
      })

    %{
      organization: organization,
      site: site,
      other_site: other_site,
      user: user,
      patient: patient,
      pharmacy: pharmacy,
      lab: lab
    }
  end

  describe "list_patient_visits/1" do
    test "returns only visits in the given organization" do
      organization = organization_fixture()
      other_organization = organization_fixture()
      visit = patient_visit_fixture(%{organization_id: organization.id})
      patient_visit_fixture(%{organization_id: other_organization.id})

      assert [%{id: id}] = PatientVisits.list_patient_visits(organization.id)
      assert id == visit.id
    end
  end

  describe "list_patient_visits_paginated/3" do
    test "populates display fields from the joined rows", ctx do
      page = PatientVisits.list_patient_visits_paginated(ctx.organization.id)

      by_id = Map.new(page.entries, &{&1.id, &1})

      assert %{patient_name: "Alice Smith", patient_phone: "0711111111"} = by_id[ctx.pharmacy.id]
      assert by_id[ctx.pharmacy.id].site_name == ctx.site.name
      assert by_id[ctx.pharmacy.id].user_name == ctx.user.name
    end

    test "filters by visit type", ctx do
      page = PatientVisits.list_patient_visits_paginated(ctx.organization.id, 1, visit_type: :lab)

      assert Enum.map(page.entries, & &1.id) == [ctx.lab.id]
    end

    test "filters by site", ctx do
      page =
        PatientVisits.list_patient_visits_paginated(ctx.organization.id, 1, site_id: ctx.site.id)

      assert Enum.map(page.entries, & &1.id) == [ctx.pharmacy.id]
    end

    test "searches by patient name and phone, ignoring a blank search", ctx do
      by_name =
        PatientVisits.list_patient_visits_paginated(ctx.organization.id, 1, search: "Alice")

      by_phone =
        PatientVisits.list_patient_visits_paginated(ctx.organization.id, 1, search: "0711111111")

      blank = PatientVisits.list_patient_visits_paginated(ctx.organization.id, 1, search: "   ")

      assert Enum.map(by_name.entries, & &1.id) == [ctx.pharmacy.id]
      assert Enum.map(by_phone.entries, & &1.id) == [ctx.pharmacy.id]
      assert length(blank.entries) == 2
    end

    test "does not leak visits from another organization", ctx do
      other_organization = organization_fixture()
      patient_visit_fixture(%{organization_id: other_organization.id})

      page = PatientVisits.list_patient_visits_paginated(ctx.organization.id)

      assert length(page.entries) == 2
    end
  end

  describe "get_patient_visit!/2" do
    test "returns the visit scoped to the organization" do
      organization = organization_fixture()
      visit = patient_visit_fixture(%{organization_id: organization.id})

      assert PatientVisits.get_patient_visit!(organization.id, visit.id).id == visit.id
    end

    test "raises when the visit belongs to another organization" do
      organization = organization_fixture()
      other_organization = organization_fixture()
      visit = patient_visit_fixture(%{organization_id: other_organization.id})

      assert_raise Ecto.NoResultsError, fn ->
        PatientVisits.get_patient_visit!(organization.id, visit.id)
      end
    end
  end

  describe "list_patient_visits_for_patient/2" do
    test "returns the patient's visits across sites with display fields", ctx do
      other_site = site_fixture(%{organization_id: ctx.organization.id})

      visit =
        patient_visit_fixture(%{
          organization_id: ctx.organization.id,
          patient_id: ctx.patient.id,
          site_id: other_site.id
        })

      visits = PatientVisits.list_patient_visits_for_patient(ctx.organization.id, ctx.patient.id)
      by_id = Map.new(visits, &{&1.id, &1})

      assert Enum.sort(Map.keys(by_id)) == Enum.sort([visit.id, ctx.pharmacy.id])
      assert by_id[visit.id].site_name == other_site.name
      assert is_binary(by_id[visit.id].user_name)
    end

    test "does not include another organization's patient", ctx do
      other_organization = organization_fixture()
      patient = patient_fixture(%{organization_id: other_organization.id})
      patient_visit_fixture(%{organization_id: other_organization.id, patient_id: patient.id})

      assert PatientVisits.list_patient_visits_for_patient(ctx.organization.id, patient.id) == []
    end
  end

  describe "create_patient_visit/2" do
    test "creates a visit for an existing patient" do
      organization = organization_fixture()
      attrs = patient_visit_attributes(organization.id)

      assert {:ok, visit} = PatientVisits.create_patient_visit(organization.id, attrs)
      assert visit.organization_id == organization.id
      assert visit.visit_type == :pharmacy
    end

    test "rejects a visit without a patient" do
      organization = organization_fixture()
      attrs = Map.delete(patient_visit_attributes(organization.id), :patient_id)

      assert {:error, changeset} = PatientVisits.create_patient_visit(organization.id, attrs)
      assert %{patient_id: ["can't be blank"]} = errors_on(changeset)
    end
  end

  describe "create_patient_visit_without_patient/2" do
    test "creates a walk-in visit with no patient" do
      organization = organization_fixture()
      attrs = Map.delete(patient_visit_attributes(organization.id), :patient_id)

      assert {:ok, visit} =
               PatientVisits.create_patient_visit_without_patient(organization.id, attrs)

      assert is_nil(visit.patient_id)
    end

    test "still requires a site" do
      organization = organization_fixture()
      attrs = Map.delete(patient_visit_attributes(organization.id), :site_id)

      assert {:error, changeset} =
               PatientVisits.create_patient_visit_without_patient(organization.id, attrs)

      assert %{site_id: ["can't be blank"]} = errors_on(changeset)
    end
  end

  describe "create_patient_visit_with_new_patient/3" do
    test "creates the patient and visit together" do
      organization = organization_fixture()

      patient_attrs =
        valid_patient_attributes(%{gsrn: System.unique_integer([:positive]) + 5_000_000})

      assert {:ok, visit} =
               PatientVisits.create_patient_visit_with_new_patient(
                 organization.id,
                 patient_attrs,
                 Map.delete(patient_visit_attributes(organization.id), :patient_id)
               )

      assert visit.organization_id == organization.id
      assert visit.patient_id
    end

    test "rolls back when the patient is invalid" do
      organization = organization_fixture()
      patient_attrs = valid_patient_attributes(%{full_name: nil})

      assert {:error, changeset} =
               PatientVisits.create_patient_visit_with_new_patient(
                 organization.id,
                 patient_attrs,
                 Map.delete(patient_visit_attributes(organization.id), :patient_id)
               )

      assert %{full_name: ["can't be blank"]} = errors_on(changeset)
      assert PatientVisits.list_patient_visits(organization.id) == []
    end

    test "rolls back the patient when the visit is invalid" do
      organization = organization_fixture()

      patient_attrs =
        valid_patient_attributes(%{gsrn: System.unique_integer([:positive]) + 5_000_000})

      visit_attrs = Map.delete(patient_visit_attributes(organization.id), :site_id)

      assert {:error, changeset} =
               PatientVisits.create_patient_visit_with_new_patient(
                 organization.id,
                 patient_attrs,
                 visit_attrs
               )

      assert %{site_id: ["can't be blank"]} = errors_on(changeset)
      assert PatientVisits.list_patient_visits(organization.id) == []
    end
  end

  defp patient_visit_attributes(organization_id) do
    valid_patient_visit_attributes(%{
      site_id: site_fixture(%{organization_id: organization_id}).id,
      user_id: staff_fixture(%{organization_id: organization_id}).id,
      patient_id: patient_fixture(%{organization_id: organization_id}).id
    })
  end
end
