defmodule BezgelorModuleApi.MixProject do
  use Mix.Project

  # What a server module is and how the game calls it: `Bezgelor.Module` (the behaviour), the
  # hook payload structs and `Bezgelor.Hooks` (the dispatch the game calls). No processes and no
  # modules of its own: a module depends on this app, the game calls into it, and the registry
  # (apps/bezgelor_modules) fills the dispatch table. Design: docs/modules/README.md.
  def project do
    [
      app: :bezgelor_module_api,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.16",
      start_permanent: Mix.env() == :prod,
      deps: [{:telemetry, "~> 1.0"}, {:bezgelor_core, in_umbrella: true}]
    ]
  end

  def application, do: [extra_applications: [:logger]]
end
