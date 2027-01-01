defmodule BezgelorWorld.Scripts.SettlerFirePitsTest do
  @moduledoc """
  Production report 8 (bez-0v7c): "Set Fire" on a Settler's exhausted fire pit did nothing.
  A Settler now lights it (`BezgelorWorld.Scripts.SettlerFirePits`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SettlerFirePits
  alias BezgelorWorld.Zone.Instance

  # The one exhausted pit (Creature2 34127) of Northern Wilds, where report 8 was filed.
  @pit {4362.95, -751.803, -5704.159}
  @beside {4360.0, -751.8, -5704.0}
  @exhausted 34_127
  @lit 27_394
  @settler 1
  @soldier 0

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, SettlerFirePits, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp pit(zone, creature_id), do: creatures_of(zone, creature_id, @pit, 1.0)

  @tag skip: @needs_client_data
  test "a Settler lights the pit: the lit fire stands in its place and the player gets Back in Action",
       %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [active_path: @settler],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = pit(zone, @exhausted)

    Instance.activate_unit(zone, guid, unit)

    assert eventually(fn -> pit(zone, @lit) != [] end, 3_000)
    assert pit(zone, @exhausted) == []
    # The buff is cast on the player (its spell start names Spell4 32766).
    assert await_spell_start([32_766], 2_000)

    # It burns out: the exhausted pit comes back.
    trigger(zone, "SettlerFirePits", :on_timer, [
      {:out, 1},
      %{creature_id: @exhausted, position: @pit, yaw: -3.141593}
    ])

    assert eventually(fn -> pit(zone, @exhausted) != [] end, 3_000)
    assert pit(zone, @lit) == []
  end

  # #1496: the buff went out to everybody near once in 30 s, so a player who walked up to a burning pit got nothing.
  @tag skip: @needs_client_data
  test "a player of any path who comes to a burning pit gets Back in Action at once, and not again before its time",
       %{id: id, zone: zone} do
    settler =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [active_path: @settler],
        health: 10_000
      )

    assert [%{entity: %{guid: unit}}] = pit(zone, @exhausted)
    Instance.activate_unit(zone, settler, unit)
    assert eventually(fn -> pit(zone, @lit) != [] end, 3_000)

    {x, y, z} = @pit
    other_id = id + 1
    MemoryStore.reset(other_id)
    on_exit(fn -> MemoryStore.reset(other_id) end)

    other =
      enter(zone, connection(),
        id: other_id,
        position: {x + 40.0, y, z},
        character: [active_path: @soldier],
        health: 10_000
      )

    given = fn -> Enum.count(actions(zone), &match?({_, {:apply_aura, ^other, 32_766}}, &1)) end
    Process.sleep(SettlerFirePits.look_ms() + 500)
    assert given.() == 0

    Instance.player_moved(zone, other, {x + 3.0, y, z}, nil)
    assert eventually(fn -> given.() == 1 end, 2 * SettlerFirePits.look_ms() + 1_000)
    Process.sleep(2 * SettlerFirePits.look_ms())
    assert given.() == 1
  end

  @tag skip: @needs_client_data
  test "a player of another path does not light it", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = pit(zone, @exhausted)

    Instance.activate_unit(zone, guid, unit)
    collect_packets(500)

    assert [_] = pit(zone, @exhausted)
    assert pit(zone, @lit) == []
  end

  test "the script is bound to every world with a captured exhausted pit" do
    for world <- [51, 22, 1061, 426] do
      assert {SettlerFirePits, nil} in BezgelorWorld.Script.Registry.lookup(:map, world)
    end
  end

  test "the designed values" do
    assert SettlerFirePits.burn_ms() == 600_000
    assert SettlerFirePits.pulse_ms() == 30_000
    assert SettlerFirePits.look_ms() == 2_000
    assert SettlerFirePits.reach() == 10.0
  end
end
