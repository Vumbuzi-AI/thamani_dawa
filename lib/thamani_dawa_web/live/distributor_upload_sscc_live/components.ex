defmodule ThamaniDawaWeb.DistributorUploadSsccLive.Components do
  @moduledoc "Pieces shared by the GS1 data upload pallet and shipper pages."

  use Phoenix.Component
  use ThamaniDawaWeb, :verified_routes

  import ThamaniDawaWeb.CoreComponents, only: [icon: 1]

  alias ThamaniDawa.Distributor.UploadContainers

  attr :shipper, :any, required: true

  def upload_status(assigns) do
    assigns =
      assign(
        assigns,
        :status,
        cond do
          UploadContainers.fully_uploaded?(assigns.shipper) -> :uploaded
          assigns.shipper.uploaded_at -> :changes
          true -> :draft
        end
      )

    ~H"""
    <span class={[
      "inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-bold",
      @status == :uploaded && "bg-td-success-tint text-td-success",
      @status == :changes && "bg-td-warning-tint text-td-warning",
      @status == :draft && "bg-td-neutral-tint text-td-ink"
    ]}>
      <.icon :if={@status == :uploaded} name="hero-check-circle-mini" class="size-3.5" />
      {status_label(@status)}
    </span>
    """
  end

  defp status_label(:uploaded), do: "On GS1"
  defp status_label(:changes), do: "Changes to upload"
  defp status_label(:draft), do: "Not uploaded"

  attr :shipper, :any, required: true

  def shipper_row(assigns) do
    ~H"""
    <.link
      id={"upload-shipper-#{@shipper.id}"}
      navigate={~p"/distributor/data-upload/shippers/#{@shipper.id}"}
      class="group flex items-center gap-4 px-6 py-4 transition hover:bg-td-hover"
    >
      <.icon
        name="hero-chevron-right"
        class="size-4 text-td-ink-3 transition group-hover:translate-x-0.5 group-hover:text-td-ink"
      />
      <div class="min-w-0 flex-1">
        <p class="text-sm text-td-ink-2">
          Shipper SSCC: <span class="font-bold text-td-ink">{@shipper.sscc}</span>
        </p>
        <p class="mt-0.5 text-xs text-td-ink-2">
          {gtin_count(@shipper)} GTIN{if gtin_count(@shipper) != 1, do: "s"} · {length(@shipper.lines)} batch{if length(
                                                                                                                   @shipper.lines
                                                                                                                 ) !=
                                                                                                                   1,
                                                                                                                 do:
                                                                                                                   "es"} · {UploadContainers.serial_count(
            @shipper
          )} serials
        </p>
      </div>
      <.upload_status shipper={@shipper} />
    </.link>
    """
  end

  defp gtin_count(shipper), do: shipper.lines |> Enum.map(& &1.gtin) |> Enum.uniq() |> length()

  attr :record, :any, required: true

  def parties(assigns) do
    ~H"""
    <dl class="grid gap-4 text-sm sm:grid-cols-2">
      <div :for={{side, title} <- [{"from", "From"}, {"to", "To"}]} class="rounded-xl bg-td-wash p-4">
        <dt class="text-xs font-bold uppercase tracking-wider text-td-ink-2">{title}</dt>
        <dd class="mt-1 font-semibold text-td-ink">
          {Map.get(@record, String.to_existing_atom(side <> "_company_name"))}
        </dd>
        <dd class="text-td-ink-2">
          GLN {Map.get(@record, String.to_existing_atom(side <> "_gln"))}
        </dd>
        <dd class="text-td-ink-2">
          {Map.get(@record, String.to_existing_atom(side <> "_address"))}
        </dd>
        <dd :if={Map.get(@record, String.to_existing_atom(side <> "_po_box"))} class="text-td-ink-2">
          P.O. Box {Map.get(@record, String.to_existing_atom(side <> "_po_box"))}
        </dd>
      </div>
    </dl>
    """
  end

  def error_message(:unconfigured),
    do: "Add the organization's GS1 API key in Organization settings first."

  def error_message(:unauthorized), do: "GS1 rejected the organization's API key."
  def error_message(:forbidden), do: "The GS1 API key does not have Data upload approval."

  def error_message({:invalid, %{"result" => message} = body}) when is_binary(message),
    do: Enum.join([message | detail_messages(body)], " ")

  def error_message({:invalid, %{"errors" => errors}}) when is_list(errors),
    do: Enum.map_join(errors, " ", &to_string/1)

  def error_message({:invalid, message}) when is_binary(message), do: message
  def error_message(_reason), do: "GS1 could not process the data. Please try again."

  defp detail_messages(%{"errors" => errors}) when is_list(errors),
    do: Enum.map(errors, &to_string/1)

  defp detail_messages(%{"errors" => errors}) when is_map(errors) do
    Enum.map(errors, fn {field, message} ->
      "#{error_field(field)}: #{message |> List.wrap() |> Enum.map_join(", ", &to_string/1)}."
    end)
  end

  defp detail_messages(%{"gtins" => gtins}) when is_list(gtins),
    do: for(%{"message" => m} = g <- gtins, is_binary(m), do: "#{g["gtin"]}: #{m}")

  defp detail_messages(_body), do: []

  defp error_field("code"), do: "SSCC"

  defp error_field(field),
    do: field |> to_string() |> String.replace("_", " ") |> String.capitalize()
end
