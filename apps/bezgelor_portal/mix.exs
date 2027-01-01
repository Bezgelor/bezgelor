defmodule BezgelorPortal.MixProject do
  use Mix.Project

  def project do
    [
      app: :bezgelor_portal,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      # community_docs renders docs/community into priv/community_docs (after the Elixir compiler)
      compilers: [:phoenix_live_view] ++ Mix.compilers() ++ [:community_docs],
      listeners: [Phoenix.CodeReloader],
      # Without line numbers and in the order of the texts, the template changes only when a text does.
      gettext: [write_reference_line_numbers: false, sort_by_msgid: :case_sensitive]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {BezgelorPortal.Application, []},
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
      # Phoenix
      {:phoenix, "~> 1.8.3"},
      {:phoenix_ecto, "~> 4.6"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.1.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:phoenix_live_dashboard, "~> 0.8"},
      {:ecto_psql_extras, "~> 0.8"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      # HTTP client (the Discord link, BezgelorPortal.Discord); already in the umbrella's lock
      {:req, "~> 0.7"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:peep, "~> 6.0"},

      # Umbrella dependencies (all servers must be listed to start them)
      {:bezgelor_db, in_umbrella: true},
      {:bezgelor_events, in_umbrella: true},
      {:bezgelor_crypto, in_umbrella: true},
      {:bezgelor_auth, in_umbrella: true},
      {:bezgelor_realm, in_umbrella: true},
      {:bezgelor_world, in_umbrella: true},
      {:bezgelor_bots, in_umbrella: true},
      {:bezgelor_data, in_umbrella: true},

      # Authentication & Security
      {:nimble_totp, "~> 1.0"},
      {:cloak_ecto, "~> 1.3"},
      {:eqrcode, "~> 0.1.10"},

      # Email
      {:swoosh, "~> 1.17"},
      {:gen_smtp, "~> 1.0"},
      {:hackney, "~> 4.0"},

      # Rate limiting
      {:hammer, "~> 6.2"},

      # Observability
      {:orion, "~> 1.0"},

      # Public docs pages: docs/community/*.md rendered to HTML at compile time
      {:earmark, "~> 1.4"}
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
      setup: ["deps.get", "assets.setup", "assets.build"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind bezgelor_portal", "esbuild bezgelor_portal"],
      "assets.deploy": [
        "tailwind bezgelor_portal --minify",
        "esbuild bezgelor_portal --minify",
        "phx.digest"
      ],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"],
      # Create and migrate this checkout's test database first.
      test: ["ecto.create -r BezgelorDb.Repo --quiet", "ecto.migrate -r BezgelorDb.Repo --quiet", "test"]
    ]
  end
end
