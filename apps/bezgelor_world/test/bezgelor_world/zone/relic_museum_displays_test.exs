defmodule BezgelorWorld.Zone.RelicMuseumDisplaysTest do
  @moduledoc """
  Issue #1544: "Loftite Crystal Skull does not appear on the museum pedestal". Quest 9136 (Thayd, The Blue
  Horizon Museum, world 51): the pedestal Creature2 53739 ("Relic Quest Obj Q9136") is captured on the museum
  floor at WorldLocation2 42271, and the turn-in leaves nothing standing there, because the displayed skull
  Creature2 53740 ("Relic Quest End Q9136") is never spawned. Each "Relic Quest End" unit has a
  `prerequisiteIdVisibility` gate (quest state), which the server applies to designed spawns
  (`BezgelorWorld.Zone.VisibilityGates.index/1` over the zone's creatures). The generator places it at its
  pedestal, behind the switch `museum_displays`.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  # The Loftite Crystal Skull pedestal, captured at the objective's marker 42271 (creature_spawns.json, world 51).
  @skull_pedestal {4253.442, -664.388, -1661.673}
  # The Illium Tech-Tome pedestal (53610, #964), which the end unit 53612 stands on.
  @tech_tome_pedestal {-3372.154, -1033.205, -1673.113}

  defp at?(spawn, {x, y, z}) do
    {sx, sy, sz} = List.to_tuple(spawn.position)
    :math.sqrt(:math.pow(sx - x, 2) + :math.pow(sy - y, 2) + :math.pow(sz - z, 2)) < 0.05
  end

  defp displays(world, creature_id),
    do: Enum.filter(DesignedSpawns.for_world(world), &(&1.creature_id == creature_id))

  setup do
    on_exit(fn -> Application.delete_env(:bezgelor_world, :museum_displays) end)
    :ok
  end

  test "the Loftite Crystal Skull display (53740) stands on its pedestal in the Blue Horizon Museum (#1544)" do
    assert [skull] = displays(51, 53_740)
    assert at?(skull, @skull_pedestal)
    assert skull.quest_id == 9136
    assert skull.switch == :museum_displays

    # The spawn definition carries the entry's basis as its label; the in-place reading is a guess.
    assert skull.label =~ "unconfirmed"
    assert skull.label =~ ~r/: guess$/

    # The gate that shows it once the quest is turned in (the server applies it to designed spawns).
    assert VisibilityGates.gate(53_740) == 23_854
  end

  test "the Illium Tech-Tome display (53612) stands on its pedestal (#964)" do
    assert [tech] = displays(22, 53_612)
    assert at?(tech, @tech_tome_pedestal)
    assert tech.quest_id == 9092
  end

  test "a display faces as the captured pedestal it stands on (#3225)" do
    # Blue Horizon Museum, world 51: the display and its pedestal (creature_spawns.json).
    pairs = [
      {53_570, 53_434},
      {53_740, 53_739},
      {53_757, 53_756},
      {53_817, 53_816},
      {53_847, 53_838},
      {53_850, 53_848},
      {53_853, 53_877},
      {53_860, 53_859}
    ]

    for {display, pedestal} <- pairs do
      assert [%{rotation: [yaw | _]}] = displays(51, display)

      assert_in_delta yaw,
                      captured_yaw(51, pedestal),
                      0.01,
                      "display #{display} on pedestal #{pedestal}"
    end
  end

  test "in the museum of Illium the displays face the middle of the hall, from both sides (#3225)" do
    # The markers on the pedestals (WorldLocation2 42140, 42208, 42356; 42307, 42355, 42353, 42279).
    for display <- [53_612, 53_704, 53_841] do
      assert [%{rotation: [yaw | _]}] = displays(22, display)
      assert_in_delta yaw, :math.pi() / 2, 0.01
    end

    for display <- [53_814, 53_843, 53_857, 53_824] do
      assert [%{rotation: [yaw | _]}] = displays(22, display)
      assert_in_delta yaw, -:math.pi() / 2, 0.01
    end
  end

  test "the pedestals placed in the museum of Illium face as the relics on them (#3225)" do
    pairs = [
      {53_612, 53_610},
      {53_824, 53_803},
      {53_814, 53_813},
      {53_841, 53_834},
      {53_843, 53_836},
      {53_857, 53_856}
    ]

    for {display, pedestal} <- pairs do
      assert [%{rotation: [yaw | _]}] = displays(22, display)
      assert [%{rotation: [below | _]}] = displays(22, pedestal)
      assert_in_delta below, yaw, 0.01, "pedestal #{pedestal} under display #{display}"
      assert_in_delta abs(below), :math.pi() / 2, 0.01
    end
  end

  defp captured_yaw(world, creature_id) do
    {:ok, zone} = BezgelorData.Store.get_creature_spawns(world)

    [yaw | _] =
      for kind <- [:creature_spawns, :object_spawns, :resource_spawns],
          s <- Map.get(zone, kind, []),
          s[:creature_id] == creature_id,
          do: hd(s.rotation)

    yaw
  end

  # {quest, pedestal, display} of every filled display: the pedestal is the unit the quest's one objective names.
  defp exhibits do
    for {_world, spawns} <- DesignedSpawns.all(), %{switch: :museum_displays} = s <- spawns do
      {:ok, %{objectives: [%{data: pedestal}]}} = Info.get(s.quest_id)
      {s.quest_id, pedestal, s.creature_id}
    end
  end

  defp log(quests) do
    %QuestLog{
      quests:
        Map.new(quests, fn {id, state, progress} ->
          {id,
           %{id: id, state: QuestLog.state(state), flags: 0, objectives: [progress], reset: nil}}
        end)
    }
  end

  # The creatures of a relic a player with this log sees, of its pedestal and its display.
  defp seen(log, pedestal, display) do
    creatures =
      for {id, guid} <- [{pedestal, 1}, {display, 2}],
          into: %{},
          do: {guid, %{entity: %{creature_id: id}, spawn_def: %{}}}

    zone = %{creatures: creatures}
    hidden = VisibilityGates.hidden(zone, VisibilityGates.index(zone), log)
    for {id, guid} <- [{:pedestal, 1}, {:display, 2}], not MapSet.member?(hidden, guid), do: id
  end

  test "each of the 16 relics shows its pedestal or its display, never both" do
    exhibits = exhibits()
    assert length(exhibits) == 16

    for {quest, pedestal, display} <- exhibits do
      seen = &seen(log(&1), pedestal, display)
      assert {quest, seen.([])} == {quest, [:pedestal]}
      assert {quest, seen.([{quest, :accepted, 0}])} == {quest, [:pedestal]}
      assert {quest, seen.([{quest, :achieved, 1}])} == {quest, [:display]}
      assert {quest, seen.([{quest, :completed, 1}])} == {quest, [:display]}
    end
  end

  test "a pedestal the player still has to use stays when another relic's quest opened its display" do
    # 53850's gate (23936) names 9148 beside its own quest 9147.
    assert seen(log([{9148, :completed, 1}, {9147, :accepted, 0}]), 53_848, 53_850) == [
             :pedestal,
             :display
           ]

    assert seen(log([{9148, :completed, 1}, {9147, :completed, 1}]), 53_848, 53_850) == [:display]
  end

  test "the switch museum_displays: false takes the relic displays out and leaves the pedestals" do
    Application.put_env(:bezgelor_world, :museum_displays, false)

    assert displays(51, 53_740) == []
    assert displays(22, 53_612) == []
    assert VisibilityGates.gate(53_739) == nil
    assert VisibilityGates.gate(53_756) == nil
    assert VisibilityGates.gate(53_610) == nil

    # The pedestals stay: they are the Illium fix's placements and are not under this switch.
    assert [_ | _] = displays(51, 53_739) ++ displays(22, 53_610)
  end
end
