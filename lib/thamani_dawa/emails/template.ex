defmodule ThamaniDawa.Emails.Template do
  @moduledoc """
  Branded HTML/text shell shared by every transactional email sent from
  `ThamaniDawa.Accounts.UserNotifier`.

  Follows Thamani Dawa's product design system (`assets/css/app.css`):
    * Forest (`#294636`) for headings, brand anchors, and the primary button.
    * Snow (`#fffefa`) canvas with a white card and a warm-mineral border.
    * Rethink Sans with email-safe Inter/Arial fallbacks.

  `render/1` accepts:

    * `:title` (required) — main heading, shown in both the HTML and text body
    * `:intro` — greeting line, e.g. `"Hi Jane,"`
    * `:body` — a paragraph or list of paragraphs
    * `:cta` — `%{label: string, url: string}` rendered as the primary button
    * `:footer_note` — replaces the default sign-off line
    * `:details` — `[{label, value}]` shown as a two-column table
    * `:lines` — `[%{product, batch, quantity}]` shown as a table when an email covers several batches
    * `:files` — `[%{name: string, url: string}]` shown as download rows
    * `:note` — a small muted line under the files
    * `:signoff` — closing lines, e.g. `["Thanks,", "Acme Manufacturing"]`

  `:intro`/`:body` entries are plain strings by default (escaped in full) —
  use `rich/1` to bold a name or organization within one instead of hand-
  building HTML at the call site.
  """

  @forest "#294636"
  @evergreen "#203826"
  @body_color "#33453c"
  @muted "#647269"
  @bg "#fffefa"
  @stone "#f0efea"
  @border "#e5e5df"
  @font "'Rethink Sans','Inter',Arial,sans-serif"

  @doc "Renders the full HTML document for an email."
  def render(assigns) do
    """
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <link rel="preconnect" href="https://fonts.googleapis.com">
        <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
        <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&family=Rethink+Sans:wght@400;500;600&display=swap" rel="stylesheet">
      </head>
      <body style="margin:0;padding:0;background-color:#{@bg};font-family:#{@font};-webkit-font-smoothing:antialiased;">
        <div style="max-width:560px;margin:0 auto;padding:48px 20px 32px;">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#ffffff;border-radius:20px;overflow:hidden;border:1px solid #{@border};box-shadow:0 10px 30px rgba(41,70,54,0.06);">
            <tr>
              <td style="padding:36px 40px 10px;">#{logo()}</td>
            </tr>
            <tr>
              <td style="padding:14px 40px 40px;">
                <h1 style="margin:0 0 24px;color:#{@forest};font-size:24px;font-weight:600;line-height:1.2;letter-spacing:-0.4px;font-family:#{@font};">#{esc(assigns[:title])}</h1>
                #{paragraphs(assigns)}
                #{details_table(assigns[:details])}
                #{lines_table(assigns[:lines])}
                #{file_list(assigns[:files])}
                #{small_note(assigns[:note])}
                #{signoff(assigns[:signoff])}
                #{cta_button(assigns[:cta])}
                #{fallback_link(assigns[:cta])}
              </td>
            </tr>
          </table>
          <div style="margin-top:24px;text-align:center;font-size:12px;color:#{@muted};line-height:1.6;font-family:#{@font};">
            <p style="margin:0;color:#{@muted};">
              #{esc(assigns[:footer_note] || "Thamani Dawa · Trusted healthcare operations")}
            </p>
          </div>
        </div>
      </body>
    </html>
    """
  end

  @doc """
  Bolds select segments within a paragraph — e.g. an organization or inviter
  name — without letting call sites inject arbitrary HTML: each dynamic
  value is still escaped individually, `<strong>` is the only tag this ever
  emits, and everything is available as plain text too, for `render_text/1`.

  ## Examples

      iex> ThamaniDawa.Emails.Template.rich(["Hi ", {:bold, "Jane"}, "!"])
      {:safe, "Hi <strong>Jane</strong>!", "Hi Jane!"}
  """
  def rich(segments) do
    html =
      Enum.map_join(segments, "", fn
        {:bold, value} -> "<strong>#{esc(value)}</strong>"
        text -> esc(text)
      end)

    plain =
      Enum.map_join(segments, "", fn
        {:bold, value} -> value
        text -> text
      end)

    {:safe, html, plain}
  end

  @doc "Renders the plain-text fallback for an email, mirroring `render/1`."
  def render_text(assigns) do
    intro = plain_text(assigns[:intro])
    body = assigns[:body] |> List.wrap() |> Enum.map(&plain_text/1)
    cta = assigns[:cta]
    url = if is_map(cta), do: Map.get(cta, :url)

    cta_lines =
      if cta && safe_url?(url) do
        ["", "#{Map.get(cta, :label)}: #{url}"]
      else
        []
      end

    details = Enum.map(assigns[:details] || [], fn {label, value} -> "#{label}: #{value}" end)

    lines =
      Enum.map(assigns[:lines] || [], fn l -> "#{l.product} · #{l.batch} · #{l.quantity}" end)

    files =
      case assigns[:files] || [] do
        [] -> []
        list -> ["Download the full list:" | Enum.map(list, fn f -> "#{f.name}: #{f.url}" end)]
      end

    signoff = assigns[:signoff] || ["The Thamani Dawa Team"]

    [assigns[:title], "", intro]
    |> Kernel.++(body)
    |> Kernel.++(details ++ lines ++ files)
    |> Kernel.++(List.wrap(assigns[:note]))
    |> Kernel.++(cta_lines)
    |> Kernel.++(["", Enum.join(signoff, "\n")])
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp logo do
    base_url =
      Application.get_env(:thamani_dawa, :email_asset_base_url) || "https://thamanidawa.com"

    url = String.trim_trailing(base_url, "/") <> "/images/logo.png"

    """
    <div style="display:block;margin-bottom:12px;">
      <img src="#{url}" alt="Thamani Dawa" height="34" style="height:34px;width:auto;display:block;border:0;outline:none;" />
    </div>
    """
  end

  defp paragraphs(assigns) do
    [assigns[:intro] | List.wrap(assigns[:body])]
    |> Enum.reject(&is_nil/1)
    |> Enum.map_join("\n", fn paragraph ->
      ~s(<p style="margin:0 0 16px;color:#{@body_color};font-size:15px;line-height:1.65;font-weight:400;font-family:#{@font};">#{paragraph_html(paragraph)}</p>)
    end)
  end

  defp paragraph_html({:safe, html, _plain}), do: html
  defp paragraph_html(text), do: esc(text)

  defp plain_text({:safe, _html, plain}), do: plain
  defp plain_text(text), do: text

  defp details_table(rows) when is_list(rows) and rows != [] do
    cells =
      Enum.map_join(rows, "", fn {label, value} ->
        """
        <tr>
          <td style="padding:10px 14px;background:#{@stone};color:#{@muted};font-size:13px;width:34%;border-bottom:1px solid #{@border};font-family:#{@font};">#{esc(label)}</td>
          <td style="padding:10px 14px;color:#{@body_color};font-size:14px;border-bottom:1px solid #{@border};font-family:#{@font};">#{esc(value)}</td>
        </tr>
        """
      end)

    table_shell(cells)
  end

  defp details_table(_), do: ""

  defp lines_table(rows) when is_list(rows) and rows != [] do
    head =
      Enum.map_join(["Product", "Batch", "Quantity"], "", fn h ->
        ~s(<td style="padding:10px 14px;background:#{@stone};color:#{@muted};font-size:13px;border-bottom:1px solid #{@border};font-family:#{@font};">#{h}</td>)
      end)

    body =
      Enum.map_join(rows, "", fn l ->
        cells =
          Enum.map_join([l.product, l.batch, l.quantity], "", fn v ->
            ~s(<td style="padding:10px 14px;color:#{@body_color};font-size:14px;border-bottom:1px solid #{@border};font-family:#{@font};">#{esc(v)}</td>)
          end)

        "<tr>#{cells}</tr>"
      end)

    table_shell("<tr>#{head}</tr>#{body}")
  end

  defp lines_table(_), do: ""

  defp table_shell(rows) do
    """
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:8px 0 20px;border:1px solid #{@border};border-radius:12px;border-collapse:separate;overflow:hidden;">
      #{rows}
    </table>
    """
  end

  defp file_list(files) when is_list(files) do
    case Enum.filter(files, &safe_url?(&1.url)) do
      [] -> ""
      safe -> file_section(safe)
    end
  end

  defp file_list(_), do: ""

  defp file_section(files) do
    ~s(<p style="margin:8px 0 8px;color:#{@body_color};font-size:15px;font-weight:500;font-family:#{@font};">Download the full list</p>) <>
      file_rows(files)
  end

  defp file_rows(files) do
    Enum.map_join(files, "", fn f ->
      if safe_url?(f.url) do
        """
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 0 8px;border:1px solid #{@border};border-radius:12px;">
          <tr>
            <td style="padding:12px 14px;color:#{@body_color};font-size:14px;font-family:#{@font};">#{esc(f.name)}</td>
            <td align="right" style="padding:12px 14px;"><a href="#{esc(f.url)}" style="color:#{@forest};font-size:14px;font-weight:500;text-decoration:underline;font-family:#{@font};">Download</a></td>
          </tr>
        </table>
        """
      else
        ""
      end
    end)
  end

  defp small_note(nil), do: ""

  defp small_note(note) do
    ~s(<p style="margin:8px 0 0;color:#{@muted};font-size:12px;line-height:1.5;font-family:#{@font};">#{esc(note)}</p>)
  end

  defp signoff(lines) when is_list(lines) and lines != [] do
    ~s(<p style="margin:24px 0 0;color:#{@body_color};font-size:15px;line-height:1.65;font-family:#{@font};">#{Enum.map_join(lines, "<br>", &esc/1)}</p>)
  end

  defp signoff(_), do: ""

  defp cta_button(nil), do: ""

  defp cta_button(%{} = cta) do
    label = Map.get(cta, :label)
    url = Map.get(cta, :url)

    if safe_url?(url) do
      """
      <div style="margin:28px 0 8px;">
        <a href="#{esc(url)}" style="display:inline-block;padding:13px 28px;border-radius:12px;background-color:#{@forest};color:#{@bg};font-size:15px;font-weight:600;line-height:1.4;text-decoration:none;text-align:center;border:1px solid #{@evergreen};font-family:#{@font};">
          #{esc(label)}
        </a>
      </div>
      """
    else
      ""
    end
  end

  defp fallback_link(nil), do: ""

  defp fallback_link(%{} = cta) do
    url = Map.get(cta, :url)

    if safe_url?(url) do
      """
      <div style="margin-top:28px;padding:18px 20px;border:1px solid #{@border};border-radius:12px;background-color:#{@stone};font-size:12px;color:#{@muted};line-height:1.5;font-family:#{@font};">
        <p style="margin:0 0 8px;font-weight:500;color:#{@body_color};">Button not working?</p>
        <p style="margin:0 0 8px;">Copy and paste this secure link into your browser:</p>
        <p style="margin:0;word-break:break-all;"><a href="#{esc(url)}" style="color:#{@forest};font-weight:500;text-decoration:underline;">#{esc(url)}</a></p>
      </div>
      """
    else
      ""
    end
  end

  defp safe_url?(url) when is_binary(url) do
    trimmed = String.trim(url)
    unwrapped = String.replace(trimmed, "[TOKEN]", "")

    cond do
      String.starts_with?(unwrapped, "//") ->
        false

      String.starts_with?(unwrapped, "/") ->
        true

      URI.parse(unwrapped).scheme in ["http", "https"] ->
        true

      String.starts_with?(trimmed, "[TOKEN]") and String.ends_with?(trimmed, "[TOKEN]") and
          URI.parse(unwrapped).scheme == nil ->
        true

      true ->
        false
    end
  rescue
    _ -> false
  end

  defp safe_url?(_), do: false

  defp esc(nil), do: ""

  defp esc(value) do
    value
    |> to_string()
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
  end
end
