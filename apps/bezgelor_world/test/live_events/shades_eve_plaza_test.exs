defmodule BezgelorWorld.LiveEvents.ShadesEvePlazaTest do
  @moduledoc """
  Shindig Hollow in Thayd during Shade's Eve (docs/design/live-events.md, "The city plugs"): the client's own plug 3114
  lies on socket 1976, with its ground. What stands there all year stands on that ground while it is there and on the
  city's floor before and after, and the two gates of the festival's wall are open.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise
  import BezgelorWorld.LivePlugWire

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{DesignedSpawns, Instances, LiveEvents}
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.Zone.{Creatures, Instance, LiveEventHooks}

  @event "shades_eve"
  @thayd 51
  @gate 6541
  @sinsira 67_865

  setup do
    quiet_events()
    :ok
  end

  defp row do
    :ok = LiveEvents.override(@event, :on)
    assert [%{socket_id: 1976} = row] = LiveEvents.plugs(@thayd)
    :ok = LiveEvents.override(@event, :off)
    row
  end

  defp world_defs do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@thayd)
    defs
  end

  # The world's units the row names, in a world without its zone.
  defp standing(row) do
    for spawn_def <- world_defs(),
        Enum.any?(row.world_units, &Plugs.unit?(&1, spawn_def)),
        reduce: %Creatures{world_id: @thayd} do
      creatures ->
        {{:ok, _guid}, creatures} = Creatures.spawn_dynamic(creatures, spawn_def)
        creatures
    end
  end

  defp places(creatures) do
    for {guid, %{entity: entity, spawn_position: spawn}} <- creatures.creatures, into: %{} do
      assert spawn == entity.position
      {guid, {entity.creature_id, entity.position, entity.rotation}}
    end
  end

  test "the plug is there during the festival and only then" do
    assert LiveEvents.plugs(@thayd) == []
    :ok = LiveEvents.override(@event, :on)

    assert [{:up, _, {1976, 3114, 63}}] =
             plugs(Plugs.change([], LiveEvents.plugs(@thayd)))

    :ok = LiveEvents.override(@event, :off)
    assert LiveEvents.plugs(@thayd) == []
  end

  test "every unit of the world that the row moves is one unit there, on the plug's rectangle, named once" do
    row = row()
    defs = world_defs()
    assert length(row.world_units) > 10

    for unit <- row.world_units do
      assert [_one] = Enum.filter(defs, &Plugs.unit?(unit, &1)), inspect(unit)
      assert Plugs.on?(row, List.to_tuple(unit.to))
      # Up or down, never to another place.
      assert {hd(unit.at), List.last(unit.at)} == {hd(unit.to), List.last(unit.to)}
    end

    assert Enum.uniq_by(row.world_units, &{&1.creature_id, &1.at}) == row.world_units
  end

  test "who stands there all year is on the festival's ground while it is there, and on the city's after: the same unit" do
    row = row()
    creatures = standing(row)
    before = places(creatures)
    assert map_size(before) == length(row.world_units)

    # A mark the zone gave one of them at its start stays too.
    {marked, _} = Enum.find(before, fn {_, {id, _, _}} -> id == @sinsira end)
    creatures = Creatures.update(creatures, marked, &Map.put(&1, :talk, %{with: 1}))
    state = %{zone_id: @thayd, instance_id: 1, zone_creatures: creatures}

    :ok = LiveEvents.override(@event, :on)
    {held, sent} = LiveEventHooks.sync(state)
    during = held.zone_creatures |> places() |> Map.take(Map.keys(before))

    for {guid, {id, {x, y, z}, rotation}} <- before do
      unit = Enum.find(row.world_units, &Plugs.unit?(&1, %{creature_id: id, position: [x, y, z]}))
      assert {^id, place, turned} = during[guid]
      assert place == List.to_tuple(unit.to), "#{id} stands at #{inspect(place)}"

      assert turned == if(unit.rotation, do: List.to_tuple(unit.rotation), else: rotation)
      assert guid in sent
    end

    assert %{talk: %{with: 1}} = held.zone_creatures.creatures[marked]

    # A second look changes nothing.
    assert {_, []} = LiveEventHooks.sync(held)

    :ok = LiveEvents.override(@event, :off)
    {over, sent} = LiveEventHooks.sync(held)
    assert Map.take(places(over.zone_creatures), Map.keys(before)) == before
    assert Enum.sort(sent) == Enum.sort(Map.keys(before))
    assert {_, []} = LiveEventHooks.sync(over)
  end

  test "during the festival no unit of the plaza is in the decoration or under its ground" do
    row = row()
    :ok = LiveEvents.override(@event, :on)
    {:ok, data} = Store.get_creature_spawns(@thayd)

    units =
      for spawn_def <-
            DesignedSpawns.apply_moves(data.creature_spawns, @thayd) ++
              DesignedSpawns.for_world(@thayd),
          [_, _, _] = place <- [Plugs.stand(spawn_def, row.world_units).position],
          Plugs.on?(row, List.to_tuple(place)),
          do: {spawn_def.creature_id, List.to_tuple(place)}

    assert length(units) > 50
    assert for({_, place} = unit <- units, SafeSpots.find([row], place), do: unit) == []
  end

  test "who logged out under the boardwalk comes in on it, and who logged out on it is on the city's floor after the festival" do
    saved = &%{world_id: @thayd, zone_id: 1, position: &1, rotation: {0.0, 0.0, 0.0}}
    login = &elem(Instances.login_spawn(%{id: 1, name: "One"}, saved.(&1)), 0).position

    # Beside Doctor Pryzraka: the city's floor, and the boardwalk 3.3 m over it.
    under = {3705.3, -838.6, -1658.1}
    over = {3705.3, -835.3, -1658.1}

    :ok = LiveEvents.override(@event, :on)
    assert login.(over) == over
    {x, y, z} = free = login.(under)
    assert free != under
    assert y > -836.0
    assert :math.sqrt((x - 3705.3) ** 2 + (z + 1658.1) ** 2) < 10

    :ok = LiveEvents.override(@event, :off)
    assert login.(under) == under
    {_, y, _} = login.(over)
    assert y < -838.0
  end

  describe "in a zone" do
    setup do
      row = row()
      world = 970_000 + System.unique_integer([:positive])
      gates = for d <- LiveEvents.event_spawn_defs(@event), do: %{d | world_id: world}
      put_rows(%{@event => [%{row | world_id: world}]})

      # The event's own units in the test's world (`put_rows/3` puts everything back).
      key = {LiveEvents, :data}
      data = :persistent_term.get(key)
      spawns = Map.put(data.spawns, @event, %{world => gates})
      :persistent_term.put(key, %{data | spawns: spawns})

      {:ok, zone: start_zone(world_id: world), row: row}
    end

    test "the ground comes first, then the units on it; the gates stand open and go with the festival",
         %{zone: {world, instance} = zone, row: row} do
      [sinsira] = Enum.filter(world_defs(), &(&1.creature_id == @sinsira))

      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
        {{:ok, _}, creatures} = Creatures.spawn_dynamic(state.zone_creatures, sinsira)
        %{state | zone_creatures: creatures}
      end)

      here = List.to_tuple(sinsira.position)
      player = enter(zone, connection(), position: here)
      assert [%{entity: %{guid: guid, position: ^here}}] = creatures_of(zone, @sinsira, here)
      assert creatures_of(zone, @gate, here) == []
      _ = packets_so_far(zone, player)

      :ok = LiveEvents.override(@event, :on)
      came = seen(packets_so_far(zone, player))

      # Away from the city's floor, the plug, and on it again; no gate before the prop it is bound to.
      assert [{:gone, ^guid}, {:up, 15, _} | units] = came
      assert Enum.sort(for {:up, type, _} <- units, do: type) == [0, 4, 4]
      assert {:up, 0, guid} in units

      %{to: to} = Enum.find(row.world_units, &(&1.creature_id == @sinsira))
      to = List.to_tuple(to)
      assert [%{entity: %{guid: ^guid, position: ^to}}] = creatures_of(zone, @sinsira, here)

      gates = creatures_of(zone, @gate, here)
      assert length(gates) == 2
      door = ServerEntityCreate.door_type()

      for gate <- gates do
        assert %{door_open: true, spawn_def: %{entity_type: ^door, active_prop_id: prop}} = gate
        assert prop in [6_181_402, 6_168_924]
      end

      :ok = LiveEvents.override(@event, :off)
      _ = packets_so_far(zone, player)
      assert creatures_of(zone, @gate, here) == []
      assert [%{entity: %{guid: ^guid, position: ^here}}] = creatures_of(zone, @sinsira, here)
    end
  end

  # The units that came (`{:up, entity type, guid}`) and went, in order. ServerEntityCreate: unit id 32 bits, entity
  # type 6.
  defp seen(packets) do
    Enum.flat_map(packets, fn
      {:server_entity_create, <<guid::little-32, type, _::binary>>} ->
        [{:up, type &&& 0x3F, guid}]

      {:server_entity_destroy, <<guid::little-32, _::binary>>} ->
        [{:gone, guid}]

      _ ->
        []
    end)
  end
end
