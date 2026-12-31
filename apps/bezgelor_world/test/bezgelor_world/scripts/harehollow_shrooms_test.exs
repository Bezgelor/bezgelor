defmodule BezgelorWorld.Scripts.HarehollowShroomsTest do
  @moduledoc """
  GitHub #989, player reports 438, 505, 1194, 1279, 1593, 1851: "Players stay small after using one
  to leave the cave. There is no mushroom outside to restore normal size."
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.BindPoint
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.HarehollowShrooms
  alias BezgelorWorld.Zone.Instance

  @celestion 51
  @shrink_shroom 31_812
  @growth_shroom 32_053
  @small 35_458
  @big 35_703

  # By the outermost Shrink Shroom (730.6 -956.3 -2526.5) and by the Growth Shroom.
  @mouth {730.0, -956.3, -2526.0}
  @by_growth {683.0, -971.3, -2452.5}
  # Where the players of reports 1279 and 505 stood: still in the mouth, and by the falls.
  @report_1279 {742.9, -959.2, -2536.8}
  @falls {787.5, -956.6, -2551.0}

  setup do
    zone =
      start_zone(
        world_id: @celestion,
        instance_id: 989_000 + System.unique_integer([:positive]),
        scripts: scripts(),
        load_timeout: 60_000
      )

    {:ok, zone: zone}
  end

  # What the server itself binds to the two spells.
  defp scripts do
    for spell <- [@small, @big],
        {module, args} <- Registry.lookup(:spell, spell),
        do: {:spell, [spell], module, args}
  end

  defp eat(zone, guid, shroom, at) do
    [%{entity: %{guid: unit}} | _] = creatures_of(zone, shroom, at, 3.0)
    Instance.activate_unit(zone, guid, unit, :cast, 7)
  end

  defp sizes(zone, guid) do
    for %{spell4_id: id} <- Instance.spell_state(zone, guid).auras,
        id in [@small, @big],
        uniq: true,
        do: id
  end

  test "small through the cavern, and their own size again outside", %{zone: zone} do
    guid = enter(zone, connection(), id: 989_001, position: @mouth, character: [level: 8])

    eat(zone, guid, @shrink_shroom, @mouth)
    assert eventually(fn -> sizes(zone, guid) == [@small] end, 8_000)

    # In to the Growth Shroom, through what the map calls Celestial Falls, and about in the mouth.
    for at <- [@by_growth, @report_1279, @mouth] do
      :ok = Instance.player_moved(zone, guid, at, {0.0, 0.0, 0.0})
      Process.sleep(2_200)
      assert sizes(zone, guid) == [@small]
    end

    :ok = Instance.player_moved(zone, guid, @falls, {0.0, 0.0, 0.0})
    assert eventually(fn -> sizes(zone, guid) == [] end, 4_000)
    assert script_errors(zone) == []
  end

  test "the Growth Shroom's size stays inside and goes outside too", %{zone: zone} do
    guid = enter(zone, connection(), id: 989_002, position: @by_growth, character: [level: 8])

    eat(zone, guid, @growth_shroom, @by_growth)
    assert eventually(fn -> sizes(zone, guid) == [@big] end, 8_000)
    Process.sleep(2_200)
    assert sizes(zone, guid) == [@big]

    :ok = Instance.player_moved(zone, guid, @falls, {0.0, 0.0, 0.0})
    assert eventually(fn -> sizes(zone, guid) == [] end, 4_000)
    assert script_errors(zone) == []
  end

  # Recall to a terminal of the same world: the player keeps the unit and what is on it (`Teleport.relocate`, which
  # tells the zone with this call).
  for {name, spell, shroom, at} <- [
        {"large", @big, @growth_shroom, @by_growth},
        {"small", @small, @shrink_shroom, @mouth}
      ] do
    test "Recall from the cavern while #{name}: their own size again at the terminal", %{
      zone: zone
    } do
      at = unquote(Macro.escape(at))
      guid = enter(zone, connection(), id: 989_003, position: at, character: [level: 8])

      eat(zone, guid, unquote(shroom), at)
      assert eventually(fn -> sizes(zone, guid) == [unquote(spell)] end, 8_000)

      %{world_id: @celestion} = thayd = BindPoint.get(21)
      :ok = Instance.player_relocated(zone, guid, thayd.position, {0.0, 0.0, 0.0})
      assert eventually(fn -> sizes(zone, guid) == [] end, 4_000)
      # The player's own client is told, and the unit is still the one it was.
      assert await_packet(:server_spell_buff_remove)
      assert {:ok, %{guid: ^guid}} = Instance.get_entity(zone, guid)
      assert script_errors(zone) == []
    end
  end

  test "every mushroom is inside the bounds, with room to step away from it" do
    {:ok, %{creature_spawns: all}} = BezgelorData.Store.get_creature_spawns(@celestion)

    spawns =
      for %{creature_id: id, position: at} <- all, id in [@shrink_shroom, @growth_shroom], do: at

    assert length(spawns) == 8

    for {x, y, z} <- spawns, {dx, dz} <- [{0, 0}, {15, 0}, {-15, 0}, {0, 15}, {0, -15}] do
      assert HarehollowShrooms.inside?({x + dx, y, z + dz})
    end

    # On the hill above, and in the cave below.
    refute HarehollowShrooms.inside?({724.4, -911.0, -2502.9})
    refute HarehollowShrooms.inside?({726.2, -998.3, -2463.0})
  end
end
