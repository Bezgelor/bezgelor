defmodule BezgelorWorld.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_world,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: [
        # Create and migrate this checkout's test database first.
        test: ["ecto.create -r BezgelorDb.Repo --quiet", "ecto.migrate -r BezgelorDb.Repo --quiet", "test"]
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  # The protocol app compiles its own test/support (the client oracle helper) in the
  # test environment, so a dependent app only needs its own; compiling it here too
  # redefines the modules.
  defp elixirc_paths(:test), do: ["lib", "test/support"]

  defp elixirc_paths(_), do: ["lib"]

  def application do
    [
      extra_applications: [:logger],
      mod: {BezgelorWorld.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:bezgelor_protocol, in_umbrella: true},
      {:bezgelor_db, in_umbrella: true},
      {:bezgelor_events, in_umbrella: true},
      {:bezgelor_module_api, in_umbrella: true},
      {:bezgelor_modules, in_umbrella: true, only: :test},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:stream_data, "~> 1.0", only: [:test, :dev]}
    ]
  end
end
