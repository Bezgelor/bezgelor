defmodule BezgelorWorld.PublicEvent.Rewards do
  @moduledoc """
  Rewards for public events and challenges. Neither the client tables nor
  NexusForever give them (the retail server's reward tables are unknown).

  Public events are **designed** as a quest of a given Quest2Difficulty at the
  player's level, with the quest formulas the server already uses
  (`BezgelorWorld.Quest.Info`, NexusForever `GetRewardExperience` /
  `GetRewardMoney`):

      xp      = Quest2Difficulty.xpMultiplier x XpPerLevel[level].baseQuestXpPerLevel
      credits = level ^ GameFormula[530].datafloat0 x Quest2Difficulty.cashRewardMultiplier

  cut off to a whole number (a quest's credits are rounded; no source shows either for events).

  Public events, by reward tier: no medal (participation) as difficulty 2
  (half a normal quest), bronze 3 (a normal quest), silver 4, gold 5 (twice a
  normal quest).

  Challenges pay for each medal as retail recordings show: money and experience by the challenge's own level
  (`medal_amounts/3`, `Challenge.level/1`) and reputation with the zone's faction (`medal_reputations/3`), but no gear:
  none of the medals recorded in 2018 gave an item.

  An open-world event has a level of its own, and pays a member at most as one 4 levels above it
  (`pay_level/2`).

  Experience goes out with ExpReason PublicEvent (17: the client's
  `CombatFloater.CodeEnumExpReason` order, counted from Load = 0 as Cheat = 1,
  KillCreature = 2 and Quest = 3 are).
  """

  alias BezgelorData.{ExpeditionLoot, Store}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Loot.PrimeCopy
  alias BezgelorWorld.Progress.Reputation

  @exp_reason_public_event 17
  @credits 1

  @event_difficulty %{0 => 2, 1 => 3, 2 => 4, 3 => 5}

  # The money of each medal, in 1/8 copper x level^2 for a minute of the time limit, by the number of medals: together 16.
  @medal_money %{1 => [16], 2 => [4, 12], 3 => [1, 3, 12]}
  # The experience of bronze by level, in tens, as read from recordings; silver gives 2 and gold 3 times as much.
  @medal_xp [{1, 0}, {5, 2}, {8, 3}, {11, 4}, {13, 6}, {15, 7}, {21, 13}, {23, 20}, {25, 20}, {37, 39.27}]
  # Every amount read up to this level is in whole tens (37 gave 392, 785 and 1178).
  @medal_xp_tens_to 25
  # Above the last of them no recording was found: this times level^2, in tens, which meets that one.
  @medal_xp_above 39.27 / (37 * 37)

  # The reputation of bronze, whatever the level; silver gives 2 and gold 3 times as much.
  @medal_reputation 150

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

  @doc """
  Reward actions for medal `tier` (1-3) of challenge `info` (`Challenge.info/1`), paid when it is reached. The chat says
  its money before its experience (the recordings). `player_level` counts for a challenge with no level of its own,
  `player_faction` is the player's base faction (166 or 167).
  """
  @spec for_medal(map(), 1..3, pos_integer(), non_neg_integer() | nil) :: [tuple()]
  def for_medal(info, tier, player_level, player_faction) do
    {xp, credits} = medal_amounts(info, tier, player_level)
    reputations = medal_reputations(info.zone_id, tier, player_faction)

    if(credits > 0, do: [{:medal_currency, @credits, credits}], else: []) ++
      for({faction, amount} <- reputations, do: {:reputation, faction, amount}) ++
      if(xp > 0, do: [{:xp, xp, @exp_reason_public_event}], else: [])
  end

  @doc """
  `{xp, copper}` of medal `tier` alone. Money: bronze of three medals gives minutes of the time limit x level^2 / 8,
  silver 3 and gold 12 times that; with fewer medals each gives more (`@medal_money`). Each amount is then cut to whole
  copper. It meets every amount read from 27 recorded challenges. Experience: 1, 2 and 3 times `@medal_xp`, between two
  levels in proportion, cut to a whole number.
  """
  @spec medal_amounts(map(), 1..3, pos_integer()) :: {non_neg_integer(), non_neg_integer()}
  def medal_amounts(%{id: id, tiers: tiers}, tier, player_level) do
    level = Challenge.level(id) || max(player_level || 1, 1)
    part = @medal_money |> Map.fetch!(length(tiers)) |> Enum.at(tier - 1)
    # (Minutes in thousandths: 2:40 as 2.666 gives Capital Trash, 710, the 0, 0 and 3 copper of its recording.)
    {trunc(tier * bronze_xp(level)), div(div(Challenge.duration_ms(id), 60) * level * level * part, 8_000)}
  end

  defp bronze_xp(level) do
    case Enum.split_while(@medal_xp, fn {at, _} -> at <= level end) do
      {_, []} ->
        10 * @medal_xp_above * level * level

      {below, [{to, more} | _]} ->
        {from, tens} = List.last(below)
        tens = tens + (more - tens) * (level - from) / (to - from)
        10 * if level <= @medal_xp_tens_to, do: round(tens), else: tens
    end
  end

  @doc """
  The reputations of medal `tier` alone for a player of `player_faction` (166 or 167): 150, 300 or 450 with the faction
  of the challenge's zone (`Challenge.medal_faction/2`), if it has one, and the main faction's share of it, as a
  quest's (`Reputation.with_main_share/2`).
  """
  @spec medal_reputations(non_neg_integer() | nil, 1..3, non_neg_integer() | nil) ::
          [{non_neg_integer(), pos_integer()}]
  def medal_reputations(zone_id, tier, player_faction) do
    case Challenge.medal_faction(zone_id, player_faction) do
      nil -> []
      faction -> Reputation.with_main_share([{faction, tier * @medal_reputation}], player_faction)
    end
  end

  # Gear (F5 loot: open-world drops near the level, usable by the class):
  # {chance of a quality-3 (good) item, chance it is quality 4 (excellent)
  # instead}, by tier.
  @event_gear %{0 => {0.0, 0.0}, 1 => {0.0, 0.0}, 2 => {0.25, 0.0}, 3 => {1.0, 0.2}}

  @doc """
  A gear item for the reward of a public event, by tier, from the
  loot framework's open-world gear (`BezgelorWorld.Loot.Roller.gear_item/5`):
  `[{:item, item_id, 1}]` or `[]`. Its item level is an ordinary creature's, except in a raid or at a Prime level
  (`place`, `BezgelorWorld.Loot.Place.of_reward/2`).
  """
  @spec loot(:event, 0..3, pos_integer(), BezgelorData.Loot.looter(), (-> float()), :world | :uncapped) :: [tuple()]
  def loot(:event, tier, level, looter, rand \\ &:rand.uniform/0, place \\ :world) do
    {p, upgrade} = Map.get(@event_gear, min(tier, 3), {0.0, 0.0})

    if p > 0 and rand.() < p do
      quality = if rand.() < upgrade, do: 4, else: 3
      profile = %BezgelorWorld.Loot.Profile{level: max(level || 1, 1), place: place}

      case BezgelorWorld.Loot.Roller.gear_item(profile, quality, BezgelorWorld.Loot.Config.get(), List.wrap(looter), rand) do
        %{id: id} -> [{:item, id, 1}]
        _ -> []
      end
    else
      []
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

  defp actions(difficulty_id, level), do: amounts(quest_like(difficulty_id, level))

  defp amounts({xp, credits}) do
    if(xp > 0, do: [{:xp, xp, @exp_reason_public_event}], else: []) ++
      if(credits > 0, do: [{:currency, @credits, credits}], else: [])
  end
end
