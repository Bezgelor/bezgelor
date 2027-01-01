defmodule Mix.Tasks.Bezgelor.Gen.Module do
  @shortdoc "Generates a skeleton server module"

  @moduledoc """
  Generates `apps/bezgelor_mod_<name>`: a module with one filter (`xp_award`), one event handler (`market_traded`),
  a settings schema, a migration, a test and a README.

      mix bezgelor.gen.module my_bonus

  `name` is lower case letters, digits and underscores. The task writes only the new app and prints the two lines
  that connect it: its entry in `config/modules.exs` and its place in the release of the root `mix.exs`. Run
  `mix bezgelor.module.check my_bonus` once they are in.
  """

  use Mix.Task

  @impl true
  def run([name]) do
    unless name =~ ~r/^[a-z][a-z0-9_]*$/ do
      Mix.raise(
        "the name must be lower case letters, digits and underscores, starting with a letter"
      )
    end

    root = umbrella_root()
    app = "bezgelor_mod_#{name}"
    dir = Path.join([root, "apps", app])
    if File.exists?(dir), do: Mix.raise("#{dir} exists already")

    for {path, template} <- files(name) do
      target = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(target))
      File.write!(target, render(template, name))
      Mix.shell().info("* creating apps/#{app}/#{path}")
    end

    Mix.shell().info("""

    Connect it:

      config/modules.exs   #{name}: [app: :#{app}, module: #{module_name(name)}],
      mix.exs (release)    #{app}: :permanent

    Then: mix bezgelor.module.check #{name}
    """)
  end

  def run(_), do: Mix.raise("usage: mix bezgelor.gen.module <name>")

  @doc false
  def module_name(name), do: "BezgelorMod." <> Macro.camelize(name)

  defp umbrella_root do
    case Mix.Project.umbrella?() do
      true -> File.cwd!()
      false -> Path.expand("../..", File.cwd!())
    end
  end

  defp render(template, name) do
    template
    |> String.replace("__MOD__", module_name(name))
    |> String.replace("__APPMOD__", "BezgelorMod" <> Macro.camelize(name))
    |> String.replace("__APP__", "bezgelor_mod_#{name}")
    |> String.replace("__ID__", name)
    |> String.replace("__TITLE__", name |> String.replace("_", " ") |> String.capitalize())
  end

  @mix ~S'''
  defmodule __APPMOD__.MixProject do
    use Mix.Project

    def project do
      [
        app: :__APP__,
        version: "0.1.0",
        build_path: "../../_build",
        config_path: "../../config/config.exs",
        deps_path: "../../deps",
        lockfile: "../../mix.lock",
        elixir: "~> 1.16",
        start_permanent: Mix.env() == :prod,
        deps: [{:bezgelor_module_api, in_umbrella: true}, {:bezgelor_core, in_umbrella: true}]
      ]
    end

    def application, do: [extra_applications: [:logger]]
  end
  '''

  @module ~S'''
  defmodule __MOD__ do
    @moduledoc """
    __TITLE__: a skeleton module. It adds `bonus_percent` to the experience of kills and counts the trades it hears of.
    """

    use Bezgelor.Module,
      id: :__ID__,
      name: "__TITLE__",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "What this module does, in one sentence."

    alias Bezgelor.Hooks.{MarketTraded, XpAward}

    @impl true
    def hooks, do: [filter: [xp_award: 50], event: [:market_traded]]

    @impl true
    def settings do
      [
        bonus_percent: [
          type: :integer,
          default: 0,
          min: 0,
          max: 100,
          doc: "Extra experience for kills, in percent"
        ]
      ]
    end

    # A filter is pure and fast: no process calls, no database, no logging per call.
    @impl true
    def filter(:xp_award, %XpAward{reason: 2} = award, %{settings: %{bonus_percent: percent}})
        when percent > 0 do
      %{
        award
        | amount: round(award.amount * (100 + percent) / 100),
          modifiers: [{:__ID__, 1 + percent / 100} | award.modifiers]
      }
    end

    def filter(:xp_award, award, _ctx), do: award

    # An event handler runs in the module's own process; it returns its next state.
    @impl true
    def handle_event(:market_traded, %MarketTraded{}, state),
      do: {:ok, Map.update(state, :trades, 1, &(&1 + 1))}

    @impl true
    def migrations_path, do: Application.app_dir(:__APP__, "priv/migrations")
  end
  '''

  @test ~S'''
  defmodule __MOD__Test do
    use ExUnit.Case, async: true

    alias Bezgelor.Hooks.{Fixtures, MarketTraded, XpAward}

    @mod __MOD__

    defp run(award, settings) do
      defaults = Bezgelor.Module.Settings.defaults(@mod.settings())
      @mod.filter(:xp_award, award, %{settings: Map.merge(defaults, settings)})
    end

    test "it is a module and declares what it uses" do
      assert Bezgelor.Module.module?(@mod)
      assert [filter: [xp_award: _], event: [:market_traded]] = @mod.hooks()
      assert Version.match?(Bezgelor.Hooks.api_version(), Bezgelor.Module.info(@mod).hook_api)
    end

    test "with no bonus a kill is left alone" do
      for award <- Fixtures.payloads(:xp_award), do: assert(run(award, %{}) == award)
    end

    test "a bonus raises a kill and records itself, a GM grant is left alone" do
      bonus = run(XpAward.new(100, 2), %{bonus_percent: 50})
      assert %XpAward{amount: 150, modifiers: [__ID__: 1.5]} = bonus
      award = XpAward.new(100, 1)
      assert run(award, %{bonus_percent: 50}) == award
    end

    test "it counts the trades it hears of" do
      [trade] = Fixtures.payloads(:market_traded)
      assert {:ok, %{trades: 1}} = @mod.handle_event(:market_traded, trade, %{})
      other = %MarketTraded{kind: :trade, item_id: 1}
      assert {:ok, %{trades: 3}} = @mod.handle_event(:market_traded, other, %{trades: 2})
    end
  end
  '''

  @migration ~S'''
  defmodule __MOD__.Migrations.CreateSeen do
    use Ecto.Migration

    # Runs in the Postgres schema `mod___ID__`, never in a core table.
    def change do
      create table(:__ID___seen) do
        add(:kind, :string, null: false)
        add(:count, :integer, null: false, default: 0)
      end
    end
  end
  '''

  @readme ~S'''
  # __TITLE__

  A Bezgelor server module.

  * `lib/bezgelor_mod/__ID__.ex`: the module. `hooks/0` says what it uses, `settings/0` what an owner may change.
  * `priv/migrations`: its own tables, in the Postgres schema `mod___ID__`.
  * `mix bezgelor.module.check __ID__` before you ship it.

  See `docs/modules/README.md` and `docs/modules/authoring.md`.
  '''

  defp files(name) do
    [
      {"mix.exs", @mix},
      {"lib/bezgelor_mod/#{name}.ex", @module},
      {"test/#{name}_test.exs", @test},
      {"test/test_helper.exs", "ExUnit.start()\n"},
      {"priv/migrations/20260101000000_create_#{name}_seen.exs", @migration},
      {"README.md", @readme}
    ]
  end
end
