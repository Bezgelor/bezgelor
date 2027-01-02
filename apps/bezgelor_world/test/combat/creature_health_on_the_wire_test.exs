defmodule BezgelorWorld.Combat.CreatureHealthOnTheWireTest do
  @moduledoc """
  What a client is told of the health of a creature with more than 2^24 of it (`BezgelorProtocol.ShownHealth`): an
  unhurt guard has the number its float32 maximum arrives as, on its creation, after a heal, home again after a fight,
  back from the dead and with a maximum its script gave it, while the server's own number stays exact.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, ScriptHooks}

  @max 51_803_843
  @arrives 51_803_844
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    guard = spawn_creature(world_id, @pos, health: @max, level: 50)
    id = System.unique_integer([:positive])
    view(guard, connection(id))
    {:ok, zone: zone, guard: guard, id: id}
  end

  defp created(zone, guard) do
    packet = ServerEntityCreate.from_creature(creature(zone, guard))
    {0, _type, health} = List.keyfind(packet.stats, 0, 0)
    {7, max, max} = List.keyfind(packet.properties, 7, 0)
    <<arrives::float-32>> = <<max::float-32>>
    {health, arrives}
  end

  defp told(id) do
    assert_receive {:sent, ^id, :server_entity_health_update,
                    <<_guid::little-32, health::little-32, _::binary>>},
                   2_000

    health
  end

  test "created unhurt it has its whole maximum, created hurt it has not", %{
    zone: zone,
    guard: guard
  } do
    assert {@arrives, arrives} = created(zone, guard)
    assert arrives == @arrives

    :ok = Instance.update_creature(zone, guard, &put_in(&1.entity.health, @max - 1))
    assert {hurt, ^arrives} = created(zone, guard)
    assert hurt == @max - 1
  end

  test "healed to the full it is told whole again, and the server's number stays", %{
    zone: zone,
    guard: guard,
    id: id
  } do
    :ok = Instance.update_creature(zone, guard, &put_in(&1.entity.health, @max - 500))
    creatures = zone_state(zone).zone_creatures

    assert {health, creatures} = Creatures.heal(creatures, guard, 100)
    assert {health, told(id)} == {@max - 400, @max - 400}

    assert {@max, _creatures} = Creatures.heal(creatures, guard, 1_000)
    assert told(id) == @arrives
  end

  test "home again after a fight it is told whole", %{zone: zone, guard: guard, id: id} do
    hurt =
      zone
      |> creature(guard)
      |> put_in([:entity, Access.key!(:health)], @max - 500)
      |> Map.put(:leash_position, @pos)

    home = CreatureCombat.go_home(hurt, System.monotonic_time(:millisecond))
    assert home.entity.health == @max
    assert told(id) == @arrives
  end

  test "back from the dead it is told whole, in both packets", %{
    zone: zone,
    guard: guard,
    id: id
  } do
    :ok = Instance.update_creature(zone, guard, &put_in(&1.entity.health, 0))
    creatures = Creatures.respawn(zone_state(zone).zone_creatures, guard)
    assert creatures.creatures[guard].entity.health == @max

    assert_receive {:sent, ^id, :server_entity_death_state, payload}, 2_000
    # The unit (32 bits), dead or not (1) and the reason (5) come before the health.
    bits = :binary.decode_unsigned(payload, :little)
    assert Bitwise.band(Bitwise.bsr(bits, 38), 0xFFFFFFFF) == @arrives
    assert told(id) == @arrives
  end

  test "given its maximum by a script it is told whole", %{zone: zone, guard: guard, id: id} do
    state =
      ScriptHooks.scale_unit(zone_state(zone), guard, @max - 2, 1.0, fn state, _ -> state end)

    assert state.zone_creatures.creatures[guard].entity.health == @max - 2
    <<arrives::float-32>> = <<(@max - 2) / 1::float-32>>
    refute trunc(arrives) == @max - 2
    assert told(id) == trunc(arrives)
  end

  test "a small creature's numbers are its own", %{zone: zone, guard: guard, id: id} do
    :ok =
      Instance.update_creature(zone, guard, fn c ->
        %{c | entity: %{c.entity | health: 99, max_health: 100}}
      end)

    assert {99, 100.0} = created(zone, guard)
    assert {100, _creatures} = Creatures.heal(zone_state(zone).zone_creatures, guard, 1)
    assert told(id) == 100
  end
end
