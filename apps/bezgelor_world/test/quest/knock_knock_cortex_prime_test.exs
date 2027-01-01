defmodule BezgelorWorld.Quest.KnockKnockCortexPrimeTest do
  @moduledoc """
  "Knock Knock" (6734, Ellevar; #4456): Cortex Prime Whitewater turns on the player who comes for him. He stood by as
  "Ikthian Friendly", and nothing told the player that the kill was theirs to start.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CortexPrimeWhitewater

  @world 2161
  @quest 6734
  @cortex_prime 30_896
  @cortex_at {-0.421, 0.153, -49.054}
  # Where the player arrives, 40 m from him, and beside Corrigan Doon, 9 m from him.
  @arrival {-0.038, 2.417, -9.253}
  @near {0.0, 0.153, -40.0}
  @friendly 342
  @foe 218

  setup do
    id = 86_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 891_000 + System.unique_integer([:positive]),
        instance: %{kind: :micro, owner: nil, difficulty: 0, defeated: []},
        scripts: [{:creature, [@cortex_prime], CortexPrimeWhitewater, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c, objectives) do
    MemoryStore.save_quest(c.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: objectives,
      reset: nil
    })

    enter(c.zone, connection(),
      id: c.id,
      position: @arrival,
      character: [level: 12, faction_id: 166],
      health: 5_000_000
    )
  end

  defp cortex(c) do
    [unit] = creatures_of(c.zone, @cortex_prime, @cortex_at, 30.0)
    unit
  end

  test "he attacks the player who comes near with the kill to do, and his death does the step",
       c do
    guid = player(c, [1, 0])
    Process.sleep(2_500)
    assert cortex(c).entity.faction == @friendly

    Instance.player_moved(c.zone, guid, @near, nil)
    assert eventually(fn -> cortex(c).entity.faction == @foe end, 10_000)
    assert %{state: :combat, target_guid: ^guid} = cortex(c).ai

    damage(c.zone, cortex(c).entity.guid, guid, 1_000_000)

    assert eventually(
             fn -> MemoryStore.dump(c.id).quests[@quest].objectives == [1, 1] end,
             10_000
           )
  end

  test "he lets a player be who has done the step", c do
    guid = player(c, [1, 1])
    Instance.player_moved(c.zone, guid, @near, nil)
    Process.sleep(3_000)
    assert cortex(c).entity.faction == @friendly
  end
end
