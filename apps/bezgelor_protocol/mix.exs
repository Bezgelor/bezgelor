defmodule BezgelorProtocol.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_protocol,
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

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {BezgelorProtocol.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:ranch, "~> 2.1"},
      {:hammer, "~> 6.2"},
      # The test world's handoff calls to live (BezgelorProtocol.Handoff.Client)
      {:req, "~> 0.7"},
      # Req.Plug (the test world's handoff calls in tests) needs :plug in the code path when req compiles
      {:plug, "~> 1.16", only: :test},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_crypto, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},
      {:bezgelor_db, in_umbrella: true},
      {:bezgelor_events, in_umbrella: true},
      {:bezgelor_module_api, in_umbrella: true},
      # Property-based testing for packet fuzzing
      {:stream_data, "~> 1.0", only: [:test, :dev]}
    ]
  end
end
