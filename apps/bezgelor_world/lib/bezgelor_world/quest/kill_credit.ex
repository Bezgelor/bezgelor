defmodule BezgelorWorld.Quest.KillCredit do
  @moduledoc """
  How much of a "dynamic" kill objective one kill is worth: tougher creatures give more.

  A kill objective with a count above 1 (`BezgelorWorld.Quest.Info.dynamic?/1`) keeps its
  progress in per mille, and the client shows it as a percentage. Retail did not count every
  kill the same: a kill is worth the creature's XpMultiplier (UnitProperty2 131, from its
  Creature2Difficulty, ArcheType and Tier: Fodder 0.2, Minion 0.3, Grunt 0.5, Challenger 1.0,
  Superior 1.75, Prime 3.2, ..., or its own value in Creature2OverrideProperties):

      XpMultiplier / count

  of the objective, rounded up to a whole percent. So a Challenger counts as one of the count, a Superior as more and a
  Minion as less.

  Retail evidence, the tracker after each kill in recordings:

    * "Mind the Mines, Scrap the Scrab" (Quest2 5593, objective 8248, count 4): a Scrab Striker (Challenger, 1.0) gives
      25%, and the fourth completes the step (https://www.youtube.com/watch?v=XWMzPIfFyZQ&t=45, 2015;
      https://www.youtube.com/watch?v=4UHJH34Y1OU&t=90 and https://www.youtube.com/watch?v=uu4avnomefU&t=101, 2016).
    * "Stasis, Interrupted" (objective 15907, count 8): a Megatech Battlebot (Challenger) gives 13%, and the eighth
      completes the step: 12.5%, rounded up (the same three recordings).
    * "Fire and Brimstone" (Quest2 5609, objective 8287, count 6): a Minion (0.3) 5%, a Challenger 17%, a Superior
      (1.75) 30% (https://www.youtube.com/watch?v=XWMzPIfFyZQ&t=606).

  Other recordings show more for a kill, by the factor of that player's own experience. In one of 2018
  (https://www.youtube.com/watch?v=lUd2ca8XRo8&t=1140) each kill of "Fire and Brimstone" pays half its experience again as
  rest experience, and the shares are 1.5 times the plain ones: 12% for a Grunt, 45% for a Superior, 25% for a Challenger. In
  "Toxin Feeders" (Quest2 5347, count 10) a kill paid twice the plain experience and gave 20%
  (https://www.youtube.com/watch?v=JaUbqyEfnLE, 2016). A player without such a factor has the plain share in 2017 too
  ("Reporting for Duty", https://www.youtube.com/watch?v=MaH7jzQ8p-4&t=140). "Choppin' Down Stumpkins" (Quest2 4029,
  count 5, https://youtu.be/a_QvfqBTmHo?t=1308) has 3.75 times the plain 6% and 10%. Raised experience does not raise the
  credit here (docs/design/designed-values.md).

  That a creature's own value counts here is taken from its kill experience and its weight in a
  Combat challenge, where retail recordings show it (`BezgelorWorld.CreatureProperties`), and from a Carbine
  developer's statement that a kill's quest credit follows the experience it pays
  (docs/research/2026-10-12-quest-audit.md, B13).

  A step whose recording shows another worth has it (`@recorded`): a Snowshadow Saboteur of "Spy Hunter" (Quest2 5075, objective
  7306, count 5) gives half of the step to who kills him alone (https://youtu.be/hVUE_kVAb2I?t=833, 2018; about 12% in 2014,
  https://youtu.be/NuFSMnbOvRQ?t=270). In the recording of 2018 a kill also paid 2.5 times the plain experience.

  A creature with no XpMultiplier (difficulty 0, critters, 0 of its own) counts as before: one kill
  is `1/count`. So does a kill for the hidden tally of "Eaten!" (3297, QuestObjective 7943, 4 mammodins), which the player
  never sees as a percentage: in a recording of the quest (https://youtu.be/-DUw6GjDXHQ?t=1495) four of them die, and
  Scout Furlo is in the fourth (`BezgelorWorld.Scripts.Swallowed`); by weight one Behemoth or Flattener, or two
  Tramplers, would fill the tally.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties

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
  Always at least 10, at most 1000.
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
  `weight / count`, rounded up to a whole percent (a hair above a whole number counts as that
  number, for float error), at least 10 and at most 1000.
  """
  @spec weight_permille(number(), pos_integer()) :: pos_integer()
  def weight_permille(weight, count) when weight > 0 and count > 0 do
    percent = (weight * 100 / count - 1.0e-6) |> Float.ceil() |> trunc()
    min(max(percent, 1), 100) * 10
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
