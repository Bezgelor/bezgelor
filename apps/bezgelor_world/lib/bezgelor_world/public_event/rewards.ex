defmodule BezgelorWorld.PublicEvent.Rewards do
  @moduledoc """
  Rewards for public events and challenges. Neither the client tables nor
  NexusForever give them (the retail server's reward tables are unknown), so
  they are **designed** as a quest of a given Quest2Difficulty at the
  player's level, with the quest formulas the server already uses
  (`BezgelorWorld.Quest.Info`, NexusForever `GetRewardExperience` /
  `GetRewardMoney`):

      xp      = Quest2Difficulty.xpMultiplier x XpPerLevel[level].baseQuestXpPerLevel
      credits = level ^ GameFormula[530].datafloat0 x Quest2Difficulty.cashRewardMultiplier

  cut off to a whole number (a quest's credits are rounded; no source shows either for events).

  Public events, by reward tier: no medal (participation) as difficulty 2
  (half a normal quest), bronze 3 (a normal quest), silver 4, gold 5 (twice a
  normal quest). Challenges, by tier achieved: bronze 2, silver 3, gold 4.

  An open-world event has a level of its own, and pays a member at most as one 4 levels above it
  (`pay_level/2`).

  Experience goes out with ExpReason PublicEvent (17: the client's
  `CombatFloater.CodeEnumExpReason` order, counted from Load = 0 as Cheat = 1,
  KillCreature = 2 and Quest = 3 are).
  """

  alias BezgelorData.{ExpeditionLoot, Store}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.PrimeCopy

  @exp_reason_public_event 17
  @credits 1

  @event_difficulty %{0 => 2, 1 => 3, 2 => 4, 3 => 5}
  @challenge_difficulty %{1 => 2, 2 => 3, 3 => 4}

  @doc "ExpReason PublicEvent."
  def exp_reason, do: @exp_reason_public_event

  @doc "Reward actions (`PlayerQuests.reward/2`) for a public event reward tier (0-3) at `level`."
  @spec for_event(0..3, pos_integer()) :: [tuple()]
  def for_event(tier, level), do: actions(Map.fetch!(@event_difficulty, tier), level)

  # Levels above the event's own up to which a member's level counts.
  @levels_above 4

  @doc """
  The level a public event pays a member of `level` at: their own, but at most #{@levels_above} above the event's
  `level` where its definition has one (an open-world event's; `PublicEvent.Definitions.levels/0`). Money, experience
  and gear follow it alike.
  """
  @spec pay_level(pos_integer(), map()) :: pos_integer()
  def pay_level(level, %{level: event_level}) when is_integer(event_level),
    do: min(level, event_level + @levels_above)

  def pay_level(level, _definition), do: level

  @doc "The experience of `for_event/2` alone."
  @spec experience(0..3, pos_integer()) :: [tuple()]
  def experience(tier, level), do: for({:xp, _, _} = xp <- for_event(tier, level), do: xp)

  @doc """
  An event's items and then its currencies, each summed up, as the client's loot chat tells them, a line each: "You receive [Lesser Runecrafting
  Bag]", "You receive 2250 Renown" at the end of Pikefall Expedition (https://www.youtube.com/watch?v=FvQvL8ZhxFo&t=492,
  where the money of the player stays what it was).
  """
  @spec told([tuple()]) :: [tuple()]
  def told(actions) do
    {currencies, others} = Enum.split_with(actions, &match?({:currency, _, _}, &1))

    sums =
      Enum.reduce(currencies, %{}, fn {_, type, amount}, sums ->
        Map.update(sums, type, amount, &(&1 + amount))
      end)

    Enum.map(others, fn
      {:item, id, count} -> {:event_item, id, count}
      {:item, id, count, attrs} -> {:event_item, id, count, attrs}
      other -> other
    end) ++ for({type, amount} <- Enum.sort(sums), do: {:event_currency, type, amount})
  end

  @doc "Reward actions for a challenge completed with `tier` tiers (1-3) at `level`; none for 0."
  @spec for_challenge(0..3, pos_integer()) :: [tuple()]
  def for_challenge(0, _level), do: []
  def for_challenge(tier, level), do: actions(Map.fetch!(@challenge_difficulty, min(tier, 3)), level)

  @doc "`{xp, credits}` of a quest of Quest2Difficulty `difficulty_id` at `level`."
  @spec quest_like(non_neg_integer(), pos_integer()) :: {non_neg_integer(), non_neg_integer()}
  def quest_like(difficulty_id, level) do
    level = max(level || 1, 1)

    with {:ok, difficulty} <- Store.get_quest2_difficulty(difficulty_id) do
      xp =
        case Store.get_xp_per_level(level) do
          {:ok, %{baseQuestXpPerLevel: base}} -> trunc(difficulty.xpMultiplier * base)
          _ -> 0
        end

      credits =
        case Store.get_game_formula(530) do
          {:ok, %{datafloat0: exponent}} -> trunc(:math.pow(level, exponent) * difficulty.cashRewardMultiplier)
          _ -> 0
        end

      {xp, credits}
    else
      _ -> {0, 0}
    end
  end

  # Gear (F5 loot: open-world drops near the level, usable by the class):
  # {chance of a quality-3 (good) item, chance it is quality 4 (excellent)
  # instead}, by tier.
  @event_gear %{0 => {0.0, 0.0}, 1 => {0.0, 0.0}, 2 => {0.25, 0.0}, 3 => {1.0, 0.2}}
  @challenge_gear %{0 => {0.0, 0.0}, 1 => {0.0, 0.0}, 2 => {0.25, 0.0}, 3 => {0.75, 0.1}}

  @doc """
  A gear item for the reward (`:event` or `:challenge`, by tier), from the
  loot framework's open-world gear (`BezgelorWorld.Loot.Roller.gear_item/5`):
  `[{:item, item_id, 1}]` or `[]`. Its item level is an ordinary creature's, except in a raid or at a Prime level
  (`place`, `BezgelorWorld.Loot.Place.of_reward/2`).
  """
  @spec loot(:event | :challenge, 0..3, pos_integer(), BezgelorData.Loot.looter(), (-> float()), :world | :uncapped) :: [tuple()]
  def loot(kind, tier, level, looter, rand \\ &:rand.uniform/0, place \\ :world) do
    {p, upgrade} = Map.get(if(kind == :event, do: @event_gear, else: @challenge_gear), min(tier, 3), {0.0, 0.0})

    if p > 0 and rand.() < p,
      do: gear(if(rand.() < upgrade, do: 4, else: 3), level, looter, rand, place),
      else: []
  end

  @doc "The reward actions of an event's own `end_reward` list (`PublicEvent.Definitions`); `place` as in `loot/6`."
  @spec own([tuple()], pos_integer(), BezgelorData.Loot.looter(), (-> float()), :world | :uncapped) :: [tuple()]
  def own(rewards, level, looter, rand, place \\ :world) do
    Enum.flat_map(rewards, fn
      {:gear, quality} -> gear(quality, level, looter, rand, place)
      other -> [other]
    end)
  end

  defp gear(quality, level, looter, rand, place) do
    profile = %BezgelorWorld.Loot.Profile{level: max(level || 1, 1), place: place}

    case BezgelorWorld.Loot.Roller.gear_item(profile, quality, BezgelorWorld.Loot.Config.get(), List.wrap(looter), rand) do
      %{id: id} -> [{:item, id, 1}]
      _ -> []
    end
  rescue
    _ -> []
  end

  # Item level of an expedition's own items on veteran, for now at every Prime level (`Loot.PrimeCopy`).
  @expedition_level 65

  @doc """
  The item of a finished veteran expedition, at any Prime level: one of the expedition's own that the looter can equip
  (`BezgelorData.ExpeditionLoot`), each as likely, whatever the medal. `kind` is the content the event completes
  (`Quest.ContentSteps.content_kind/2`) and `instance` the zone's. `[{:item, item_id, 1, attrs}]`, or `[]` for
  everything else: the reward is `loot/6`'s then.
  """
  @spec expedition_item(
          atom() | nil,
          0..3,
          non_neg_integer(),
          map() | nil,
          BezgelorData.Loot.looter(),
          (-> float())
        ) :: [tuple()]
  def expedition_item(
        :expedition,
        tier,
        world_id,
        %{difficulty: difficulty},
        looter,
        rand
      )
      when tier >= 1 do
    with :veteran <- Rules.difficulty_name(difficulty),
         [_ | _] = items <- ExpeditionLoot.items_for(world_id, looter),
         %{id: id} = Enum.at(items, trunc(rand.() * length(items))),
         {:ok, attrs} <- PrimeCopy.attrs(id, @expedition_level, rand) do
      [{:item, id, 1, attrs}]
    else
      _ -> []
    end
  end

  def expedition_item(_kind, _tier, _world_id, _instance, _looter, _rand), do: []

  defp actions(difficulty_id, level) do
    {xp, credits} = quest_like(difficulty_id, level)

    if(xp > 0, do: [{:xp, xp, @exp_reason_public_event}], else: []) ++
      if(credits > 0, do: [{:currency, @credits, credits}], else: [])
  end
end
