defmodule BezgelorApi.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_api,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: [
        # Create and migrate this checkout's test database first.
        test: ["ecto.create -r BezgelorDb.Repo --quiet", "ecto.migrate -r BezgelorDb.Repo --quiet", "test"]
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {BezgelorApi.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, "~> 1.16"},
      {:plug_cowboy, "~> 2.7"},
      {:jason, "~> 1.4"},
      {:bezgelor_world, in_umbrella: true},
      {:bezgelor_runs, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},
      # The realm handoff's two-node test logs in through the real login server (its test client)
      {:bezgelor_auth, in_umbrella: true, only: :test}
    ]
  end
end
