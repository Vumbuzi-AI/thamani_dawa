defmodule ThamaniDawaWeb.ScanTestLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GS1Decoder

  @max_history 20

  @samples [
    {"Serialised pack (~ separator)", "0100792382623761112503011727033110213M25DHP~21TM001"},
    {"Parenthesised", "(01)00792382623761(17)270331(10)213M25DHP(21)TM001"},
    {"With ]d2 prefix", "]d20100792382623761172703311021TM001"},
    {"SSCC shipper", "00106141412345678908"}
  ]

  @fields [
    {:gtin, "01", "GTIN"},
    {:batch_no, "10", "Lot / batch"},
    {:serial, "21", "Serial"},
    {:production_date, "11", "Manufactured"},
    {:expiry_date, "17", "Expiry"},
    {:sscc, "00", "SSCC"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Scan test")
     |> assign(:samples, @samples)
     |> assign(:fields, @fields)
     |> assign(:history, [])
     |> assign(:current, nil)
     |> assign(:scan_key, 0)
     |> assign(:key_log, [])
     |> assign(:show_key_log, true)
     |> assign(:form, to_form(%{"code" => ""}, as: :scan))}
  end

  @impl true
  def handle_event("decode", %{"scan" => %{"code" => code}}, socket) do
    {:noreply, decode(socket, code)}
  end

  def handle_event("sample", %{"value" => code}, socket) do
    {:noreply, decode(socket, code)}
  end

  def handle_event("key_log", %{"keys" => keys}, socket) when is_list(keys) do
    {:noreply, assign(socket, :key_log, Enum.take(keys, 50))}
  end

  def handle_event("toggle_key_log", _params, socket) do
    {:noreply, update(socket, :show_key_log, &(!&1))}
  end

  def handle_event("clear_input", _params, socket) do
    {:noreply, socket |> assign(:current, nil) |> reset_input()}
  end

  def handle_event("clear", _params, socket) do
    {:noreply, assign(socket, history: [], current: nil)}
  end

  defp decode(socket, code) do
    if String.trim(code) == "" do
      socket
    else
      entry = %{
        id: System.unique_integer([:positive]),
        raw: code,
        visible: visible(code),
        result: GS1Decoder.parse(code),
        sscc: GS1Decoder.extract_sscc(code),
        at: Time.utc_now() |> Time.truncate(:second)
      }

      socket
      |> assign(:current, entry)
      |> assign(:history, Enum.take([entry | socket.assigns.history], @max_history))
      |> reset_input()
    end
  end

  defp reset_input(socket) do
    socket
    |> update(:scan_key, &(&1 + 1))
    |> assign(:form, to_form(%{"code" => ""}, as: :scan))
  end

  defp visible(code) do
    code
    |> String.replace(<<29>>, "<GS>")
    |> String.replace("\t", "<TAB>")
  end

  defp format_value(%Date{} = date), do: Date.to_iso8601(date)
  defp format_value(nil), do: "—"
  defp format_value(value), do: to_string(value)

  defp sscc_value({:ok, sscc}), do: sscc
  defp sscc_value(_), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="min-h-screen bg-td-canvas text-td-ink">
        <div class="td-page mx-auto max-w-4xl">
          <.td_page_header
            title="Scan test"
            subtitle="Scan or paste a GS1 barcode payload to see how the system decodes it. Dev only."
          />

          <section class="td-card p-td-4 flex flex-col gap-td-3">
            <.form
              for={@form}
              id={"scan-form-#{@scan_key}"}
              phx-submit="decode"
              phx-mounted={JS.focus(to: "#scan_code")}
              class="flex items-end gap-td-3"
            >
              <div id={"scan-capture-#{@scan_key}"} class="flex-1" phx-hook=".GroupSeparator">
                <.td_input
                  field={@form[:code]}
                  label="Barcode payload"
                  placeholder="Focus here and scan…"
                  autocomplete="off"
                />
              </div>
              <.td_button
                id="clear-input-btn"
                type="button"
                phx-click={JS.push("clear_input")}
                label="Clear"
              />
            </.form>

            <div class="flex flex-wrap items-center gap-td-2">
              <span class="text-td-12 text-td-ink-3">Samples</span>
              <.td_button
                :for={{label, code} <- @samples}
                type="button"
                phx-click="sample"
                value={code}
                label={label}
              />
            </div>
          </section>

          <script :type={Phoenix.LiveView.ColocatedHook} name=".GroupSeparator">
            export default {
              mounted() {
                console.log("scan-test hook mounted")
                this.keys = []
                const isSeparator = e =>
                  e.key === "\x1d" ||
                  e.keyCode === 29 ||
                  (e.ctrlKey && (e.key === "]" || e.code === "BracketRight")) ||
                  e.key === "GroupSeparator" ||
                  e.key === "F8"
                this.el.addEventListener("keydown", e => {
                  const input = e.target
                  if (input.tagName !== "INPUT") return
                  if (!/^[A-Za-z0-9]$/.test(e.key) || e.ctrlKey || e.altKey || e.metaKey) {
                    this.keys.push(
                      `#${input.value.length} key=${JSON.stringify(e.key)} code=${e.code} keyCode=${e.keyCode}` +
                      (e.ctrlKey ? " ctrl" : "") + (e.altKey ? " alt" : "") +
                      (e.metaKey ? " meta" : "") + (e.shiftKey ? " shift" : "")
                    )
                  }
                  if (e.key === "Enter") {
                    this.pushEvent("key_log", {keys: this.keys})
                    this.keys = []
                    return
                  }
                  if (!isSeparator(e)) return
                  e.preventDefault()
                  const start = input.selectionStart
                  const end = input.selectionEnd
                  input.value = input.value.slice(0, start) + "~" + input.value.slice(end)
                  input.setSelectionRange(start + 1, start + 1)
                })
                this.el.addEventListener("beforeinput", e => {
                  if (e.data && /[^A-Za-z0-9]/.test(e.data)) {
                    this.keys.push(`input type=${e.inputType} data=${JSON.stringify(e.data)} codes=${[...e.data].map(c => c.charCodeAt(0)).join(",")}`)
                  }
                })
              }
            }
          </script>

          <section id="key-log" class="td-card p-td-4 flex flex-col gap-td-2">
            <div class="flex items-center justify-between gap-td-3">
              <span class="text-td-12 text-td-ink-3">
                Special keystrokes in last scan (#N = position in the input)
              </span>
              <.td_button
                id="toggle-key-log"
                type="button"
                phx-click="toggle_key_log"
                label={if(@show_key_log, do: "Hide", else: "Show")}
              />
            </div>
            <span :if={@show_key_log and @key_log == []} class="text-td-12 text-td-ink-3">None recorded</span>
            <code :for={line <- @key_log} :if={@show_key_log} class="font-mono text-td-12">{line}</code>
          </section>

          <section :if={@current} id="scan-result" class="td-card">
            <.td_card_header title="Result">
              <:actions>
                <%= case @current.result do %>
                  <% {:ok, _} -> %>
                    <.td_badge tone="success" label="Decoded" />
                  <% {:error, _} -> %>
                    <.td_badge tone="danger" label="Failed" />
                <% end %>
              </:actions>
            </.td_card_header>

            <div class="flex flex-col gap-td-4 p-td-4">
              <div class="flex flex-col gap-td-1">
                <span class="text-td-12 text-td-ink-3">Raw input</span>
                <span class="break-all font-mono text-td-14">{@current.visible}</span>
              </div>

              <%= case @current.result do %>
                <% {:ok, result} -> %>
                  <div class="td-kv-grid">
                    <.td_key_value
                      :for={{key, ai, label} <- @fields}
                      label={"#{label} (#{ai})"}
                      value={format_value(Map.get(result, key))}
                      mono
                    />
                  </div>
                <% {:error, reason} -> %>
                  <div class="flex flex-col gap-td-2 text-td-14">
                    <span class="text-td-danger">parse/1 failed: {inspect(reason)}</span>
                    <span :if={sscc_value(@current.sscc)}>
                      extract_sscc/1 found SSCC
                      <span class="font-mono">{sscc_value(@current.sscc)}</span>
                    </span>
                  </div>
              <% end %>
            </div>
          </section>

          <section :if={@history != []} class="td-card">
            <.td_card_header title="History">
              <:actions>
                <.td_button id="clear-history" type="button" phx-click="clear" label="Clear" />
              </:actions>
            </.td_card_header>

            <ul id="scan-history" class="flex flex-col">
              <li
                :for={entry <- @history}
                id={"scan-#{entry.id}"}
                class="flex items-center gap-td-3 border-t border-td-hairline px-td-4 py-td-2"
              >
                <.td_badge
                  tone={if(match?({:ok, _}, entry.result), do: "success", else: "danger")}
                  label={if(match?({:ok, _}, entry.result), do: "OK", else: "Fail")}
                />
                <span class="flex-1 truncate font-mono text-td-12">{entry.visible}</span>
                <span class="text-td-12 text-td-ink-3">{entry.at}</span>
              </li>
            </ul>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
