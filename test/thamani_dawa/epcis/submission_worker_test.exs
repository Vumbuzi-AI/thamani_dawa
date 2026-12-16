defmodule ThamaniDawa.Epcis.SubmissionWorkerTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.DistributorFixtures
  alias ThamaniDawa.Epcis.Client
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.SubmissionWorker
  alias ThamaniDawa.EpcisClientStub
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  setup do
    original = Application.get_env(:thamani_dawa, Client, [])

    Application.put_env(
      :thamani_dawa,
      Client,
      Keyword.merge(original,
        enabled: true,
        base_url: "https://hub.test",
        api_key: "test-key",
        client: EpcisClientStub
      )
    )

    on_exit(fn -> Application.put_env(:thamani_dawa, Client, original) end)

    {:ok, organization} =
      DistributorFixtures.distributor_organization_fixture()
      |> Organizations.update_epcis_submission_mode("automatic")

    {:ok, organization} = Organizations.set_epcis_api_key(organization, "distributor", "org-key")

    EpcisClientStub.expect([])
    %{organization: organization}
  end

  defp enqueue(organization, overrides \\ %{}) do
    Outbox.enqueue(
      Map.merge(
        %{
          organization_id: organization.id,
          event_type: "receiving",
          participant_tier: "distributor",
          payload: %{"eventID" => "urn:uuid:#{Ecto.UUID.generate()}"},
          occurred_at: DateTime.utc_now() |> DateTime.truncate(:second)
        },
        overrides
      )
    )
  end

  defp perform(organization) do
    SubmissionWorker.perform(%Oban.Job{args: %{"organization_id" => organization.id}})
  end

  defp forced_perform(organization) do
    SubmissionWorker.perform(%Oban.Job{
      args: %{"organization_id" => organization.id, "forced" => true}
    })
  end

  defp batch_perform(organization, batch_id) do
    SubmissionWorker.perform(%Oban.Job{
      args: %{
        "organization_id" => organization.id,
        "batch_id" => batch_id,
        "forced" => true
      }
    })
  end

  defp manufacturer_enqueue(organization, overrides) do
    enqueue(
      organization,
      Map.merge(
        %{
          participant_tier: "manufacturer",
          payload: %{"eventID" => "urn:uuid:#{Ecto.UUID.generate()}"}
        },
        overrides
      )
    )
  end

  defp batch_fixture(organization, batch_no) do
    product = manufacturer_product_fixture(organization.id)
    manufacturer_batch_fixture(organization.id, product.id, %{batch_no: batch_no})
  end

  defp with_manufacturer_key(organization) do
    {:ok, updated} = Organizations.set_epcis_api_key(organization, "manufacturer", "mfg-key")
    updated
  end

  defp submitted_event_ids do
    EpcisClientStub.submitted_documents()
    |> Enum.map(&hd(&1["epcisBody"]["eventList"])["eventID"])
  end

  defp shipper_with_batch(organization, batch_no) do
    shipper = pallet_ready_shipper_fixture(organization.id, batch: batch_no)
    batch = Repo.get_by!(Batch, organization_id: organization.id, batch_no: batch_no)
    product = Repo.get_by!(Product, organization_id: organization.id, gtin: shipper.gtin)

    Repo.insert!(%Serial{
      organization_id: organization.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id,
      manufacturer_shipper_sscc_id: shipper.id,
      serial: "SERIAL-#{batch_no}",
      commissioned_at: DateTime.utc_now(:second)
    })

    {shipper, batch}
  end

  defp shipment_for_shippers(organization, shippers, reference) do
    shipment =
      Repo.insert!(%Shipment{
        organization_id: organization.id,
        reference: reference,
        order_number: "PO-#{reference}",
        origin_gln: "0614141000012",
        origin_company: "Manufacturer",
        destination_gln: "0614141000111",
        destination_company: "Distributor"
      })

    Enum.each(shippers, fn shipper ->
      Repo.insert!(%ShipmentItem{
        manufacturer_shipment_id: shipment.id,
        manufacturer_shipper_sscc_id: shipper.id
      })
    end)

    shipment
  end

  defp pallet_for_shippers(organization, shippers) do
    pallet =
      Repo.insert!(%Pallet{
        organization_id: organization.id,
        code: "006141411234567#{System.unique_integer([:positive])}",
        status: "completed"
      })

    Enum.each(shippers, fn shipper ->
      shipper |> Ecto.Changeset.change(manufacturer_pallet_id: pallet.id) |> Repo.update!()
    end)

    pallet
  end

  test "drains pending events in occurred_at order and marks them accepted", %{
    organization: organization
  } do
    base = DateTime.utc_now() |> DateTime.truncate(:second)
    second = enqueue(organization, %{occurred_at: DateTime.add(base, 10)})
    first = enqueue(organization, %{occurred_at: base})

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(first).status == "accepted"
    assert Repo.reload!(second).status == "accepted"

    assert [first_doc, second_doc] = EpcisClientStub.submitted_documents()

    assert hd(first_doc["epcisBody"]["eventList"])["eventID"] ==
             first.payload["eventID"]

    assert hd(second_doc["epcisBody"]["eventList"])["eventID"] ==
             second.payload["eventID"]
  end

  test "a 201 with warnings is stored as warning status", %{organization: organization} do
    event = enqueue(organization)

    EpcisClientStub.expect([
      {:ok, 201, %{"warnings" => [%{"errorCode" => "RECEIVING_WITHOUT_SHIPPING"}]}}
    ])

    assert :ok = perform(organization)

    reloaded = Repo.reload!(event)
    assert reloaded.status == "warning"
    assert [%{"errorCode" => "RECEIVING_WITHOUT_SHIPPING"}] = reloaded.response["warnings"]
  end

  test "a 409 duplicate is treated as accepted", %{organization: organization} do
    event = enqueue(organization)
    EpcisClientStub.expect([{:ok, 409, %{"status" => "DUPLICATE"}}])

    assert :ok = perform(organization)
    assert Repo.reload!(event).status == "accepted"
    assert Repo.reload!(event).event_id == event.event_id
  end

  test "a 400 halts the queue behind the rejected event", %{organization: organization} do
    base = DateTime.utc_now() |> DateTime.truncate(:second)
    first = enqueue(organization, %{occurred_at: base})
    second = enqueue(organization, %{occurred_at: DateTime.add(base, 10)})

    EpcisClientStub.expect([{:ok, 400, %{"errorCode" => "MISSING_NEEDED_FIELDS"}}])

    assert :ok = perform(organization)

    assert Repo.reload!(first).status == "rejected"
    assert Repo.reload!(second).status == "pending"
    assert Outbox.halted?(organization.id, "distributor")

    assert :ok = perform(organization)
    assert length(EpcisClientStub.submitted_documents()) == 1
  end

  test "a 400 holds back only later events for the same goods", %{organization: organization} do
    base = DateTime.utc_now() |> DateTime.truncate(:second)
    sscc = "urn:epc:id:sscc:0616000.0000000001"

    bad =
      enqueue(organization, %{
        occurred_at: base,
        payload: %{"eventID" => "urn:uuid:#{Ecto.UUID.generate()}", "epcList" => [sscc]}
      })

    same_goods =
      enqueue(organization, %{
        event_type: "shipping",
        occurred_at: DateTime.add(base, 10),
        payload: %{"eventID" => "urn:uuid:#{Ecto.UUID.generate()}", "parentID" => sscc}
      })

    other_goods =
      enqueue(organization, %{
        occurred_at: DateTime.add(base, 20),
        payload: %{
          "eventID" => "urn:uuid:#{Ecto.UUID.generate()}",
          "epcList" => ["urn:epc:id:sscc:0616000.0000000002"]
        }
      })

    EpcisClientStub.expect([
      {:ok, 400, %{"errorCode" => "MISSING_NEEDED_FIELDS"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(bad).status == "rejected"
    assert Repo.reload!(same_goods).status == "pending"
    assert Repo.reload!(other_goods).status == "accepted"
    assert [%{id: bad_id}] = Outbox.holding_failures(Repo.reload!(same_goods))
    assert bad_id == bad.id
  end

  test "epcs/1 collects EPCs, parents and EPC classes from a payload" do
    payload = %{
      "parentID" => "urn:epc:id:sscc:1",
      "childEPCs" => ["urn:epc:id:sgtin:2"],
      "epcList" => ["urn:epc:id:sscc:3"],
      "childQuantityList" => [%{"epcClass" => "urn:epc:class:lgtin:4", "quantity" => 5}]
    }

    assert Outbox.epcs(payload) ==
             MapSet.new([
               "urn:epc:id:sscc:1",
               "urn:epc:id:sgtin:2",
               "urn:epc:id:sscc:3",
               "urn:epc:class:lgtin:4"
             ])
  end

  test "resubmitting a rejected event reuses its eventID and unblocks the queue", %{
    organization: organization
  } do
    event = enqueue(organization)
    EpcisClientStub.expect([{:ok, 400, %{"errorCode" => "MISSING_NEEDED_FIELDS"}}])
    assert :ok = perform(organization)

    rejected = Repo.reload!(event)
    assert rejected.status == "rejected"

    Outbox.resubmit(rejected)
    refute Outbox.halted?(organization.id, "distributor")

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])
    assert :ok = perform(organization)

    final = Repo.reload!(event)
    assert final.status == "accepted"
    assert final.event_id == event.event_id
  end

  test "discarding a rejected event drains the events behind it", %{
    organization: organization
  } do
    base = DateTime.utc_now() |> DateTime.truncate(:second)
    first = enqueue(organization, %{occurred_at: base})
    second = enqueue(organization, %{occurred_at: DateTime.add(base, 10)})

    EpcisClientStub.expect([{:ok, 400, %{"errorCode" => "MISSING_NEEDED_FIELDS"}}])
    assert :ok = perform(organization)
    assert Outbox.halted?(organization.id, "distributor")

    assert {:ok, _discarded} = Outbox.discard(Repo.reload!(first))
    refute Outbox.halted?(organization.id, "distributor")
    assert Repo.get(OutboxEvent, first.id) == nil

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])
    assert :ok = perform(organization)

    assert Repo.reload!(second).status == "accepted"
  end

  test "discard refuses dead events that may have reached the Hub", %{
    organization: organization
  } do
    event = enqueue(organization)
    dead = Repo.update!(Ecto.Changeset.change(event, status: "dead"))

    assert {:error, :not_discardable} = Outbox.discard(dead)
    assert Repo.reload!(event).status == "dead"
  end

  test "resubmitting a blocked event requeues it and clears the blocked reason", %{
    organization: organization
  } do
    event =
      Outbox.block(
        %{
          organization_id: organization.id,
          event_type: "receiving",
          participant_tier: "distributor",
          payload: %{"eventID" => "urn:uuid:#{Ecto.UUID.generate()}"},
          occurred_at: DateTime.utc_now() |> DateTime.truncate(:second)
        },
        "Missing partner GLN"
      )

    assert event.status == "blocked"
    assert event.blocked_reason == "Missing partner GLN"

    assert %{status: "pending", blocked_reason: nil} = Outbox.resubmit(event)

    reloaded = Repo.reload!(event)
    assert reloaded.status == "pending"
    assert reloaded.blocked_reason == nil
    assert reloaded.attempts == 0

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])
    assert :ok = perform(organization)

    final = Repo.reload!(event)
    assert final.status == "accepted"
    assert final.event_id == event.event_id
  end

  test "transient failures snooze and schedule a retry", %{organization: organization} do
    event = enqueue(organization)
    EpcisClientStub.expect([{:error, %RuntimeError{message: "timeout"}}])

    assert {:snooze, seconds} = perform(organization)
    assert seconds >= 1

    reloaded = Repo.reload!(event)
    assert reloaded.status == "pending"
    assert reloaded.attempts == 1
    assert reloaded.next_attempt_at
    assert reloaded.event_id == event.event_id
  end

  test "disabled client leaves everything pending", %{organization: organization} do
    config = Application.get_env(:thamani_dawa, Client)
    Application.put_env(:thamani_dawa, Client, Keyword.put(config, :enabled, false))

    event = enqueue(organization)
    assert :ok = perform(organization)
    assert Repo.reload!(event).status == "pending"
    assert EpcisClientStub.submitted_documents() == []
  end

  test "automatic mode sends a distributor shipping event that has no partner parcels", %{
    organization: organization
  } do
    event =
      enqueue(organization, %{
        event_type: "shipping",
        participant_tier: "distributor",
        source_type: "shipment",
        source_id: -1,
        payload: %{
          "eventID" => "urn:uuid:#{Ecto.UUID.generate()}",
          "epcList" => ["urn:epc:id:sscc:6164005056.1000044"]
        }
      })

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])

    assert :ok = perform(organization)
    assert Repo.reload!(event).status == "accepted"
    assert EpcisClientStub.submitted_documents() != []
  end

  test "manual mode leaves a non-forced job's events pending", %{organization: organization} do
    {:ok, organization} = Organizations.update_epcis_submission_mode(organization, "manual")
    event = enqueue(organization)

    assert :ok = perform(organization)
    assert Repo.reload!(event).status == "pending"
    assert EpcisClientStub.submitted_documents() == []
  end

  test "with Track & Trace off nothing is sent, even when forced", %{organization: organization} do
    {:ok, organization} = Organizations.update_token_services(organization, [:serialisation])
    event = enqueue(organization)

    assert :ok = perform(organization)

    assert :ok =
             SubmissionWorker.perform(%Oban.Job{
               args: %{"organization_id" => organization.id, "forced" => true}
             })

    assert {:paused, "Track & Trace is turned off" <> _, _event} =
             SubmissionWorker.submit_now(event)

    assert Repo.reload!(event).status == "pending"
    assert EpcisClientStub.submitted_documents() == []
  end

  test "turning Track & Trace back on sends the held events", %{organization: organization} do
    {:ok, organization} = Organizations.update_token_services(organization, [:serialisation])
    event = enqueue(organization)
    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])

    {:ok, organization} =
      Organizations.update_token_services(organization, [:serialisation, :track_and_trace])

    assert :ok = perform(organization)
    assert Repo.reload!(event).status == "accepted"
  end

  test "enqueue_now drains a manual-mode org's pending events regardless of mode", %{
    organization: organization
  } do
    {:ok, organization} = Organizations.update_epcis_submission_mode(organization, "manual")
    event = enqueue(organization)
    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])

    SubmissionWorker.enqueue_now(organization.id)

    assert :ok =
             SubmissionWorker.perform(%Oban.Job{
               args: %{"organization_id" => organization.id, "forced" => true}
             })

    assert Repo.reload!(event).status == "accepted"
  end

  test "submit_now distinguishes an unmet dependency from a missing API key", %{
    organization: organization
  } do
    event =
      enqueue(organization, %{
        event_type: "packing",
        participant_tier: "manufacturer",
        source_type: "manufacturer_shipper_sscc",
        source_id: -1
      })

    assert {:blocked, {:dependencies_not_satisfied, [dependency]}, ^event} =
             SubmissionWorker.submit_now(event)

    assert dependency == %{
             event_type: "commissioning",
             event_id: nil,
             source_label: "batch",
             source_identifier: "unknown",
             status: "missing"
           }

    assert Repo.reload!(event).status == "pending"
    assert EpcisClientStub.submitted_documents() == []
  end

  test "submit_now identifies the pending prerequisite event and batch" do
    organization = manufacturer_organization_fixture()
    shipper = pallet_ready_shipper_fixture(organization.id, batch: "LOTDEPENDENCY")
    batch = Repo.get_by!(Batch, organization_id: organization.id, batch_no: "LOTDEPENDENCY")
    product = Repo.get_by!(Product, organization_id: organization.id, gtin: shipper.gtin)

    Repo.insert!(%Serial{
      organization_id: organization.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id,
      manufacturer_shipper_sscc_id: shipper.id,
      serial: "DEPENDENCY-SERIAL",
      commissioned_at: DateTime.utc_now(:second)
    })

    commissioning =
      enqueue(organization, %{
        event_type: "commissioning",
        participant_tier: "manufacturer",
        source_type: "manufacturer_batch",
        source_id: batch.id
      })

    packing =
      enqueue(organization, %{
        event_type: "packing",
        participant_tier: "manufacturer",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper.id
      })

    assert {:blocked, {:dependencies_not_satisfied, [dependency]}, ^packing} =
             SubmissionWorker.submit_now(packing)

    assert dependency == %{
             event_type: "commissioning",
             event_id: commissioning.event_id,
             source_label: "batch",
             source_identifier: "LOTDEPENDENCY",
             status: "pending"
           }
  end

  test "packing waits for commissioning and both send in the same drain", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    {shipper, batch} = shipper_with_batch(organization, "LOTPACKUNLOCK")
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    commissioning =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch.id,
        occurred_at: base
      })

    packing =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper.id,
        occurred_at: DateTime.add(base, 1)
      })

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(commissioning).status == "accepted"
    assert Repo.reload!(packing).status == "accepted"

    assert submitted_event_ids() == [
             commissioning.payload["eventID"],
             packing.payload["eventID"]
           ]
  end

  test "a rejected commissioning does not stop another batch's events", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    {shipper_a, batch_a} = shipper_with_batch(organization, "LOTREJECTA")
    {_shipper_b, batch_b} = shipper_with_batch(organization, "LOTREJECTB")
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    rejected =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch_a.id,
        occurred_at: base
      })

    other =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch_b.id,
        occurred_at: DateTime.add(base, 1)
      })

    packing =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper_a.id,
        occurred_at: DateTime.add(base, 2)
      })

    EpcisClientStub.expect([
      {:ok, 400, %{"errorCode" => "STALE_EVENT_TIME"}},
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(rejected).status == "rejected"
    assert Repo.reload!(other).status == "accepted"
    assert Repo.reload!(packing).status == "pending"
    refute Outbox.halted?(organization.id, "manufacturer")
  end

  test "a mixed-batch pallet and its shipment wait for both packings", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    {shipper_a, batch_a} = shipper_with_batch(organization, "LOTPALLETA")
    {shipper_b, batch_b} = shipper_with_batch(organization, "LOTPALLETB")
    pallet = pallet_for_shippers(organization, [shipper_a, shipper_b])

    shipment = shipment_for_shippers(organization, [shipper_a, shipper_b], "SHP-PALLET")

    base = DateTime.utc_now() |> DateTime.truncate(:second)

    unrelated = enqueue(organization, %{occurred_at: base})

    commissioning_b =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch_b.id,
        occurred_at: DateTime.add(base, 1)
      })

    packing_b =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper_b.id,
        occurred_at: DateTime.add(base, 2)
      })

    packing_a =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper_a.id,
        occurred_at: DateTime.add(base, 3)
      })

    pallet_packing =
      manufacturer_enqueue(organization, %{
        event_type: "pallet_packing",
        source_type: "manufacturer_pallet",
        source_id: pallet.id,
        occurred_at: DateTime.add(base, 4)
      })

    shipping =
      manufacturer_enqueue(organization, %{
        event_type: "shipping",
        source_type: "manufacturer_shipment",
        source_id: shipment.id,
        occurred_at: DateTime.add(base, 5)
      })

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(unrelated).status == "accepted"
    assert Repo.reload!(commissioning_b).status == "accepted"
    assert Repo.reload!(packing_b).status == "accepted"
    assert Repo.reload!(packing_a).status == "pending"
    assert Repo.reload!(pallet_packing).status == "pending"
    assert Repo.reload!(shipping).status == "pending"

    commissioning_a =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch_a.id,
        occurred_at: DateTime.add(base, 6)
      })

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(commissioning_a).status == "accepted"
    assert Repo.reload!(packing_a).status == "accepted"
    assert Repo.reload!(pallet_packing).status == "accepted"
    assert Repo.reload!(shipping).status == "accepted"

    assert submitted_event_ids() == [
             commissioning_a.payload["eventID"],
             packing_a.payload["eventID"],
             pallet_packing.payload["eventID"],
             shipping.payload["eventID"]
           ]
  end

  test "shipping waits for a loose shipper's packing", %{organization: organization} do
    organization = with_manufacturer_key(organization)
    {shipper, batch} = shipper_with_batch(organization, "LOTLOOSESHIP")

    shipment = shipment_for_shippers(organization, [shipper], "SHP-LOOSE")

    base = DateTime.utc_now() |> DateTime.truncate(:second)

    packing =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper.id,
        occurred_at: base
      })

    shipping =
      manufacturer_enqueue(organization, %{
        event_type: "shipping",
        source_type: "manufacturer_shipment",
        source_id: shipment.id,
        occurred_at: DateTime.add(base, 1)
      })

    EpcisClientStub.expect([])
    assert :ok = perform(organization)
    assert Repo.reload!(packing).status == "pending"
    assert Repo.reload!(shipping).status == "pending"

    commissioning =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        source_type: "manufacturer_batch",
        source_id: batch.id,
        occurred_at: DateTime.add(base, 2)
      })

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(commissioning).status == "accepted"
    assert Repo.reload!(packing).status == "accepted"
    assert Repo.reload!(shipping).status == "accepted"

    assert submitted_event_ids() ==
             Enum.map([commissioning, packing, shipping], & &1.payload["eventID"])
  end

  test "a missing manufacturer API key pauses that tier without consuming a retry", %{
    organization: _organization
  } do
    {:ok, organization} =
      DistributorFixtures.distributor_organization_fixture()
      |> Organizations.update_epcis_submission_mode("automatic")

    event = manufacturer_enqueue(organization, %{event_type: "receiving"})
    EpcisClientStub.expect([])

    assert :ok = perform(organization)

    updated = Organizations.get_organization!(organization.id)
    assert Repo.reload!(event).status == "pending"
    assert Repo.reload!(event).attempts == 0
    assert Organizations.epcis_tier_paused?(updated, "manufacturer")

    assert %{"reason" => reason, "at" => _at} =
             Organizations.epcis_pause(updated, "manufacturer")

    assert reason =~ "No EPCIS manufacturer API key"
    assert EpcisClientStub.submitted_documents() == []
  end

  test "an HTTP 401 pauses the tier until a working key is saved", %{
    organization: organization
  } do
    event = enqueue(organization)
    {:ok, organization} = Organizations.set_epcis_api_key(organization, "distributor", "bad-key")

    EpcisClientStub.expect([{:ok, 401, %{"error" => "invalid key"}}])
    assert :ok = perform(organization)

    paused = Organizations.get_organization!(organization.id)
    assert Repo.reload!(event).status == "pending"
    assert Repo.reload!(event).attempts == 0
    assert %{"reason" => reason, "at" => _at} = Organizations.epcis_pause(paused, "distributor")
    assert reason =~ "HTTP 401"

    {:ok, recovered} = Organizations.set_epcis_api_key(paused, "distributor", "good-key")
    refute Organizations.epcis_tier_paused?(recovered, "distributor")

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])
    assert :ok = forced_perform(recovered)
    assert Repo.reload!(event).status == "accepted"
  end

  test "an HTTP 403 pauses the tier and leaves the event pending", %{
    organization: organization
  } do
    event = enqueue(organization)
    EpcisClientStub.expect([{:ok, 403, %{"error" => "forbidden"}}])

    assert :ok = perform(organization)

    updated = Organizations.get_organization!(organization.id)
    assert Repo.reload!(event).status == "pending"
    assert Repo.reload!(event).attempts == 0
    assert %{"reason" => reason, "at" => _at} = Organizations.epcis_pause(updated, "distributor")
    assert reason =~ "HTTP 403"
  end

  test "clearing an API key does not clear an existing pause", %{organization: organization} do
    {:ok, paused} = Organizations.pause_epcis_tier(organization, "distributor", "bad key")

    assert {:ok, cleared} = Organizations.clear_epcis_api_key(paused, "distributor")

    assert Organizations.epcis_tier_paused?(cleared, "distributor")
    assert Organizations.epcis_api_key_configured?(cleared, "distributor") == false
  end

  test "a distributor halt does not stop an unrelated manufacturer event", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    bad = enqueue(organization, %{occurred_at: base})

    good =
      manufacturer_enqueue(organization, %{
        event_type: "receiving",
        occurred_at: DateTime.add(base, 1)
      })

    EpcisClientStub.expect([
      {:ok, 400, %{"errorCode" => "MISSING_NEEDED_FIELDS"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = perform(organization)

    assert Repo.reload!(bad).status == "rejected"
    assert Repo.reload!(good).status == "accepted"
    assert Outbox.halted?(organization.id, "distributor")
    refute Outbox.halted?(organization.id, "manufacturer")
  end

  test "pending_for_batch returns only that batch's pending events in send order", %{
    organization: organization
  } do
    batch_a = batch_fixture(organization, "BATCHQUEUEA")
    batch_b = batch_fixture(organization, "BATCHQUEUEB")
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    later =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        manufacturer_batch_id: batch_a.id,
        occurred_at: DateTime.add(base, 1)
      })

    earlier =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        manufacturer_batch_id: batch_a.id,
        occurred_at: base
      })

    other =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        manufacturer_batch_id: batch_b.id,
        occurred_at: base
      })

    manufacturer_enqueue(organization, %{
      event_type: "commissioning",
      manufacturer_batch_id: batch_a.id,
      status: "accepted",
      occurred_at: DateTime.add(base, 2)
    })

    assert Enum.map(Outbox.pending_for_batch(organization.id, batch_a.id), & &1.id) ==
             [earlier.id, later.id]

    assert Enum.map(Outbox.pending_for_batch(organization.id, batch_b.id), & &1.id) == [other.id]
    assert Outbox.pending_for_batch(organization.id, batch_a.id + batch_b.id + 1) == []
  end

  test "enqueue_now_for_batch creates a forced batch-scoped job and drains only that batch", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    batch_a = batch_fixture(organization, "BATCHFORCEDA")
    batch_b = batch_fixture(organization, "BATCHFORCEDB")

    event_a =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        manufacturer_batch_id: batch_a.id
      })

    event_b =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        manufacturer_batch_id: batch_b.id
      })

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])

    assert %Oban.Job{args: args} =
             SubmissionWorker.enqueue_now_for_batch(organization.id, batch_a.id)

    assert args["organization_id"] == organization.id
    assert args["batch_id"] == batch_a.id
    assert args["forced"] == true

    assert :ok = batch_perform(organization, batch_a.id)

    assert Repo.reload!(event_a).status == "accepted"
    assert Repo.reload!(event_b).status == "pending"
    assert submitted_event_ids() == [event_a.payload["eventID"]]
  end

  test "recording a manufacturer batch event enqueues a forced batch-scoped drain", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    batch = batch_fixture(organization, "BATCHAUTO")
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    event =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        manufacturer_batch_id: batch.id,
        source_type: "manufacturer_batch",
        source_id: batch.id,
        occurred_at: base
      })

    jobs =
      Oban.Job
      |> Repo.all()
      |> Enum.filter(&(&1.args["batch_id"] == batch.id))

    assert [%Oban.Job{args: args}] = jobs
    assert args["organization_id"] == organization.id
    assert args["forced"] == true

    EpcisClientStub.expect([{:ok, 202, %{"status" => "ACCEPTED"}}])
    assert :ok = batch_perform(organization, batch.id)
    assert Repo.reload!(event).status == "accepted"
  end

  test "a batch-scoped drain still waits for commissioning recorded for another batch", %{
    organization: organization
  } do
    organization = with_manufacturer_key(organization)
    {shipper, batch_a} = shipper_with_batch(organization, "LOTCROSSBATCHA")
    batch_b = batch_fixture(organization, "LOTCROSSBATCHB")
    base = DateTime.utc_now() |> DateTime.truncate(:second)

    commissioning =
      manufacturer_enqueue(organization, %{
        event_type: "commissioning",
        participant_tier: "manufacturer",
        manufacturer_batch_id: batch_a.id,
        source_type: "manufacturer_batch",
        source_id: batch_a.id,
        occurred_at: base
      })

    packing =
      manufacturer_enqueue(organization, %{
        event_type: "packing",
        participant_tier: "manufacturer",
        manufacturer_batch_id: batch_b.id,
        source_type: "manufacturer_shipper_sscc",
        source_id: shipper.id,
        occurred_at: DateTime.add(base, 1)
      })

    EpcisClientStub.expect([
      {:ok, 202, %{"status" => "ACCEPTED"}},
      {:ok, 202, %{"status" => "ACCEPTED"}}
    ])

    assert :ok = batch_perform(organization, batch_b.id)
    assert Repo.reload!(packing).status == "pending"
    assert EpcisClientStub.submitted_documents() == []

    assert :ok = batch_perform(organization, batch_a.id)
    assert Repo.reload!(commissioning).status == "accepted"

    assert :ok = batch_perform(organization, batch_b.id)
    assert Repo.reload!(packing).status == "accepted"

    assert submitted_event_ids() == [
             commissioning.payload["eventID"],
             packing.payload["eventID"]
           ]
  end

  test "a new organization defaults to automatic submission mode" do
    fresh = DistributorFixtures.distributor_organization_fixture()
    assert fresh.epcis_submission_mode == :automatic
  end
end
