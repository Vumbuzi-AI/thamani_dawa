defmodule ThamaniDawa.Release do
  @moduledoc """
  Tasks for the packaged release, where Mix is not available.

  `rel/overlays/bin/server` runs `migrate/0` before starting the app, so every
  deploy applies pending migrations and stops if one fails. It never seeds.
  """
  @app :thamani_dawa

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
