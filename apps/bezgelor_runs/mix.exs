defmodule BezgelorRuns.MixProject do
  use Mix.Project

  # The feed of runs (docs/design/run-feed.md): what happens in dungeons, expeditions and world boss
  # fights, in a feed that clients read while it is played. The zone takes notes (`Bezgelor.Runs.Notes`)
  # and hands them over once a tick; everything else happens in this app's own processes.
  #
  # Its own app, between bezgelor_data and bezgelor_world, for the same reasons as
  # bezgelor_events: it starts before any zone, and it fails alone.
  def project do
    [
      app: :bezgelor_runs,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.16",
      elixirc_paths: elixirc_paths(Mix.env()),
      test_ignore_filters: [~r{^test/support/}],
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto],
      mod: {Bezgelor.Runs.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:telemetry, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:req, "~> 0.7"},
      {:ecto_sql, "~> 3.11"},
      {:postgrex, "~> 0.18"},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},
      {:bezgelor_db, in_umbrella: true}
    ]
  end

  defp aliases do
    [
      test: [
        "ecto.create -r BezgelorDb.Repo --quiet",
        "ecto.migrate -r BezgelorDb.Repo --quiet",
        "test"
      ]
    ]
  end
end
