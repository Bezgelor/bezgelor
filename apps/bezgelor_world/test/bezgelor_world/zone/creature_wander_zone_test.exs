defmodule BezgelorWorld.Zone.CreatureWanderZoneTest do
  @moduledoc """
  Idle creatures walk about (#1291) in a running zone: the Northern Wilds with its captured creatures. The pace
  (8 to 25 s between walks) is not waited for: the test makes a creature's next walk due.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 180_000
  @wilds 426

  setup do
    zone = start_zone(world_id: @wilds, load_timeout: 60_000)

    # A walker nothing hostile stands beside: the player stands 30 m off, out of every aggro range.
    walker =
      zone
      |> Instance.creatures_in_range({4400.0, -740.0, -5550.0}, 2_000.0, false)
      |> Enum.find(&walks?(zone, &1.entity.guid))

    guid = walker.entity.guid
    {x, y, z} = home = walker.spawn_position
    enter(zone, connection(), position: {x + 30.0, y, z}, health: 1_000_000)
    # It has seen a player now, and always goes straight back home from another place.
    Instance.update_creature(zone, guid, &put_in(&1, [:wander, :home], 1.0))
    {:ok, zone: zone, guid: guid, home: home}
  end

  defp walks?(zone, guid), do: match?(%{wander: _}, state(zone, guid))

  # The creature as the zone has it.
  defp state(zone, guid) do
    test = self()

    Instance.update_creature(zone, guid, fn c ->
      send(test, {:creature, c})
      c
    end)

    assert_receive {:creature, c}
    c
  end

  defp due(zone, guid),
    do:
      Instance.update_creature(
        zone,
        guid,
        &Map.put(&1, :wander_at, System.monotonic_time(:millisecond))
      )

  # Its next walk is due now: wait until it is on it.
  defp walk(zone, guid) do
    assert eventually(
             fn ->
               c = state(zone, guid)
               if c.ai.state == :idle, do: due(zone, guid)
               c.ai.state == :wandering
             end,
             20_000
           )
  end

  # The player was sent the creature's movement.
  defp assert_told(guid) do
    data = await_packet(:server_entity_command, 5_000)
    unless SpellPacketDecode.entity_command(data).guid == guid, do: assert_told(guid)
  end

  defp at(c), do: CreatureCombat.current_position(c, System.monotonic_time(:millisecond))

  test "a creature walks off, the player is told, and it comes back home", %{
    zone: zone,
    guid: guid,
    home: home
  } do
    walk(zone, guid)
    assert_told(guid)
    assert eventually(fn -> state(zone, guid).ai.state == :idle end, 30_000)
    away = state(zone, guid)
    assert AI.distance(away.entity.position, home) > 1.0

    walk(zone, guid)
    assert eventually(fn -> state(zone, guid).ai.state == :idle end, 30_000)
    back = state(zone, guid)
    assert AI.distance(back.entity.position, home) < 0.01
    assert back.spawn_position == home
    assert script_errors(zone) == []
  end

  test "a click stops it where it is, and so does a cast at it", %{zone: zone, guid: guid} do
    for turn_to <- [
          fn -> Instance.set_target(zone, player_guid(), guid) end,
          fn -> Instance.activate_unit(zone, player_guid(), guid, :plain) end,
          # (Relentless Strikes, far out of its range: the cast is refused, and it was still meant for it.)
          fn ->
            Instance.cast_spell(zone, player_guid(), %{spell4_id: 18_309, target_id: guid})
          end
        ] do
      walk(zone, guid)
      turn_to.()
      assert eventually(fn -> state(zone, guid).ai.state == :idle end, 2_000)
      c = state(zone, guid)
      assert c.wander_at - System.monotonic_time(:millisecond) > 5_000
      # It stands where it had got to.
      assert at(c) == c.entity.position
    end

    assert script_errors(zone) == []
  end

  test "a fight ends its walk", %{zone: zone, guid: guid, home: home} do
    walk(zone, guid)
    damage(zone, guid, player_guid(), 1)
    assert eventually(fn -> state(zone, guid).ai.state in [:combat, :evade] end, 5_000)
    c = state(zone, guid)
    assert c.spawn_position == home
    refute c.ai.state == :wandering
    assert script_errors(zone) == []
  end
end
