defmodule ThamaniDawa.MixProject do
  use Mix.Project

  def project do
    [
      app: :thamani_dawa,
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      hex: [
        # cloak 1.1.4 and cloak_ecto 1.3.0 are the newest releases and both are
        # flagged. Neither applies here: `ThamaniDawa.Vault` configures only
        # `Cloak.Ciphers.AES.GCM` (the advisory is about AES.CTR), and no field
        # uses `Cloak.Ecto.PBKDF2`. Drop these entries when upstream ships a fix.
        ignore_advisories: ["CVE-2026-95105", "CVE-2026-94206"]
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {ThamaniDawa.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.8"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:bcrypt_elixir, "~> 3.0"},
      {:ex_gtin, "~> 1.1.0"},
      {:eqrcode, "~> 0.2.0"},
      {:nimble_csv, "~> 1.2"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:phosphor_live_view, "~> 2.1"},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.16"},
      {:req, "~> 0.5"},
      {:oban, "~> 2.18"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:yaml_elixir, "~> 2.13"},
      {:mdex, "~> 0.15.1"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:cloak, "~> 1.1"},
      {:cloak_ecto, "~> 1.3"},
      {:scrivener_ecto, "~> 2.7"},
      {:scrivener, "~> 2.7"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": [
        "compile",
        "tailwind thamani_dawa",
        "esbuild thamani_dawa",
        "esbuild docs"
      ],
      "assets.deploy": [
        "tailwind thamani_dawa --minify",
        "esbuild thamani_dawa --minify",
        "esbuild docs --minify",
        "phx.digest"
      ],
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        # Must match CI, which runs `--check-formatted`. Plain `format` rewrites
        # files in place and so can never fail, letting drift reach CI unnoticed.
        # Run `mix format` yourself when this step fails.
        "format --check-formatted",
        "credo --strict",
        "test"
      ]
    ]
  end
end
