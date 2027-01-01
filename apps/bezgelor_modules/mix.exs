defmodule BezgelorModules.MixProject do
  use Mix.Project

  # The module registry: reads config/modules.exs, enables modules per realm, holds their settings and
  # builds the dispatch table `Bezgelor.Hooks` reads. The modules themselves (apps under modules/) are
  # umbrella apps named by the manifest. Design: docs/modules/README.md.
  def project do
    [
      app: :bezgelor_modules,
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
      extra_applications: [:logger] ++ if(Mix.env() == :test, do: [:ex_unit], else: []),
      mod: {Bezgelor.Modules.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:bezgelor_module_api, in_umbrella: true},
      {:bezgelor_core, in_umbrella: true},
      {:bezgelor_db, in_umbrella: true}
    ] ++ module_deps()
  end

  # config/modules.exs names the module apps; each is an umbrella app compiled in as a dependency.
  defp module_deps do
    manifest = Path.expand("../../config/modules.exs", __DIR__)
    {entries, _} = Code.eval_file(manifest)
    for {_id, opts} <- entries, do: {Keyword.fetch!(opts, :app), in_umbrella: true}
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
