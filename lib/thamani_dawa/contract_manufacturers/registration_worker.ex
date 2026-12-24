defmodule ThamaniDawa.ContractManufacturers.RegistrationWorker do
  @moduledoc """
  Registers contract manufacturing sites with GS1 Kenya that are not yet
  registered: sites saved before registration existed, and sites whose
  registration failed when they were saved (GS1 down, no API key yet).
  Runs from cron. A site that still fails is tried again next run.
  """

  use Oban.Worker, queue: :gs1, max_attempts: 1, unique: [period: 600]

  require Logger

  alias ThamaniDawa.ContractManufacturers

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Enum.each(ContractManufacturers.list_unregistered_sites(), fn site ->
      case ContractManufacturers.register_site(site) do
        {:ok, _site} ->
          :ok

        {:error, reason} ->
          Logger.warning(
            "GS1 contract site registration failed for site #{site.id}: #{inspect(reason)}"
          )
      end
    end)
  end
end
