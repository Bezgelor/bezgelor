defmodule BezgelorWorld.Quest.HealingHandTest do
  @moduledoc """
  "A Healing Hand" (6575, Ellevar) and "Helping Hand" (4765, Galeras): the wounded are treated by a channel of
  5 s that heals them every 0.5 s (Spell4 34519 Ellevarian Medkit, 54204 Galerian Bandages). The unit's health
  rises with it, the step counts when it is through, the healed unit stays a moment before its healer and is
  wounded again for the next player (`Zone.WoundedUnits`). It counted at the first pulse and the unit was gone at
  once, its health never moved (issue 1523).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  # The Injured Radiant Guard near the first marker of 10358 (designed spawn, world 22).
  @guard 30_616
  @at_guard {-3293.041, -791.47, -3823.222}
  # A Wounded Exile Soldier (captured spawn, world 51).
  @soldier 18_721
  @at_soldier {4773.209, -879.6862, -2211.943}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]))[:objectives]

  # Its heals are never critical (rating 34, base 102): one that is fills the unit a pulse sooner, and brings the step away
  # from it into the cast's first moments, when a step does not end it.
  defp beside(zone, id, {x, y, z}, character) do
    player = enter(zone, connection(), id: id, position: {x + 1.0, y, z}, character: character)
    :ok = Instance.update_entity(zone, player, &Map.put(&1, :properties, %{34 => 0.0, 102 => 0.0}))
    player
  end

  defp health(zone, creature_id, at, guid) do
    zone
    |> creatures_of(creature_id, at, 5.0)
    |> Enum.find_value(&(&1.entity.guid == guid && &1.entity.health))
  end

  # The unit's health as it changed, looked at until it has been wounded again.
  defp health_course(zone, creature_id, at, guid, wounded, seen) do
    now = health(zone, creature_id, at, guid)
    seen = if hd(seen) == now, do: seen, else: [now | seen]

    cond do
      now == wounded and length(seen) > 1 ->
        Enum.reverse(seen)

      length(seen) > 40 ->
        Enum.reverse(seen)

      true ->
        receive(
          do: (:never -> :ok),
          after: (100 -> health_course(zone, creature_id, at, guid, wounded, seen))
        )
    end
  end

  test "A Healing Hand: the guard's health rises to full, then the step counts and the guard goes",
       %{id: id} do
    quest(id, 6575, [1, 0])
    zone = start_zone(world_id: 22, instance_id: 863_000 + System.unique_integer([:positive]))
    player = beside(zone, id, @at_guard, level: 7, faction_id: 166)
    [guard] = creatures_of(zone, @guard, @at_guard, 3.0)
    %{guid: unit, health: wounded, max_health: max} = guard.entity
    # The share the captured soldiers of Helping Hand have: 281 of their own 1880.
    assert wounded == trunc(max * 281 / 1880)

    Instance.activate_unit(zone, player, unit, :cast, 1)

    # It is under way: healed a part, nothing counted.
    assert eventually(fn -> health(zone, @guard, @at_guard, unit) > wounded end, 2_000)
    assert objectives(id, 6575) == [1, 0]

    assert eventually(fn -> match?([1, n] when n > 0, objectives(id, 6575)) end, 8_000),
           inspect(objectives(id, 6575))

    assert health(zone, @guard, @at_guard, unit) == max
    # Seen healed a moment, then gone for this player.
    refute_received {:connection_message, {:hide_creature, ^unit}}
    assert_receive {:connection_message, {:hide_creature, ^unit}}, 8_000

    # And wounded again for the next.
    assert eventually(fn -> health(zone, @guard, @at_guard, unit) == wounded end, 8_000)
  end

  test "a treatment broken off by walking away counts nothing", %{id: id} do
    quest(id, 6575, [1, 0])
    zone = start_zone(world_id: 22, instance_id: 863_000 + System.unique_integer([:positive]))
    player = beside(zone, id, @at_guard, level: 7, faction_id: 166)
    [%{entity: %{guid: unit, health: wounded}}] = creatures_of(zone, @guard, @at_guard, 3.0)

    Instance.activate_unit(zone, player, unit, :cast, 1)
    # Four pulses of about 150, at 1.5 s: past the first second, in which a step does not end a cast (`Caster.moved/3`).
    assert eventually(fn -> health(zone, @guard, @at_guard, unit) > wounded + 500 end, 4_000)

    {x, y, z} = @at_guard
    Instance.player_moved(zone, player, {x + 6.0, y, z}, nil)
    Instance.player_moved(zone, player, {x + 9.0, y, z}, nil)

    # The channel's end would have been within 4 s; the guard is wounded again by then or soon after.
    assert eventually(fn -> health(zone, @guard, @at_guard, unit) == wounded end, 10_000)
    assert objectives(id, 6575) == [1, 0]
  end

  test "Helping Hand: a captured soldier starts at 281 health and is healed step by step", %{
    id: id
  } do
    quest(id, 4765, [0])
    zone = start_zone(world_id: 51, instance_id: 863_000 + System.unique_integer([:positive]))
    player = beside(zone, id, @at_soldier, level: 14)
    [soldier] = creatures_of(zone, @soldier, @at_soldier, 3.0)
    %{guid: unit, health: 281} = soldier.entity

    Instance.activate_unit(zone, player, unit, :cast, 1)
    course = health_course(zone, @soldier, @at_soldier, unit, 281, [281])

    # About 250 a pulse from 281 to its own 1880: full at the seventh of the eleven (0 to 5 s), and back.
    rising = Enum.drop(course, -1)
    assert rising == Enum.sort(rising)
    assert length(rising) >= 8, inspect(course)
    assert List.last(course) == 281
    assert eventually(fn -> match?([n] when n > 0, objectives(id, 4765)) end, 2_000)
  end
end
