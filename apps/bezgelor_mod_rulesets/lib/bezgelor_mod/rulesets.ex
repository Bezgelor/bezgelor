defmodule BezgelorMod.Rulesets do
  @moduledoc """
  Rulesets: rules a player takes on for one character, for the rest of its way. Nobody has one without asking for it, and
  a server offers none until one is turned on. The rulesets are in `BezgelorMod.Rulesets.Ruleset`; the
  specification is issue #2308.

  | Ruleset | In short | Ends |
  |---|---|---|
  | Hardcore | One life; trade, group and valuable mail only with its own kind | at the first death |
  | Slow & Steady | Less experience from kills, and a death costs some | at level 50 |
  | Exhaustion | No rested experience | at level 50 |
  | Vagrant | Grey and white gear without runes | at level 50 |
  | Lunatic | No experience at all; milestones instead | never |
  | Trial of Heroism | Experience only from kills three levels above, and from quests | at level 48 |
  | Boaring Adventure | From level 6, experience only from boar-adjacent wildlife | at level 50 |
  | Together Forever | In a fellowship, experience from kills only with every member near | at level 50 |

  How it is put together:

    * `Ruleset`: what each one is called and says; `Rules`: what it does, pure functions for the filters and checks.
    * `Store`: the module's own process. Every change of a run goes through it, and it keeps the active runs in a table
      in memory, which is all the filters and checks read.
    * `Runs`: the database (schema `mod_rulesets`); `Rewards` and `Milestones`: what is given, and for what.
    * `Command`: `/c ruleset`; `FellowshipCommand`: `/c fellowship`, with `Fellowships` in the database.

  Whatever happens to a run, the character keeps its levels, its items and the rewards it has. Turning the module off
  suspends every rule; taking a ruleset off offer stops new characters only.
  """

  use Bezgelor.Module,
    id: :rulesets,
    name: "Rulesets",
    version: "1.2.0",
    hook_api: "~> 1.2",
    summary:
      "Opt-in rulesets for new characters: Hardcore, Slow & Steady, Vagrant, Lunatic and more."

  alias Bezgelor.Hooks

  alias Bezgelor.Hooks.{
    CharacterDeleted,
    CharacterLevelUp,
    MayEquip,
    MayInstallRune,
    MayInteract,
    PlayerDeath,
    PlayerLogin,
    QuestCompleted,
    ReputationChanged,
    RestAccrual,
    XpAward,
    ZoneExplored
  }

  alias BezgelorMod.Rulesets.{
    Beasts,
    Command,
    FellowshipCommand,
    Milestones,
    Rewards,
    Rules,
    Ruleset,
    Store
  }

  @doc "The module's id."
  def id, do: :rulesets

  @doc "What the module API is called with: the module and its settings now."
  @spec ctx() :: Bezgelor.Module.Api.ctx()
  def ctx, do: %{module: id(), settings: settings_now()}

  @doc "The settings now, with the default for each that is not there."
  @spec settings_now() :: map()
  def settings_now, do: with_defaults(Hooks.settings(id()))

  @impl true
  def hooks do
    [
      filter: [xp_award: 40, player_death: 50, rest_accrual: 50],
      check: [may_equip: 50, may_install_rune: 50, may_interact: 50],
      event: [
        :player_login,
        :character_level_up,
        :character_deleted,
        :player_death,
        :quest_completed,
        :zone_explored,
        :reputation_changed
      ]
    ]
  end

  @impl true
  def settings do
    offers =
      for ruleset <- Ruleset.all() do
        {Ruleset.offer_key(ruleset.id),
         [type: :boolean, default: false, doc: "Offer #{ruleset.name} to new characters"]}
      end

    rewards =
      for ruleset <- Ruleset.all(), ruleset.rewards != nil do
        {Ruleset.rewards_key(ruleset.id),
         [
           type: :string,
           default: ruleset.rewards,
           doc:
             "Rewards of #{ruleset.name}: #{ruleset.reward_keys}, as in 50=title:78,item:77729; " <>
               "parted by semicolons, an amount as in item:77729x2"
         ]}
      end

    combined =
      for ruleset <- Ruleset.all(), ruleset.with != [] do
        {Ruleset.combined_key(ruleset.id),
         [
           type: :string,
           default: ruleset.combined_rewards,
           doc:
             "More rewards of #{ruleset.name} for a character that has #{Ruleset.names(ruleset.with)} as well"
         ]}
      end

    offers ++
      [
        join_level: [
          type: :integer,
          default: 3,
          min: 1,
          max: 50,
          doc: "The highest level at which a character can take on a ruleset (Lunatic: level 1)"
        ],
        hardcore_level_range: [
          type: :integer,
          default: 5,
          min: 0,
          max: 50,
          doc:
            "How many levels apart Hardcore characters may be to trade, group and send valuables"
        ],
        hardcore_leave_minutes: [
          type: :integer,
          default: 10,
          min: 0,
          max: 1_440,
          doc: "Minutes until leaving Hardcore takes effect; a death before that still counts"
        ],
        slow_kill_share: [
          type: :float,
          default: 0.5,
          min: 0.0,
          max: 1.0,
          doc: "Slow & Steady: the share of a kill's experience that is given"
        ],
        slow_death_share: [
          type: :float,
          default: 0.05,
          min: 0.0,
          max: 1.0,
          doc: "Slow & Steady: the share of the level's experience a death costs"
        ],
        lunatic_quests: [
          type: :integer,
          default: 100,
          min: 1,
          max: 5_000,
          doc: "Lunatic: how many different quests make the quest milestone"
        ],
        lunatic_zones: [
          type: :integer,
          default: 11,
          min: 1,
          max: 14,
          doc: "Lunatic: how many open-world zones make the exploration milestone"
        ],
        fellowship_size: [
          type: :integer,
          default: 5,
          min: 2,
          max: 20,
          doc: "Together Forever: how many characters a fellowship has room for"
        ],
        fellowship_absent_days: [
          type: :integer,
          default: 14,
          min: 1,
          max: 365,
          doc: "Together Forever: days away after which the founder can remove a member"
        ]
      ] ++ rewards ++ combined
  end

  @impl true
  def commands do
    [
      {"ruleset", "Rules you can take on for a new character"},
      {"fellowship", "Your companions of the ruleset Together Forever"}
    ]
  end

  @impl true
  def command("ruleset", args, caller), do: Command.run(args, caller)
  def command("fellowship", args, caller), do: FellowshipCommand.run(args, caller)

  @impl true
  def migrations_path, do: Application.app_dir(:bezgelor_mod_rulesets, "priv/migrations")

  def child_spec(_opts), do: Store.child_spec([])

  # -- Filters: what the rules change, read from memory only ------------------------------------------

  @impl true
  def filter(:xp_award, %XpAward{} = award, ctx) do
    id = award.character_id

    asked = %{
      hunted?: &Beasts.hunted?(&1, Store.side(id)),
      together?: fn -> Rules.together?(Store.awaited(id), XpAward.near(award)) end
    }

    Rules.xp(award, Store.active(id), settings(ctx), asked)
  end

  def filter(:player_death, %PlayerDeath{} = death, ctx),
    do: Rules.death(death, Store.active(death.character_id), settings(ctx))

  def filter(:rest_accrual, %RestAccrual{} = rest, _ctx),
    do: Rules.rest(rest, Store.active(rest.character_id))

  # -- Checks: what the rules refuse -------------------------------------------------------------------

  @impl true
  def check(:may_equip, %MayEquip{} = item, _ctx),
    do: Rules.equip(item, Store.active(item.character_id))

  def check(:may_install_rune, %MayInstallRune{} = item, _ctx),
    do: Rules.install_rune(Store.active(item.character_id))

  # A fellowship can always group, whatever Hardcore says: its members stay together when one of them falls.
  def check(:may_interact, %MayInteract{} = deal, ctx) do
    if deal.kind == :group and Store.mates?(deal.character_id, deal.other_character_id) do
      :ok
    else
      Rules.interact(
        deal,
        Store.active(deal.character_id),
        Store.active(deal.other_character_id),
        settings(ctx)
      )
    end
  end

  # -- Events: what is written down, in the module's own process ----------------------------------------

  @impl true
  def handle_event(:player_login, %PlayerLogin{} = event, state) do
    Rewards.settle(event.character_id, event.level)
    Command.greet(event.character_id)
    {:ok, state}
  end

  def handle_event(:character_level_up, %CharacterLevelUp{} = event, state) do
    Rewards.settle(event.character_id, event.level)
    {:ok, state}
  end

  def handle_event(:player_death, %PlayerDeath{} = death, state) do
    if Rules.fall?(death, Store.active(death.character_id)), do: Store.fall(death)
    {:ok, state}
  end

  def handle_event(:character_deleted, %CharacterDeleted{} = event, state) do
    Store.deleted(event.character_id, event.level)
    {:ok, state}
  end

  def handle_event(:quest_completed, %QuestCompleted{} = event, state) do
    Milestones.quest(event.character_id, event.quest_id)
    {:ok, state}
  end

  def handle_event(:zone_explored, %ZoneExplored{} = event, state) do
    Milestones.zone(event.character_id, event.map_zone_id)
    {:ok, state}
  end

  def handle_event(:reputation_changed, %ReputationChanged{} = event, state) do
    Milestones.reputation(event.character_id, event.faction_id, event.standing)
    {:ok, state}
  end

  # The registry hands over the whole set; a test or a call before the first enable may not.
  defp settings(%{settings: %{hardcore_level_range: _} = settings}), do: settings
  defp settings(_ctx), do: settings_now()

  defp with_defaults(%{hardcore_level_range: _, rewards_together_forever: _} = settings),
    do: settings

  defp with_defaults(settings),
    do: Map.merge(Bezgelor.Module.Settings.defaults(settings()), settings)
end
