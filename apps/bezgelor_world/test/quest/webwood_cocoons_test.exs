defmodule BezgelorWorld.Quest.WebwoodCocoonsTest do
  @moduledoc """
  "Out For Lunch" (6887, Ellevar; #4450): a destroyed Webwood Cocoon sets a Radiant Soldier free. The step counted, but
  nobody came out.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.WebwoodCocoons

  @quest 6887
  @cocoon 32_512
  @soldier 32_771
  # A captured cocoon.
  @at {-2221.097, -696.2131, -2731.061}

  setup do
    id = 88_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 893_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], WebwoodCocoons, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c, quest?) do
    if quest? do
      quest = %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil}
      MemoryStore.save_quest(c.id, quest)
    end

    {x, y, z} = @at
    character = [level: 9, faction_id: 166]
    enter(c.zone, connection(), id: c.id, position: {x - 3.0, y, z}, character: character)
  end

  defp destroy_cocoon(c, guid) do
    [cocoon] = creatures_of(c.zone, @cocoon, @at, 1.0)
    damage(c.zone, cocoon.entity.guid, guid, 1_000_000)
  end

  defp soldiers(c), do: creatures_of(c.zone, @soldier, @at, 40.0)

  test "a soldier comes out of a destroyed cocoon, and is gone soon after", c do
    guid = player(c, true)
    assert soldiers(c) == []
    destroy_cocoon(c, guid)

    assert eventually(fn -> MemoryStore.dump(c.id).quests[@quest].objectives == [1] end, 5_000)
    assert eventually(fn -> length(soldiers(c)) == 1 end, 5_000)
    assert eventually(fn -> soldiers(c) == [] end, 10_000)
    assert script_errors(c.zone) == []
  end

  test "nobody comes out for a player who is not on the quest", c do
    guid = player(c, false)
    destroy_cocoon(c, guid)
    Process.sleep(2_000)
    assert soldiers(c) == []
  end
end
