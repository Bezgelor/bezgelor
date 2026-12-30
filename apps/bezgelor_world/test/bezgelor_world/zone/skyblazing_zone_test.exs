defmodule BezgelorWorld.Zone.SkyblazingZoneTest do
  @moduledoc """
  Two of the Explorer's Skyblazing markers (Creature2 49872, Spell4 47899) one after the other, in a zone
  instance (GitHub #3401). The spell's jump and gravity rows ask that its own jump row (112634) is not on the
  player, and the cast takes the earlier copy off: the second marker left the player with the run speed alone.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, SpeedPads}

  @skyblazing 47_899
  @start {1000.0, 10.0, 1000.0}
  @jump_height 129
  # The Explorer path.
  @explorer 3

  test "the second marker renews the one stack, and the jump stays at x2.0" do
    {zone, world_id} = start_zone()
    guid = enter_player(zone, 47_541, position: @start, health: 1_000)
    markers = for x <- [1010.0, 1030.0], do: marker(world_id, {x, 10.0, 1000.0})
    via = zone |> then(fn {world, id} -> Instance.via_tuple(world, id) end)

    :sys.replace_state(via, fn state ->
      state = put_in(state.player_info[guid].path.active, @explorer)
      SpeedPads.install(state, markers)
    end)

    move(zone, guid, {1020.0, 10.0, 1000.0})
    first = eventually(fn -> modifiers(zone, guid) end)
    assert values(first) == [{100, 1.2}, {@jump_height, 2.0}, {130, 0.7}, {191, 1.1}]

    move(zone, guid, {1040.0, 10.0, 1000.0})

    second =
      eventually(fn ->
        now = modifiers(zone, guid)
        now && Enum.all?(now, &(&1.effect_unique_id not in Enum.map(first, fn a -> a.effect_unique_id end))) && now
      end)

    # Every row once, at its own strength, for another 10 s.
    assert values(second) == values(first)
    assert Enum.map(second, &Map.get(&1, :stacks, 1)) == [1, 1, 1, 1]
    assert Enum.all?(second, &(&1.expires_at > hd(first).expires_at))
  end

  # A live marker of the world, as the zone indexes it.
  defp marker(world_id, position) do
    %{
      guid: spawn_creature(world_id, position, creature_id: 49_872, faction: 219),
      creature_id: 49_872,
      spell4_id: @skyblazing,
      kind: "trailblazing",
      on_foot: true,
      path: "explorer",
      cooldown_ms: 1_000,
      position: position,
      radius: 2.0
    }
  end

  # The property rows of the buff on the player, or nil without any.
  defp modifiers(zone, guid) do
    auras = Map.values(Map.get(zone_state(zone).player_info[guid], :auras) || %{})

    case for(%{spell4_id: @skyblazing, modifier: %{property: _}} = aura <- auras, do: aura) do
      [] -> nil
      rows -> Enum.sort_by(rows, & &1.modifier.property)
    end
  end

  defp values(rows), do: for(%{modifier: m} <- rows, do: {m.property, Float.round(m.percentage, 2)})
end
