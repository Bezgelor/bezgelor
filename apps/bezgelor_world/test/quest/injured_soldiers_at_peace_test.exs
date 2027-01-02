defmodule BezgelorWorld.Quest.InjuredSoldiersAtPeaceTest do
  @moduledoc """
  "Not On My Watch" (7667 Dominion, 8057 Exile; GitHub 1554, player reports 2076 and 3578): the
  injured the player is sent to help could be hurt by the player, and fought back.

  The step "Help ... up" (14204 / 14576) is an ActivateEntity step, which counts a kill too, so its
  units were kill targets although they are Friendly To All (Faction2 219). The same quests have a
  hidden TalkToTargetGroup step on the same units (14376 / 14578): people to talk to, not to kill.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{ObjectiveRules, Relations}
  alias BezgelorWorld.Script.Registry

  @dominion 166
  @exile 167
  # Injured Soldiers (7667) and Injured Troopers (8057).
  @injured [38_065, 38_176, 38_178, 40_727, 40_728, 40_729]

  defp creature(id) do
    {:ok, creature} = Store.get_creature_full(id)
    %{type: :creature, creature_id: id, faction: creature.factionId}
  end

  defp player(faction), do: %{type: :player, faction: faction, reputation: %{}}

  test "no player can hurt the injured, whichever side they are on" do
    for id <- @injured, faction <- [@dominion, @exile] do
      assert creature(id).faction == 219
      refute Faction.kill_target?(id), "#{id} is a kill target"
      refute Faction.units_hostile?(player(faction), creature(id)), "#{faction} may hurt #{id}"
    end
  end

  # The script of the quest (`Scripts.NotOnMyWatch`) counts the injured itself: one is helped once it is at the
  # station, and the talk with it goes with that. No event alone does either step.
  test "talking to one counts by the quest's script alone, and so does a kill" do
    for {id, help, talk} <- [{38_176, 14_204, 14_376}, {40_728, 14_576, 14_578}] do
      groups = MapSet.new(Relations.target_groups(id))

      for objective_id <- [help, talk] do
        {:ok, row} = Store.get(:quest_objectives, objective_id)

        objective = %{
          id: objective_id,
          type: row.type,
          data: row.data,
          flags: row.flags,
          count: row.count,
          target_group: row.targetGroupIdRewardPane
        }

        assert Registry.owned_objective?(objective_id)
        refute ObjectiveRules.matches?(objective, {:interact, id}, groups)
        refute ObjectiveRules.matches?(objective, {:kill, id}, groups)
      end
    end
  end

  test "Friendly To All units a quest does ask the player to kill can still be fought" do
    # Purifiers Mark I and II ("Eliminate the Purifiers", 4828). (Not the listening devices of 5074, which go
    # by the Covert-A-Tron alone, covert_a_tron_test.exs, nor Ric Longshanks of 5257, whom the quest talks to.)
    for id <- [21_009, 21_571] do
      assert creature(id).faction == 219
      assert Faction.kill_target?(id), "#{id} is no kill target"
      assert Faction.units_hostile?(player(@exile), creature(id)), "#{id} can't be fought"
    end
  end
end
