defmodule BezgelorWorld.Quest.SylvanTestOfCourageTest do
  @moduledoc """
  "Sylvan Test of Courage" (7024), in the Den of Courage under the Sylvan Glade: meet Consort Yaenna
  (12829), "Commune with the Stone of Courage" (12831, optional), kill Spirit Guardian Bohumir (12886),
  and a hidden, required "Use Stone of Courage" (13142). Both stone steps are SucceedCSI on the Stone
  of Courage 33558 (captured spawn on its marker, WorldLocation2 25858).

  The stone's Creature2 row ties it to objective index 2 (`questAnimStateId` 7024,
  `questAnimObjectiveIndex` 2, uiFlags 0xAF): the client offers its activate spell only while the
  kill of Bohumir is open (FUN_1405a8b30 -> FUN_140550c00: objective 2 not complete and active).
  Bohumir's designed spawn stood on the den's marker from the start, so a player who killed him
  first could never use the stone, and the hidden step kept the quest open (player report 2513:
  12831 and 13142 at 0/1 after the meeting and the kill).

  Bohumir is now shown only once the stone has been used and while his kill is open: Prerequisite
  13084 (IsObjectiveActive 7024 index 2 and QuestObjective 7024 index 3 complete).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, VisibilityGates}

  @quest 7024
  @stone 33_558
  @guardian 33_560
  @yaenna 33_222

  defp log(objectives, state \\ 1),
    do: QuestLog.new([%{id: @quest, state: state, objectives: objectives}])

  # Bohumir (unit 0), the stone (unit 1) and Yaenna (unit 2) in the den.
  defp zone,
    do: %{
      creatures: %{
        0 => %{entity: %{creature_id: @guardian}},
        1 => %{entity: %{creature_id: @stone}},
        2 => %{entity: %{creature_id: @yaenna}}
      }
    }

  defp guardian_hidden?(log),
    do: MapSet.member?(VisibilityGates.hidden(zone(), VisibilityGates.index(zone()), log), 0)

  defp player(objectives),
    do: %{character: %{id: nil, level: 9}, quests: log(objectives), guid: 1}

  defp quest(player), do: Enum.find(QuestLog.active(player.quests), &(&1.id == @quest))

  describe "Spirit Guardian Bohumir (33560) comes after the stone" do
    test "after meeting Yaenna, before the stone is used, he is not shown" do
      assert guardian_hidden?(log([1, 0, 0, 0]))
    end

    test "once the stone is used he is shown, for the kill" do
      refute guardian_hidden?(log([1, 1, 0, 1]))
    end

    test "with the quest achieved, handed in or not taken he is not shown" do
      assert guardian_hidden?(log([1, 1, 1, 1], 2))
      assert guardian_hidden?(log([1, 1, 1, 1], 3))
      assert guardian_hidden?(QuestLog.new())
    end

    test "with the switch off he is shown as before" do
      Application.put_env(:bezgelor_world, :step_gates_off, [@guardian])
      on_exit(fn -> Application.delete_env(:bezgelor_world, :step_gates_off) end)
      refute guardian_hidden?(log([1, 0, 0, 0]))
    end
  end

  # GitHub #4348: he stood beside Yaenna, 47 m from the stone.
  test "Bohumir appears at the stone" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)

    place = fn id ->
      assert [%{position: [x, y, z]}] = Enum.filter(defs, &(&1.creature_id == id))
      {x, y, z}
    end

    {x, y, z} = place.(@guardian)
    {sx, sy, sz} = place.(@stone)

    assert :math.sqrt((x - sx) ** 2 + (z - sz) ** 2) < 6.0
    assert abs(y - sy) < 1.0
  end

  describe "the stone" do
    test "the client's gate: the stone is offered only while the kill is open" do
      assert QuestLog.objective_active?(log([1, 0, 0, 0]), @quest, 2)
      refute QuestLog.objective_active?(log([1, 0, 1, 0]), @quest, 2)
    end

    test "using it, then killing Bohumir, achieves the quest" do
      {player, _out} = PlayerQuests.activated(player([1, 0, 0, 0]), @stone, {:unit, 1})
      {player, _out} = PlayerQuests.activated(player, @stone, {:unit, 1})
      assert %{state: 1, objectives: [1, 1, 0, 1]} = quest(player)
      refute guardian_hidden?(player.quests)

      {player, _out} = PlayerQuests.creature_killed(player, @guardian)
      assert %{state: 2} = quest(player)
    end

    test "the stone and Yaenna keep their own gates" do
      assert VisibilityGates.gate(@stone) == nil
      assert VisibilityGates.gate(@yaenna) == 12_902
    end
  end
end
