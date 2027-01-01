defmodule Bezgelor.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      releases: releases()
    ]
  end

  # One release runs the whole server: the portal (website), the auth, realm and world servers
  # and the health API, which pull in the rest of the umbrella. bezgelor_dev (packet capture for
  # development) is left out. Build it with `MIX_ENV=prod mix release` after
  # `mix assets.deploy` in apps/bezgelor_portal; deploy/deploy.sh does both
  # (docs/deploy/README.md). The portal renders docs/community and docs/players at compile
  # time, so build from a checkout that has them.
  defp releases do
    [
      bezgelor: [
        applications: [
          bezgelor_core: :permanent,
          bezgelor_crypto: :permanent,
          bezgelor_data: :permanent,
          bezgelor_db: :permanent,
          bezgelor_events: :permanent,
          bezgelor_module_api: :permanent,
          bezgelor_modules: :permanent,
          bezgelor_mod_xp_rates: :permanent,
          bezgelor_mod_account_achievements: :permanent,
          bezgelor_mod_dungeon_scaling: :permanent,
          bezgelor_mod_rune_broker: :permanent,
          bezgelor_mod_auction_bot: :permanent,
          bezgelor_mod_rulesets: :permanent,
          bezgelor_protocol: :permanent,
          bezgelor_auth: :permanent,
          bezgelor_realm: :permanent,
          bezgelor_world: :permanent,
          bezgelor_api: :permanent,
          bezgelor_bots: :permanent,
          bezgelor_portal: :permanent
        ],
        include_executables_for: [:unix],
        steps: [:assemble, &copy_release_info/1, :tar]
      ]
    ]
  end

  # release_info.json (version, tag, commit, build time and the commits the release contains) is
  # made by deploy/release-info.sh and deploy/build-release.sh before the release is built; it
  # goes into the release's releases/<version>/ directory (the tarball step packs that one, not
  # the release root), where BezgelorWorld.ReleaseInfo reads it. A bare `mix release` without the
  # file still builds; the server then has no release information.
  defp copy_release_info(release) do
    source = Path.join(File.cwd!(), "release_info.json")

    if File.regular?(source) do
      File.cp!(
        source,
        Path.join([release.path, "releases", release.version, "release_info.json"])
      )
    else
      Mix.shell().info("release_info.json not found; the release will not know its commit")
    end

    release
  end

  # Dependencies listed here are available only for this
  # project and cannot be accessed from applications inside
  # the apps folder.
  #
  # Run "mix help deps" for examples and options.
  defp deps do
    []
  end
end
