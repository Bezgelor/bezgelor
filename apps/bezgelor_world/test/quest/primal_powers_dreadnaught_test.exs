defmodule BezgelorWorld.Quest.PrimalPowersDreadnaughtTest do
  @moduledoc """
  "Primal Powers and Triton's Dread" (Quest2 5895 Exile, 5896 Dominion, Whitevale, Silverscale Station; GitHub #1272
  and #3989): kill Prime Gillsting (Creature2 26037; QuestObjective 8866 and 8867, an ActivateEntity step its kill
  does), then destroy its Silverscale Dreadnaught (26042; 8936 and 8938, KillCreature, sequential).

  The Dreadnaught is Friendly To All (Faction2 219). As a quest kill target it could be fought from the start, and so
  it kept that faction: the client showed it friendly, with no nameplate and no health, and the players took the step
  for one without a target. Now the step before holds it, and the quest's foes rule (`Quest.Foes`) turns it when
  Prime Gillsting is dead.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Foes, MemoryStore, QuestLog}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4_751
  @gillsting 26_037
  @dreadnaught 26_042
  @friendly_to_all 219
  # The captured place of the Dreadnaught, Prime Gillsting 37 m from it.
  @at {4361.271, -809.803, 1430.256}

  for {quest, faction, side} <- [{5895, 167, "Exile"}, {5896, 166, "Dominion"}] do
    test "#{side}: the Dreadnaught is at peace until Prime Gillsting is dead, then a foe" do
      player = %{type: :player, faction: unquote(faction), reputation: %{}}
      unit = %{type: :creature, faction: @friendly_to_all, creature_id: @dreadnaught}

      refute Faction.kill_target?(@dreadnaught)
      refute Faction.units_hostile?(player, unit)
      assert Foes.wanted(log(unquote(quest), [0, 0])) == MapSet.new()
      assert Foes.wanted(log(unquote(quest), [1, 0])) == MapSet.new([@dreadnaught])
      assert Foes.turn?(Map.delete(player, :type), unit)
    end
  end

  test "a kill target after steps that no kill does stays one" do
    for id <- [13_714, 73_494, 74_862, 73_499], do: assert(Faction.kill_target?(id))
  end

  test "in Whitevale the kill of Prime Gillsting turns the Dreadnaught, and its own kill ends the quest" do
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    {:ok, _} = InstanceSupervisor.start_instance(51, instance_id, %{id: 51, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(51, instance_id)
      MemoryStore.reset(@character_id)
    end)

    MemoryStore.save_quest(@character_id, %{id: 5896, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    zone = {51, instance_id}
    {x, y, z} = @at

    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 31,
      position: {x + 5.0, y, z},
      rotation: {0.0, 0.0, 0.0},
      health: 10_000_000,
      max_health: 10_000_000
    }

    character = %{id: @character_id, class: 1, race: 1, level: 31, total_xp: 0, faction_id: 166}
    :ok = Instance.enter(zone, player, character, spawn_link(fn -> Process.sleep(:infinity) end))

    near = Instance.creatures_in_range(zone, @at, 60.0)
    [dreadnaught] = for c <- near, c.entity.creature_id == @dreadnaught, do: c.entity.guid
    [gillsting] = for c <- near, c.entity.creature_id == @gillsting, do: c.entity.guid
    seen_by = %{type: :player, faction: 166, reputation: %{}}

    c = Instance.get_creature(zone, dreadnaught)
    assert c.entity.faction == @friendly_to_all
    refute Faction.units_hostile?(seen_by, Unit.from_creature(c))

    assert {:ok, :killed, _} = Instance.damage_creature(zone, gillsting, player.guid, 100_000_000)
    _ = Instance.info(zone)

    c = Instance.get_creature(zone, dreadnaught)
    assert c.entity.faction == Foes.turned_faction()
    assert Faction.units_hostile?(seen_by, Unit.from_creature(c))
    assert c.ai.target_guid == player.guid

    assert {:ok, :killed, _} = Instance.damage_creature(zone, dreadnaught, player.guid, 100_000_000)

    BezgelorWorld.TestHelpers.wait_until(
      fn -> match?(%{quests: %{5896 => %{objectives: [1, 1 | _]}}}, MemoryStore.dump(@character_id)) end,
      3_000
    )
  end

  defp log(quest, objectives),
    do: QuestLog.new([%{id: quest, state: 1, flags: 0, objectives: objectives, reset: nil}])
end
