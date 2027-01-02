defmodule BezgelorWorld.Quest.TalkedToUnitsTest do
  @moduledoc """
  A unit that a TalkTo step of a quest names does not count when killed for an ActivateEntity step of the same quest
  (GitHub #2905, report 3403). "Find the Lopp Groomsmen" (5539, QuestObjective 8307) names the groomsmen 24119-24122 by
  TargetGroup 6249; the hidden, required steps 8239-8242 talk to one each. A kill counted for 8307, so a player could
  attack the groomsmen, and the talk step stayed open.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{ObjectiveRules, Relations}

  @groomsmen [24_119, 24_120, 24_121, 24_122]
  @lopp_friendly 363
  @exile 167
  @dominion 166

  defp objective(id) do
    {:ok, row} = Store.get_quest_objective(id)

    %{
      id: id,
      type: row.type,
      data: Map.get(row, :data) || 0,
      target_group: Map.get(row, :targetGroupIdRewardPane) || 0,
      count: row.count,
      flags: Map.get(row, :flags) || 0
    }
  end

  defp counts?(objective_id, kind, unit),
    do:
      ObjectiveRules.matches?(
        objective(objective_id),
        {kind, unit},
        Relations.target_groups(unit)
      )

  test "a groomsman's death finds nobody, a talk does his own step" do
    for {unit, step} <- Enum.zip(@groomsmen, 8_239..8_242) do
      refute counts?(8_307, :kill, unit), "the death of #{unit} counted"
      assert counts?(step, :interact, unit), "the talk to #{unit} did not count for #{step}"
    end
  end

  test "neither faction can hurt a groomsman" do
    for unit <- @groomsmen, faction <- [@exile, @dominion] do
      refute Faction.kill_target?(unit)

      refute Faction.units_hostile?(
               %{type: :player, faction: faction},
               %{type: :creature, faction: @lopp_friendly, creature_id: unit}
             ),
             "#{unit} can be attacked by faction #{faction}"
    end
  end

  test "another step with such a unit still counts a talk" do
    refute counts?(10_291, :kill, 30_547)
    assert counts?(10_291, :interact, 30_547)
  end

  test "the Game Show Host of The Intern (8872) counts neither for a kill nor for the talk alone: his answers do" do
    refute counts?(8_872, :kill, 26_210)
    refute counts?(8_872, :interact, 26_210)
    refute Faction.kill_target?(26_210)
  end

  test "the Formbot of On Record (13589) counts neither for a kill nor for the talk alone: its answers do" do
    refute counts?(13_589, :kill, 35_876)
    refute counts?(13_589, :interact, 35_876)
    refute Faction.kill_target?(35_876)
  end

  test "a unit the quest also has killed stays a kill target" do
    # "The Face of Justice" (6591): confront Pyrius Octavian (16170), then bring him to justice (KillCreature 10256).
    assert counts?(10_256, :kill, 51_440)
    assert counts?(16_170, :kill, 51_440)
    assert Faction.kill_target?(51_440)
  end

  test "the kill targets go by the step: a script's own step names none, a step that says defeat names its unit" do
    # Raving Ravenok's catch (12876) is its script's; The Focus of Air's 7169 is Sera Melfield's escort.
    refute Faction.kill_target?(33_483)
    refute Faction.kill_target?(19_720)

    # "Defeat the Augmented Kevo" (13670, 13899) is its script's too: he is fought because his faction, 1064, is hostile.
    refute Faction.kill_target?(36_265)
    for side <- [166, 167], do: assert(Faction.disposition(1064, side) == :hostile)

    # "Defeat Mercenary Arkos in Wildvine Sanctum" (9252), "Defeat ... at the Forgotten Arena" (17908).
    for {step, unit} <- [{9_252, 33_767}, {17_908, 56_948}] do
      assert counts?(step, :kill, unit), "the death of #{unit} did not count for #{step}"
      assert Faction.kill_target?(unit)
    end
  end
end
