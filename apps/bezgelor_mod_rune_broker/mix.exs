defmodule BezgelorModRuneBroker.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_mod_rune_broker,
      version: "1.0.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.16",
      start_permanent: Mix.env() == :prod,
      deps: [
        {:bezgelor_module_api, in_umbrella: true},
        {:bezgelor_core, in_umbrella: true},
        {:bezgelor_data, in_umbrella: true}
      ]
    ]
  end

  def application, do: [extra_applications: [:logger]]
end
