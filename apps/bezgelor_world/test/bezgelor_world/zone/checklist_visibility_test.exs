defmodule BezgelorWorld.Zone.ChecklistVisibilityTest do
  @moduledoc """
  A unit whose Creature2 visibility prerequisite reads its own checklist bit (prerequisite type 94)
  goes from the view of the player whose progress has that bit set (`Zone.VisibilityGates`).

  The Trapped Scanbot (25036) of "When the Gooing Gets Tough" (5697) has `prerequisiteIdVisibility`
  9918: its bit in objective 0 clear, and 5697 neither achieved (2) nor completed (3). The client does
  not apply a visibility prerequisite itself, so the server does not send a freed scanbot to the player
  who freed it. Type 94 as the client reads it (WildStar64.exe 1.7.8.16042, 0x14049f5b0): the unit's
  QuestChecklistIdx (+0x35f8) in the progress of objective `value` of quest `objectId`; a quest the
  player does not have reads as clear.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.VisibilityGates

  @scanbot 25_036
  @gooing 5697
  @scanbot_gate 9918

  defp unit(creature_id, idx),
    do: %{entity: %{creature_id: creature_id}, spawn_def: %{quest_checklist_idx: idx}}

  # Three scanbots, bits 0, 1 and one without an index of its own (sent as 0).
  defp zone,
    do: %{creatures: %{1 => unit(@scanbot, 0), 2 => unit(@scanbot, 1), 3 => unit(@scanbot, nil)}}

  defp log(state, checklist),
    do:
      QuestLog.new([
        %{id: @gooing, state: state, flags: 2, objectives: [1], checklist: checklist}
      ])

  test "the scanbot's gate reads its own bit and is applied per unit; the creature has no other gate" do
    assert VisibilityGates.checklist_gate(@scanbot) == @scanbot_gate
    assert VisibilityGates.gate(@scanbot) == nil
    assert VisibilityGates.checklist_index(zone()) == %{@scanbot => @scanbot_gate}
  end

  test "a gate on another unit's bit, one that shows a unit once done, or one with other conditions stays out" do
    # Q5917 Archaeologist (26308): its gate reads a bit of objective 1, which other units count.
    assert VisibilityGates.checklist_gate(26_308) == nil

    # Power Conduit Alpha World (45720, Q8785): an OR with a bit that must be set; read whole (`@whole_gates`).
    assert VisibilityGates.checklist_gate(45_720) == nil
    # Field Journal Page (48500, Q7752): its gate holds a condition the server does not read.
    assert VisibilityGates.checklist_gate(48_500) == nil
  end

  test "the freed scanbot goes, the others stay; nothing goes for a player without the quest" do
    gates = VisibilityGates.checklist_index(zone())

    assert VisibilityGates.checklist_hidden(zone(), gates, log(1, %{0 => 0b10})) ==
             MapSet.new([2])

    assert VisibilityGates.checklist_hidden(zone(), gates, log(1, %{0 => 0b01})) ==
             MapSet.new([1, 3])

    assert VisibilityGates.checklist_hidden(zone(), gates, QuestLog.new([])) == MapSet.new()
    # Achieved: 9918 shows none of them any more.
    assert VisibilityGates.checklist_hidden(zone(), gates, log(2, %{0 => 0b01})) ==
             MapSet.new([1, 2, 3])
  end

  test "type 94 is read only with the unit's index; without it the condition stays unhandled" do
    set = log(1, %{0 => 0b01})

    refute Prerequisite.met?(@scanbot_gate, %{quests: set, checklist_idx: 0})
    assert Prerequisite.met?(@scanbot_gate, %{quests: set, checklist_idx: 1})
    # An index of 32 or more (255 is "none") is never set.
    assert Prerequisite.met?(@scanbot_gate, %{quests: set, checklist_idx: nil})
    assert Prerequisite.met?(@scanbot_gate, %{quests: QuestLog.new([]), checklist_idx: 0})
    refute Prerequisite.met?(@scanbot_gate, %{quests: QuestLog.new([])})
  end

  # A Soulcore Purifier Hologram (26167) stands on a Soulcore Purifier (26168), which "Deactivate
  # Soulcore Purifiers" (5850, objective 0) counts. The hologram's gate (8896) reads that objective's
  # bit and its own index: in the capture each hologram has its purifier's index (7 of 7).
  @hologram 26_167
  @purifier 26_168
  @purifiers 5850

  defp placed(creature_id, idx, position),
    do: %{
      entity: %{creature_id: creature_id, position: position},
      spawn_def: %{quest_checklist_idx: idx}
    }

  defp purifiers(bits),
    do:
      QuestLog.new([
        %{id: @purifiers, state: 1, flags: 2, objectives: [1], checklist: %{0 => bits}}
      ])

  test "a unit standing on a unit its gate's objective counts follows that unit's bit" do
    zone = %{
      creatures: %{
        1 => placed(@purifier, 2, {0.0, 0.0, 0.0}),
        2 => placed(@purifier, 5, {40.0, 0.0, 0.0}),
        3 => placed(@hologram, 0, {4.0, 0.0, 0.0}),
        4 => placed(@hologram, 0, {44.0, 1.0, 0.0})
      }
    }

    assert VisibilityGates.follower_gate(@hologram) == 8896
    assert VisibilityGates.follower_gate(@scanbot) == nil
    gates = VisibilityGates.checklist_index(zone)
    assert gates[{:unit, 3}] == {8896, 2}
    assert gates[{:unit, 4}] == {8896, 5}

    assert VisibilityGates.checklist_hidden(zone, gates, purifiers(0b100)) == MapSet.new([3])

    assert VisibilityGates.checklist_hidden(zone, gates, purifiers(0b100_100)) ==
             MapSet.new([3, 4])

    assert VisibilityGates.checklist_hidden(zone, gates, purifiers(0b1)) == MapSet.new()
  end

  test "followers are paired only when every one of them stands on such a unit" do
    zone = %{
      creatures: %{
        1 => placed(@purifier, 2, {0.0, 0.0, 0.0}),
        3 => placed(@hologram, 0, {4.0, 0.0, 0.0}),
        4 => placed(@hologram, 1, {60.0, 0.0, 0.0})
      }
    }

    refute zone
           |> VisibilityGates.checklist_index()
           |> Map.keys()
           |> Enum.any?(&match?({:unit, _}, &1))
  end

  # "Secure Leaking Soulrot Canisters" (7913, objective 1) counts the canisters (38164), which the
  # zone numbers 0 to 10 (the capture gives them all 0); the soulrot spray over each (39035, gate
  # 15210 on the same bit) keeps the capture's 0, so it takes its canister's index.
  test "in Wilderrun each soulrot spray follows the canister it stands on" do
    {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(22)

    zone = %{
      creatures:
        defs
        |> Enum.with_index()
        |> Map.new(fn {d, i} ->
          {i, placed(d.creature_id, d[:quest_checklist_idx], List.to_tuple(d.position))}
        end)
    }

    gates = VisibilityGates.checklist_index(zone)
    sprays = for {i, %{entity: %{creature_id: 39_035}}} <- zone.creatures, do: i
    canisters = for {_i, %{entity: %{creature_id: 38_164}} = c} <- zone.creatures, do: c

    assert length(sprays) == 11

    for i <- sprays do
      %{entity: %{position: {x, y, z}}} = zone.creatures[i]

      %{spawn_def: %{quest_checklist_idx: idx}} =
        Enum.min_by(canisters, fn %{entity: %{position: {a, b, c}}} ->
          (a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2
        end)

      assert gates[{:unit, i}] == {15_210, idx}
    end

    assert sprays |> Enum.map(&elem(gates[{:unit, &1}], 1)) |> Enum.uniq() |> length() == 11
  end
end
