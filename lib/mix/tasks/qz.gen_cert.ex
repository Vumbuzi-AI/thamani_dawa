defmodule Mix.Tasks.Qz.GenCert do
  @shortdoc "Generates a self-signed QZ Tray signing certificate"

  @moduledoc """
  Generates the private key and certificate QZ Tray uses to trust print
  requests.

      mix qz.gen_cert [--out .qz] [--days 3650] [--cn "Thamani Dawa"]

  Keep `private-key.pem` on the server only. Copy `digital-certificate.txt`
  to each Windows station as `override.crt` in the QZ Tray install folder.
  """

  use Mix.Task

  @impl true
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [out: :string, days: :integer, cn: :string])
    out = opts[:out] || ".qz"
    days = Integer.to_string(opts[:days] || 3650)
    cn = opts[:cn] || "Thamani Dawa"
    key = Path.join(out, "private-key.pem")
    cert = Path.join(out, "digital-certificate.txt")

    if File.exists?(key), do: Mix.raise("#{key} already exists; remove it to regenerate")

    File.mkdir_p!(out)

    {output, status} =
      System.cmd(
        "openssl",
        ~w(req -x509 -newkey rsa:2048 -nodes -sha256 -days #{days} -keyout #{key} -out #{cert}) ++
          ["-subj", "/CN=#{cn}"],
        stderr_to_stdout: true
      )

    if status != 0, do: Mix.raise("openssl failed:\n#{output}")

    File.chmod!(key, 0o600)
    Mix.shell().info("Wrote #{key} (server only) and #{cert} (copy to stations as override.crt)")
  end
end
