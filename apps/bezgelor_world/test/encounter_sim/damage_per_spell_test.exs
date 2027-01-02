defmodule BezgelorWorld.EncounterSim.DamagePerSpellTest do
  @moduledoc """
  A creature's hit on a player in a real zone instance is announced with its Spell4 id
  (`combat.damage_taken`), from which the encounter simulator's report counts the damage of each spell.
  """
  use BezgelorDb.DataCase

  import Bezgelor.Events.TestHelpers
  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @at {1000.0, 10.0, 1000.0}
  # A channel with a pulse every 0.5 s from 2.5 s on, in a circle of 4 m where its target stood.
  @phase_blast 36_864

  test "the damage a creature's spell does to a player names the spell" do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 42, position: @at, level: 50, report: false, luck: false)
    health = 100_000_000
    :ok = Instance.update_entity(zone, player, &%{&1 | health: health, max_health: health})

    foe = spawn_creature(world_id, {1000.0, 10.0, 1015.0}, level: 50, health: 1_000_000_000)

    # It swings at nobody, and has the difficulty the spell's damage rows ask for.
    :ok =
      Instance.update_creature(zone, foe, fn c ->
        busy = System.monotonic_time(:millisecond) + 60_000
        Map.merge(c, %{script_flags: %{difficulty: 0}, auto_attack: false, casting_until: busy})
      end)

    {:ok, :damaged, _} = Instance.damage_creature(zone, foe, player, 100)
    subscribe([:combat_damage_taken])

    request = %{
      spell4_id: @phase_blast,
      target_id: player,
      target_position: @at,
      user_initiated: false
    }

    {world, instance} = zone
    zone_pid = GenServer.whereis(Instance.via_tuple(world, instance))
    send(zone_pid, {:creature_delayed_cast, foe, request})

    assert_receive {:event, :combat_damage_taken, %{character_id: 42} = hit}, 10_000
    assert %{spell4_id: @phase_blast, source_type: :creature} = hit
    assert hit.amount > 0
  end
end
