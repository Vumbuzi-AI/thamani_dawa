defmodule ThamaniDawaWeb.TntNotice do
  @moduledoc "How a screen tells the user where a PPB TnT report went."

  alias ThamaniDawa.Organizations

  @doc "One sentence on the PPB report just queued, by the organization's sending mode."
  def report_note(organization_id) do
    if Organizations.epcis_submission_automatic?(organization_id),
      do: "Report sent to PPB TnT.",
      else: "The PPB TnT report is waiting in TNT reporting for you to send."
  end
end
