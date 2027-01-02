defmodule BezgelorWorld.Zone.CreatureBlowsTest do
  @moduledoc """
  A blow of one creature on another at peace starts no fight (`Zone.Creatures`, `creatures_blow?/4`): the AI fights players
  only, so the creature went into combat and home again on its next tick, at full health. In Fragment Zero the Skeech
  under a security beam did so every 250 ms.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.{Creatures, Instance}

  @skeech 67_518
  @beam 69_317
  @beam_spell 78_327
  @at {100.0, 0.0, 100.0}

  defmodule Surface do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_load(_ctx) do
      [
        {:spawn, 67_518, {100.0, 0.0, 100.0}, tag: :skeech, faction: 248},
        {:spawn, 69_317, {101.0, 0.0, 100.0}, tag: :beam, aggro: false},
        {:set_flags, {:spawned, :beam},
         %{passive: true, stationary: true, untargetable: true, invulnerable: true}}
      ]
    end

    # (as `Scripts.Shiphand` holds it)
    @impl true
    def on_timer(:beam, _data, _ctx),
      do: [{:cast, {:spawned, :beam}, 78_327, :self, [repeat_ms: 250]}]

    def on_timer(_name, _data, _ctx), do: :ok
  end

  defp skeech(zone) do
    [unit] = creatures_of(zone, @skeech, @at, 30.0)
    unit
  end

  defp fought?(packets, guid),
    do: {:server_unit_entered_combat, <<guid::little-32, 1::8>>} in packets

  setup do
    zone = start_zone(scripts: [{:map, :all, Surface, nil}])

    # Out of reach of the beam and of the Skeech's own aggro, in view of both.
    connection = connection()

    guid =
      enter(zone, connection,
        position: {160.0, 0.0, 100.0},
        character: [level: 50, faction_id: 167],
        health: 1_000_000
      )

    # (a creature's packets go to the connections that have it, `CreatureViewers`: the real one notes it, this one is told)
    [%{entity: %{guid: beam}}] = creatures_of(zone, @beam, @at, 5.0)
    for unit <- [skeech(zone).entity.guid, beam], do: BezgelorWorld.CreatureViewers.add(unit, connection)
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove_all(connection) end)

    collect_packets(500)
    {:ok, zone: zone, player: guid}
  end

  test "a Skeech under a security beam is not in combat, and as whole as before", %{zone: zone} do
    before = skeech(zone)
    guid = before.entity.guid
    %{name: name} = Enum.find(script_list(zone), &(&1.name =~ "Surface"))
    trigger(zone, name, :on_timer, [:beam, nil])
    assert_action(zone, {:cast, _, @beam_spell, :self, _})

    packets = collect_packets_for(2_500)
    # The beam runs, and it takes the Skeech.
    assert Enum.count(packets, fn {op, _} -> op == :server_spell_go end) >= 4
    refute fought?(packets, guid)

    now = skeech(zone)
    refute now.ai.state in [:combat, :evade]
    assert now.entity.health == before.entity.health
    assert script_errors(zone) == []
  end

  test "a blow of another creature leaves it at peace; one that kills kills", %{zone: zone} do
    %{entity: %{guid: guid, health: health}} = skeech(zone)
    [%{entity: %{guid: beam}}] = creatures_of(zone, @beam, @at, 5.0)

    assert {:ok, :damaged, %{remaining_health: ^health}} = damage(zone, guid, beam, 1)
    refute fought?(collect_packets_for(600), guid)
    assert skeech(zone).entity.health == health

    assert {:ok, :killed, _} = damage(zone, guid, beam, health)
  end

  # The rows of one cast: the second takes what the first would have left (Spell4 40828, the Hot Drop pods).
  test "two blows of one moment that kill together kill, two apart do not", %{zone: zone} do
    %{entity: %{guid: guid, health: health}} = skeech(zone)
    [%{entity: %{guid: beam}}] = creatures_of(zone, @beam, @at, 5.0)
    part = div(health, 3)

    assert {:ok, :damaged, _} = damage(zone, guid, beam, part)
    Process.sleep(300)
    assert {:ok, :damaged, %{remaining_health: ^health}} = damage(zone, guid, beam, health - part)
    Process.sleep(300)

    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      now = System.monotonic_time(:millisecond)
      {{:ok, :damaged, _}, units} = Creatures.damage(state.zone_creatures, guid, beam, part, now)
      {{:ok, :killed, _}, units} = Creatures.damage(units, guid, beam, health - part, now)
      %{state | zone_creatures: units}
    end)

    assert skeech(zone).ai.state == :dead
  end

  test "a player's blow starts the fight, and in it the beam's blows count", ctx do
    %{zone: zone, player: player} = ctx
    %{entity: %{guid: guid, health: health}} = skeech(zone)
    [%{entity: %{guid: beam}}] = creatures_of(zone, @beam, @at, 5.0)

    assert {:ok, :damaged, _} = damage(zone, guid, player, 1)
    assert {:ok, :damaged, %{remaining_health: left}} = damage(zone, guid, beam, 2)
    assert left == health - 3
    assert skeech(zone).ai.state == :combat
    assert fought?(collect_packets_for(600), guid)
  end
end
