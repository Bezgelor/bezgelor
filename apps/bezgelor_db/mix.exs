defmodule BezgelorDb.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_db,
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
      extra_applications: [:logger],
      mod: {BezgelorDb.Application, []}
    ]
  end

  # test/support (DataCase and fixtures) is compiled in the test environment, so that
  # the other apps' tests can use it as well.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto_sql, "~> 3.11"},
      {:postgrex, "~> 0.18"},
      # JSON (map) columns, e.g. quest progress
      {:jason, "~> 1.4"},
      # Encrypted TOTP secrets (BezgelorDb.Vault), shared by the portal and the auth server
      {:cloak, "~> 1.1"},
      {:telemetry, "~> 1.0"},
      {:bezgelor_crypto, in_umbrella: true},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_module_api, in_umbrella: true}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      # Seeds: roles, permissions and the realm list (idempotent).
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      # A test world (INSTANCE_DISPOSABLE=1) on a database that is not its own stops before these
      # change anything (BezgelorDb.DisposableGuard); for every other node the guard is a no-op.
      "ecto.migrate": ["bezgelor.disposable_guard", "ecto.migrate"],
      "ecto.rollback": ["bezgelor.disposable_guard", "ecto.rollback"],
      "ecto.drop": ["bezgelor.disposable_guard", "ecto.drop"],
      # Create and migrate this checkout's test database first.
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end
