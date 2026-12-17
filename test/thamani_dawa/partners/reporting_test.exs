defmodule ThamaniDawa.Partners.ReportingTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Partners.Reporting

  test "every event the Hub stored is confirmed, whatever its success status" do
    for {status, http} <- [
          {"accepted", 201},
          {"accepted", 202},
          {"warning", 202},
          {"accepted", 409}
        ] do
      assert Reporting.state(%OutboxEvent{status: status, http_status: http}) == "confirmed"
    end
  end

  test "each outbox status has its own partner state" do
    assert Reporting.state(nil) == "not_started"
    assert Reporting.state(%OutboxEvent{status: "pending", attempts: 3}) == "queued"
    assert Reporting.state(%OutboxEvent{status: "blocked"}) == "rejected"
    assert Reporting.state(%OutboxEvent{status: "rejected", http_status: 400}) == "rejected"
    assert Reporting.state(%OutboxEvent{status: "dead", attempts: 50}) == "unknown"
  end
end
