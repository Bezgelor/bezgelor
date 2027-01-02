defmodule BezgelorWorld.Scripts.UnstableAccelerite do
  @moduledoc """
  "Unstable Accelerite" (6485, Dominion, Deradune): the crystal the player picks up makes them run. Reports 1439
  and 1873: picking it up gave no speed.

  What the client tables give (derived):

    * the first step, "Pick up the Unstable Accelerite" (objective 10177), is a use of Creature2 29576; the second,
      "Get the Unstable Accelerite to Bloodfire Village before it explodes" (10030, EnterZone 484), has a limit of
      60 s (maxTimeAllowedMS) and ends at the village's border: 491 m from the crystal (WorldLocation2 23130) on the
      straight line to the marker (22816), 464 m at the nearest point. A player runs 7 m/s, 420 m in that time;
    * Spell4 33830 "Q6485 - Accelerite Buff" lasts 10 s: move speed (property 100) x3, JumpHeight (129) x2 and
      SlowFallMultiplier (180) x2. 10 s at x3 and 50 s at a run make 560 m, so one buff is enough;
    * the crystal's activate spell is the shared 31722 "Generic Quest Spell - 2 sec Activate" (an Activate effect
      alone), and no row of any table casts 33830. Retail's server script did.

  Ours (docs/design/designed-values.md, "The accelerite crystal's speed"): when the pick-up step is done the player
  casts 33830 on itself, once. It hangs on the quest's step, not on 31722, which other quests' units share.
  """
  use BezgelorWorld.Script, quest: 6485

  @quest 6485
  # Objective 10177, "Pick up the Unstable Accelerite".
  @pick_up_index 0
  @accelerite_buff 33_830

  @impl true
  def on_objective_update(%{guid: guid}, @quest, @pick_up_index, progress, _ctx)
      when is_integer(progress) and progress >= 1,
      do: [{:apply_aura, guid, @accelerite_buff}]

  def on_objective_update(_player, _quest_id, _index, _progress, _ctx), do: :ok
end
