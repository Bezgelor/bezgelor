defmodule BezgelorWorld.Quest.StormTheGatesRocketsTest do
  @moduledoc """
  "Storm the Gates" (4670, Galeras, GitHub #1735): "the quest bike's rocket attack does not affect enemies or huts".
  The Mark IX Rocket Bike's Rocket Barrage (36177) is aimed at the ground, up to 75 m off; its one telegraph
  (TelegraphDamage 9327, a 5 m circle) has no targetTypeFlags, so the client places it nowhere and the server took
  it under the pilot. A ground cast's row with no flag is now at the point it was aimed at
  (`Spell.Caster.telegraphs/3`).

  Its rows on those units are a damage and an Activate. A Murgh (Mudraker, TargetGroup 2300) it kills is both used
  and killed, and the ActivateEntity objective 6424 "Use the rockets to kill Murgh" counts each once
  (`QuestLog.objective_update_unless_used/4`); the huts' script unit (17333, TargetGroup 8641) counts for 6540.

  The damage is three times the target's maximum health, and the row is for the quest's three Murgh alone
  (target prerequisite 26653: Creature2 22374, 22373 or 61710). Unchecked, the bike killed any enemy in Galeras
  with one shot (GitHub #2820).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.MemoryStore

  @quest 4670
  @summon_bike 29_420
  @rocket_barrage 36_177
  @murgh 22_373
  @hut_unit 17_333

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "a barrage aimed 20 m off kills the Murgh there once for 6424 and destroys the hut for 6540" do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0],
      reset: nil
    })

    {world_id, 1} = zone = start_zone()
    {x, y, z} = point = {6100.0, -910.0, -2580.0}

    spawn_creature(world_id, {x + 1.0, y, z},
      creature_id: @murgh,
      faction: 166,
      health: 300,
      level: 20
    )

    spawn_creature(world_id, {x - 1.0, y, z},
      creature_id: @hut_unit,
      faction: 166,
      health: 300,
      level: 20
    )

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 20.0, y, z},
        character: [level: 20, faction_id: 167]
      )

    collect_packets(200)

    Instance.cast_spell(zone, guid, %{spell4_id: @summon_bike, target_id: guid, client_cast_id: 1})

    Process.sleep(3_000)

    Instance.cast_spell(zone, guid, %{
      spell4_id: @rocket_barrage,
      target_id: 0,
      client_cast_id: 2,
      ground_position: point
    })

    assert eventually(fn -> progress(id) == [1, 1, 1] end, 8_000)
    Process.sleep(1_000)
    assert progress(id) == [1, 1, 1]
  end

  test "the rockets harm the quest's Murgh alone: each other enemy in the blast keeps its health" do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0],
      reset: nil
    })

    {world_id, 1} = zone = start_zone()
    {x, y, z} = point = {6100.0, -910.0, -2580.0}
    enemy = [faction: 166, health: 300, level: 20]

    murgh =
      for {creature_id, dx} <- [{22_373, 1.0}, {22_374, 2.0}, {61_710, -2.0}],
          do: spawn_creature(world_id, {x + dx, y, z}, [creature_id: creature_id] ++ enemy)

    bystander = spawn_creature(world_id, {x - 1.0, y, z}, enemy)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 20.0, y, z},
        character: [level: 20, faction_id: 167]
      )

    collect_packets(200)

    Instance.cast_spell(zone, guid, %{spell4_id: @summon_bike, target_id: guid, client_cast_id: 1})

    Process.sleep(3_000)

    Instance.cast_spell(zone, guid, %{
      spell4_id: @rocket_barrage,
      target_id: 0,
      client_cast_id: 2,
      ground_position: point
    })

    dead? = fn creature -> match?(%{entity: %{health: 0}}, creature) or not is_map(creature) end

    assert eventually(
             fn -> Enum.all?(murgh, &dead?.(Instance.get_creature(zone, &1))) end,
             8_000
           )

    Process.sleep(1_000)
    assert %{entity: %{health: 300}} = Instance.get_creature(zone, bystander)
  end
end
