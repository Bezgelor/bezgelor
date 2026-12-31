defmodule BezgelorWorld.Zone.FarsideWaysTest do
  @moduledoc """
  Report 4348 (issue 3952, "Touchdown Site Bravo", 7946, Farside): the pad on the floor of Bio-Dome 4 did nothing.

  Sixteen teleporter pads of Farside's map moved nobody, so no way led on foot from a dome to the
  Alpha Complex and from there to the landings, and the ships between the landings and the moon stood nowhere.
  Each door is walked both ways here, on the map markers of its pads; each ship is clicked.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # Every test loads the world, which can take long on a loaded machine.
  @moduletag timeout: 300_000

  @world 1421

  # {door, marker, marker of its other end}
  @doors [
    {"Bio-Dome 4 and Shady Ledge", 32_445, 32_443},
    {"Bio-Dome 4 and Sikabis Station", 32_441, 32_439},
    {"Camp Woodview and the Alpha Complex", 41_358, 41_361},
    {"Shady Ledge and the Alpha Complex", 41_360, 41_359},
    {"Silvos Overlook and the Alpha Complex", 41_363, 41_366},
    {"Sikabis Station and the Alpha Complex", 41_365, 41_364},
    {"Walker's Landing and the Alpha Complex", 41_368, 44_154},
    {"Virtue's Landing and the Alpha Complex", 41_367, 44_179}
  ]

  # {ship, faction, its marker, the landing its activate spell teleports to, that spell}
  @ships [
    {"Touchdown Site Bravo", 43_985, 167, 44_177, 20_534, 43_682},
    {"Walker's Landing", 29_721, 167, 37_627, 35_971, 43_681},
    {"Sovereign's Landing", 43_850, 166, 44_178, 35_878, 43_562},
    {"Virtue's Landing", 29_723, 166, 37_633, 35_882, 43_560}
  ]

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp zone,
    do:
      start_zone(
        world_id: @world,
        instance_id: 850_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

  # The zone's process: a crashed zone comes back by itself, empty, under the same key.
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp enter_at(zone, id, at, character \\ [level: 31]) do
    guid =
      enter(zone, connection(), id: id, position: at, character: character, health: 1_000_000)

    collect_packets(200)
    guid
  end

  defp walk(zone, guid, path) do
    for p <- path do
      Instance.player_moved(zone, guid, p, nil)
      _ = Instance.info(zone)
    end
  end

  for {door, a, b} <- @doors, {from, to} <- [{a, b}, {b, a}] do
    test "#{door}: the pad on marker #{from} carries the player to #{to}", %{id: id} do
      {x, y, z} = pad = marker(unquote(from))
      zone = zone()
      guid = enter_at(zone, id, {x + 10.0, y, z})

      walk(zone, guid, [{x + 10.0, y, z}, {x + 6.5, y, z}])

      walk(zone, guid, [{x + 1.0, y, z}, pad])
      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == @world
      assert distance(location.position, marker(unquote(to))) < 0.5
    end
  end

  test "a player who walks past a pad, 5 units beside it, is not carried", %{id: id} do
    {x, y, z} = marker(44_154)
    zone = zone()
    guid = enter_at(zone, id, {x + 12.0, y, z + 5.0})

    walk(
      zone,
      guid,
      for(dx <- [12.0, 9.0, 6.0, 3.0, 0.0, -3.0, -6.0, -9.0], do: {x + dx, y, z + 5.0})
    )

    refute_receive {:teleport_to, _}, BezgelorWorld.Teleporters.carry_delay_ms() + 500
  end

  # The client's second marker on each pad the Alpha Complex pairs end on; those of the landings have no facing.
  @facings %{
    "farside-alpha-woodview:in" => 35_936,
    "farside-alpha-woodview:out" => 35_938,
    "farside-alpha-shady-ledge:in" => 35_937,
    "farside-alpha-shady-ledge:out" => 35_939,
    "farside-alpha-silvos:in" => 35_947,
    "farside-alpha-silvos:out" => 35_949,
    "farside-alpha-sikabis:in" => 35_946,
    "farside-alpha-sikabis:out" => 35_950,
    "farside-alpha-walkers-landing:in" => 30_602,
    "farside-alpha-virtues-landing:in" => 30_603
  }

  test "a player lands facing away from the pad, as the pad's second marker does" do
    pads = Map.new(BezgelorWorld.Teleporters.all()[@world], &{&1.id, &1})

    for {id, second} <- @facings do
      {:ok, %{rotation: {expected, _, _}}} = Teleport.world_location(second)
      {yaw, _, _} = pads[id].to.rotation
      off = abs(:math.atan2(:math.sin(yaw - expected), :math.cos(yaw - expected)))
      assert off < 0.4, "#{id} lands #{Float.round(off, 2)} rad off marker #{second}"
    end
  end

  test "the pad a player lands on does not carry them back until they have left it", %{id: id} do
    zone = zone()
    process = pid(zone)
    {x, y, z} = floor = marker(32_445)
    guid = enter_at(zone, id, {x + 10.0, y, z})
    walk(zone, guid, [{x + 10.0, y, z}, {x + 6.5, y, z}, floor])
    assert_receive {:teleport_to, %{position: {lx, ly, lz} = landed}}, 8_000

    # The connection's move, as `Teleport` makes it.
    Instance.player_relocated(zone, guid, landed, nil)
    walk(zone, guid, [landed, {lx + 1.0, ly, lz}, landed])
    refute_receive {:teleport_to, _}, 1_000

    walk(zone, guid, [{lx + 10.0, ly, lz}, {lx + 6.5, ly, lz}, landed])
    assert_receive {:teleport_to, %{position: back}}, 8_000
    assert distance(back, floor) < 0.5
    assert pid(zone) == process
  end

  for {name, creature, faction, at, landing, spell} <- @ships do
    test "the Ship to #{name} stands on its marker and lands where its own spell does", %{id: id} do
      {x, y, z} = marker(unquote(at))
      near = {x + 2.0, y, z}
      zone = zone()
      process = pid(zone)
      guid = enter_at(zone, id, near, level: 31, faction_id: unquote(faction))

      assert [ship] = creatures_of(zone, unquote(creature), near, 10.0)

      assert {:ok, location} = Teleport.world_location(unquote(landing))
      assert {:ok, %{direction: :travel, to: ^location}} = Instances.portal(unquote(creature))
      assert BezgelorWorld.TransportShips.get(unquote(creature)).faction == unquote(faction)

      ship = ship.entity.guid
      Instance.activate_unit(zone, guid, ship, :cast, 1)

      <<cast_id::little-32, _::binary>> = await_spell_start(unquote(spell))
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)

      # One move only, the spell's own. The portal was used as well, from out of reach.
      moves =
        Stream.repeatedly(fn ->
          receive do
            {:connection_message, {:use_portal, ^ship}} -> :portal
            {:teleport_to, l} -> {:spell, l.position}
          after
            6_000 -> nil
          end
        end)
        |> Enum.take_while(& &1)

      assert moves == [{:spell, location.position}]
      assert pid(zone) == process
    end
  end
end
