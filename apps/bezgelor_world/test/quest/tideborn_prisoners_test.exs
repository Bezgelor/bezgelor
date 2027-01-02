defmodule BezgelorWorld.Quest.TidebornPrisonersTest do
  @moduledoc """
  "Rescue at Tideborn Station" (6681, Ellevar; #4455): a generator shut down frees its prisoner, whose stasis field stayed
  and who stood there as before.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.TidebornPrisoners

  @quest 6681
  @generator 30_741
  @prisoner 31_630
  # The generator nearest the tower and its prisoner, and one 45 m from them.
  @at {-1963.615, -652.5617, -4148.969}

  setup do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 892_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], TidebornPrisoners, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c, quest?) do
    if quest?,
      do:
        MemoryStore.save_quest(c.id, %{
          id: @quest,
          state: 1,
          flags: 0,
          objectives: [1],
          reset: nil
        })

    {x, y, z} = @at

    enter(c.zone, connection(),
      id: c.id,
      position: {x - 3.0, y, z},
      character: [level: 12, faction_id: 166]
    )
  end

  defp shut_down(c, guid) do
    [generator] = creatures_of(c.zone, @generator, @at, 1.0)

    unit = %{
      guid: generator.entity.guid,
      creature_id: @generator,
      position: generator.entity.position
    }

    trigger(c.zone, "TidebornPrisoners", :on_activate, [%{guid: guid}, unit, :activate])
  end

  defp prisoners(c, range), do: creatures_of(c.zone, @prisoner, @at, range)

  defp standing?(c, guid),
    do:
      Enum.any?(
        prisoners(c, 30.0),
        &(&1.entity.guid == guid and not Map.get(&1, :despawned, false))
      )

  test "the prisoner beside a generator that is shut down loses the field, runs off and is gone",
       c do
    guid = player(c, true)
    [%{entity: %{guid: prisoner}}] = prisoners(c, 5.0)
    shut_down(c, guid)

    assert_action(c.zone, {:creation_effects_end, ^prisoner})
    assert_action(c.zone, {:leave, ^prisoner}, 6_000)
    assert eventually(fn -> not standing?(c, prisoner) end, 3_000)
    assert script_errors(c.zone) == []
  end

  test "a player who is not on the quest frees nobody", c do
    guid = player(c, false)
    [%{entity: %{guid: prisoner}}] = prisoners(c, 5.0)
    shut_down(c, guid)
    Process.sleep(3_000)
    assert standing?(c, prisoner)
  end

  test "each generator has a prisoner of its own", c do
    generators = creatures_of(c.zone, @generator, @at, 200.0)
    assert length(generators) == 11

    held =
      for %{entity: %{position: at}} <- generators do
        assert [prisoner] = creatures_of(c.zone, @prisoner, at, 5.0)
        prisoner.entity.guid
      end

    assert length(Enum.uniq(held)) == 11
  end
end
