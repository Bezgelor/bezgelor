defmodule BezgelorWorld.Quest.KillCredit do
  @moduledoc """
  How much of a "dynamic" kill objective one kill is worth: tougher creatures give more.

  A kill objective with a count above 1 (`BezgelorWorld.Quest.Info.dynamic?/1`) keeps its
  progress in per mille, and the client shows it as a percentage. Retail did not count every
  kill the same: a kill is worth the creature's XpMultiplier (UnitProperty2 131, from its
  Creature2Difficulty, ArcheType and Tier: Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0,
  Superior 1.75, Prime 3.2, ..., or its own value in Creature2OverrideProperties):

      XpMultiplier / (0.27 * count)

  of the objective, rounded up to per mille.

  Retail evidence:

    * "Choppin' Down Stumpkins" (Quest2 4029, objective 5287, count 5), a recording
      (https://youtu.be/a_QvfqBTmHo?t=1308): a Pinewrath Barktooth (Minion, 0.3) gives 22%, a
      Pinewrath Trunksplitter (Grunt, 0.5) 37%; 0.3 / 1.35 and 0.5 / 1.35.
    * "Burn It Down" (Quest2 4667, objective 7823, count 6), observed by a community tester: a
      Dominion Front Gunner (Challenger, 1.0) gives about 62%; 1.0 / 1.62 = 61.7%.
    * "Skywatch Must Hold" (Quest2 4733, objective 6538, count 6), the same tester: a Stormwing
      Warrior (Minion, 0.3) 18%, a Stormwing Eviscerator (Grunt, 0.5) 32%; 18.5% and 30.9%.
    * The ratio of two ranks in one objective is the XpMultiplier ratio, not the cluster weight
      (`clusterContributionValueDifficulty`, Challenger 0.8): in "Indigenous Intelligence"
      (Quest2 3668, objective 4791, count 5) a Skeech Scratcher (Challenger) gave 40% and a Skeech
      Diviner (Minion) 12%, and on an older patch 17% and 5%, both 1.0 : 0.3. Its scale (100% =
      2.5) does not fit 0.27 per count. Open.

  The scale 0.27 per count is fitted to the first quest and holds for the next two. Designed value: docs/design/
  designed-values.md, Quests, "Tougher creatures advance kill objectives more".

  That a creature's own value counts here is taken from its kill experience and its weight in a
  Combat challenge, where retail recordings show it (`BezgelorWorld.CreatureProperties`), and from a Carbine
  developer's statement that a kill's quest credit follows the experience it pays
  (docs/research/2026-10-12-quest-audit.md, B13).

  A step whose recording shows another worth has it (`@recorded`): a Snowshadow Saboteur of "Spy Hunter" (Quest2 5075, objective
  7306, count 5) gives half of the step to who kills him alone (https://youtu.be/hVUE_kVAb2I?t=833, 2018; about 12% in 2014,
  https://youtu.be/NuFSMnbOvRQ?t=270).

  A creature with no XpMultiplier (difficulty 0, critters, 0 of its own) counts as before: one kill
  is `1/count`. So does a kill for the hidden tally of "Eaten!" (3297, QuestObjective 7943, 4 mammodins), which the player
  never sees as a percentage: in a recording of the quest (https://youtu.be/-DUw6GjDXHQ?t=1495) four of them die, and
  Scout Furlo is in the fourth (`BezgelorWorld.Scripts.Swallowed`); by weight one Behemoth or Flattener, or two
  Tramplers, would fill the tally.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties

  # The XpMultiplier that is one of the objective's count (1.35 / 5 in Down Stumpkins).
  @weight_per_count 0.27
  # UnitProperty2 131, XpMultiplier.
  @xp_multiplier 131
  # Tallies of kills, whatever was killed.
  @plain_tallies [7943]

  # {objective, creature} => the per mille of the step one kill gives in a recording.
  @recorded %{{7306, 21_599} => 500}

  @doc "Does every kill for QuestObjective `objective_id` count the same, whatever the creature's rank?"
  @spec plain_tally?(non_neg_integer()) :: boolean()
  def plain_tally?(objective_id), do: objective_id in @plain_tallies

  @doc """
  The per mille one kill of `creature_id` adds to the dynamic objective `objective`, or nil
  when the creature has no XpMultiplier or the objective is one of `@plain_tallies`: the caller then counts the kill as
  `1/count`.
  Always at least 1, at most 1000.
  """
  @spec permille(map(), non_neg_integer()) :: pos_integer() | nil
  def permille(%{id: id}, _creature_id) when id in @plain_tallies, do: nil

  def permille(%{id: id}, creature_id) when is_map_key(@recorded, {id, creature_id}),
    do: @recorded[{id, creature_id}]

  def permille(%{count: count}, creature_id) when is_integer(count) and count > 1 do
    case weight(creature_id) do
      weight when weight > 0 -> weight_permille(weight, count)
      _ -> nil
    end
  end

  def permille(_objective, _creature_id), do: nil

  @doc """
  The per mille a kill of XpMultiplier `weight` (> 0) adds to a dynamic objective of `count`:
  `weight / (0.27 * count)`, rounded up (a hair below the next whole number counts as that
  number, for float error), at least 1 and at most 1000.
  """
  @spec weight_permille(number(), pos_integer()) :: pos_integer()
  def weight_permille(weight, count) when weight > 0 and count > 0 do
    (weight * 1000 / (@weight_per_count * count) - 1.0e-6)
    |> Float.ceil()
    |> trunc()
    |> max(1)
    |> min(1000)
  end

  @doc "Kills of XpMultiplier `weight` that complete a dynamic objective of `count`."
  @spec kills_needed(number(), pos_integer()) :: pos_integer()
  def kills_needed(weight, count) do
    permille = weight_permille(weight, count)
    div(1000 + permille - 1, permille)
  end

  @doc "The XpMultiplier (UnitProperty2 131) of `creature_id`; 0.0 if unknown or of difficulty 0."
  @spec weight(non_neg_integer()) :: float()
  def weight(creature_id) do
    # Difficulty 0 has no Creature2Difficulty row: the property would fall back to its plain
    # default (1.0), so such a creature has no weight and counts as `1/count`.
    case Store.get(:creatures, creature_id) do
      {:ok, %{difficulty_id: d}} when is_integer(d) and d > 0 ->
        CreatureProperties.property(creature_id, 1, @xp_multiplier) / 1

      _ ->
        0.0
    end
  end
end
