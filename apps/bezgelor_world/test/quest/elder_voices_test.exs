defmodule BezgelorWorld.Quest.ElderVoicesTest do
  @moduledoc """
  GitHub #3182: "Following the Elder Voices" (5119, Whitevale) had no end. Its voice stood in Snowfade Grounds alone and
  had nothing to use, and so had the sapling the last ward is for. Each step is done where the client marks it: the voice
  by coming near it, the ward by coming up to the sapling once Frostfist is dead (designed,
  docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  @moduletag timeout: 300_000

  @quest 5119
  @music 20_258
  @voice 22_243
  @frostfist 20_254
  @sapling 20_293
  @music_at {5202.647, -969.768, -115.67}
  # WorldLocation2 15031, 15032, 15034: the marker of each step that follows the voice.
  @trail [
    {5068.488, -946.368, -30.961},
    {4842.138, -923.55, -127.429},
    {4611.048, -927.585, -93.189}
  ]
  @sapling_at {4589.677, -919.8, -98.22}

  setup do
    id = 75_300 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 847_300 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  test "the voice leads from Snowfade Grounds to the lake, and the ward ends the quest", c do
    guid = enter_with(c, [0, 0, 0, 0, 0, 0], beside(@music_at, 30.0))
    go(c, guid, beside(@music_at, 14.0))
    assert objectives(c.id) == [0, 0, 0, 0, 0, 0]

    go(c, guid, beside(@music_at, 8.0))
    assert_steps(c, [1, 0, 0, 0, 0, 0])

    # One after the other: the second place is nothing before the first.
    [first, second, third] = @trail
    go(c, guid, second)
    assert objectives(c.id) == [1, 0, 0, 0, 0, 0]
    go(c, guid, first)
    assert_steps(c, [1, 1, 0, 0, 0, 0])
    go(c, guid, second)
    assert_steps(c, [1, 1, 1, 0, 0, 0])
    go(c, guid, third)
    assert_steps(c, [1, 1, 1, 1, 0, 0])

    # Frostfist stands before the sapling: no ward while he lives.
    go(c, guid, @sapling_at)
    assert objectives(c.id) == [1, 1, 1, 1, 0, 0]
    [frostfist] = creatures_of(c.zone, @frostfist, third, 60.0)
    go(c, guid, beside(@sapling_at, 40.0))
    {:ok, _, _} = damage(c.zone, frostfist.entity.guid, guid, frostfist.entity.health)
    assert_steps(c, [1, 1, 1, 1, 1, 0])

    go(c, guid, beside(@sapling_at, 12.0))
    assert objectives(c.id) == [1, 1, 1, 1, 1, 0]
    go(c, guid, beside(@sapling_at, 4.0))
    assert_steps(c, [1, 1, 1, 1, 1, 1])
    assert get_in(MemoryStore.dump(c.id), [:quests, @quest, :state]) == QuestLog.state(:achieved)
    assert script_errors(c.zone) == []
  end

  test "a voice stands at every place it leads to, for who has the quest", c do
    places = [@music_at | @trail]

    voices =
      for at <- places do
        # (the first stands 6 m from the music, on the same marker)
        [voice] = creatures_of(c.zone, @voice, at, 7.0)
        voice.entity.guid
      end

    [music] = creatures_of(c.zone, @music, @music_at, 1.0)
    [_sapling] = creatures_of(c.zone, @sapling, @sapling_at, 1.0)

    for creature <- [@music, @voice] do
      assert VisibilityGates.gate(creature) == {:quest_held, @quest}
    end

    holder = enter_with(c, [0, 0, 0, 0, 0, 0], beside(@music_at, 30.0))
    other = enter(c.zone, connection(), id: c.id + 1, position: @music_at)
    unseen = fn guid -> state(c.zone).player_info[guid].gated_units end

    for unit <- [music.entity.guid | voices] do
      refute MapSet.member?(unseen.(holder), unit)
      assert MapSet.member?(unseen.(other), unit)
    end
  end

  defp enter_with(c, progress, position) do
    MemoryStore.save_quest(c.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: progress,
      reset: nil
    })

    guid = enter(c.zone, connection(), id: c.id, position: position, character: [level: 25])

    Instance.update_entity(c.zone, guid, &%{&1 | health: 10_000_000, max_health: 10_000_000})
    guid
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  # The zone has taken the move, and what it did to the quest, when it answers.
  defp go(c, guid, position) do
    Instance.player_moved(c.zone, guid, position, nil)
    _ = Instance.info(c.zone)
  end

  defp assert_steps(c, steps) do
    assert eventually(fn -> objectives(c.id) == steps end, 3_000), inspect(objectives(c.id))
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), 30_000)
end
