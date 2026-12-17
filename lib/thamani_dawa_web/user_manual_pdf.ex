defmodule ThamaniDawaWeb.UserManualPdf do
  @moduledoc "Renders the current portal manual in an isolated temporary directory."

  alias ThamaniDawaWeb.UserManual

  def render(portal) when portal in [:manufacturer, :distributor] do
    directory = Path.join(System.tmp_dir!(), "td-manual-#{System.unique_integer([:positive])}")
    File.mkdir_p!(directory)

    try do
      sections =
        portal
        |> UserManual.sections()
        |> Enum.map(fn section ->
          if section[:terms] do
            Map.update!(section, :terms, fn terms -> Enum.map(terms, &Tuple.to_list/1) end)
          else
            section
          end
        end)

      File.write!(Path.join(directory, "#{portal}.json"), Jason.encode!(sections))
      script = Application.app_dir(:thamani_dawa, "priv/manuals/render.py")
      python = System.get_env("TD_MANUAL_PYTHON", "python3")

      case System.cmd(python, [script, directory, Atom.to_string(portal)], stderr_to_stdout: true) do
        {_, 0} -> File.read(Path.join(directory, "#{portal}.pdf"))
        {output, _} -> {:error, output}
      end
    rescue
      error -> {:error, Exception.message(error)}
    after
      File.rm_rf!(directory)
    end
  end
end
