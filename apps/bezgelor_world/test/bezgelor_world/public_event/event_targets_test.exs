defmodule BezgelorWorld.EventTargetsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.EventTargetsTest do
  @moduledoc """
  The units of a public event's open objectives with the client table's flag 0x1000, as a member's client is told them
  (`BezgelorWorld.Zone.EventTargets`): with ServerPublicEventUnitAdd when it has both the unit and the objective, and
  taken back when the objective closes, the unit dies or is used up. The views are the connection's own
  (`BezgelorProtocol.CreatureView`): a test that reads one is the connection itself.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.PowerByProxyHelpers,
    only: [
      advance: 2,
      assert_open: 2,
      await_power: 3,
      characters: 1,
      event: 1,
      go: 3,
      hold: 2,
      open: 1,
      press: 3,
      proxy_zone: 0,
      skip_to: 2
    ]

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.PowerByProxy.Glade

  @moduletag timeout: 120_000

  @add 2
  @remove 3

  # Deep Space Exploration (447): the Engine Valves of 1853 (flags 0x1000) and the Steel Serpent Cortex of 1849 (0), both
  # named by the objective's TargetGroup.
  @marked 1853
  @plain 1849
  @valve 48_992
  # The valve's activate spell, a minigame: the use counts when the client answers that it succeeded.
  @jumpstart 47_303
  @cortex 48_996

  # Hidden Mine (262): Exterminate (flags 0x3411), whose units the event spawns.
  @mine 1020
  @contractor 31_895

  # Power by Proxy: the trees and the plants.
  @trees 2226
  @plants 2273
  @seed_pod 53_419
  @seedling 53_519
  @glade_end {120.0, -929.6, 150.0}

  # -- what the client was told ------------------------------------------------------------------

  # Every packet of the next `ms`, `{opcode, payload}` in order, of a player whose connection is the test itself.
  defp own_packets(ms), do: own_packets_until(System.monotonic_time(:millisecond) + ms)

  defp own_packets_until(deadline) do
    receive do
      {:"$gen_cast", {:send_packet, op, data}} -> [{op, data} | own_packets_until(deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  # `{unit, objective}` of each membership in an objective given with ServerPublicEventUnitAdd, in order.
  defp told(packets) do
    for {:server_public_event_unit_add, data} <- packets,
        {:ok, unit, r} = PacketReader.read_uint32(PacketReader.new(data)),
        {:ok, count, r} = PacketReader.read_uint32(r),
        {object, @add} <- operations(r, count),
        do: {unit, object}
  end

  defp operations(_reader, 0), do: []

  defp operations(reader, n) do
    {:ok, object, reader} = PacketReader.read_uint32(reader)
    {:ok, operation, reader} = PacketReader.read_bits(reader, 3)
    [{object, operation} | operations(reader, n - 1)]
  end

  # `{unit, objective}` of each membership taken back.
  defp taken(packets) do
    for {:server_public_event_unit_update, <<unit::little-32, object::little-32, @remove>>} <-
          packets,
        do: {unit, object}
  end

  defp refreshed(packets),
    do: for({:server_unit_refresh, <<unit::little-32>>} <- packets, do: unit)

  defp pairs(units, objective), do: units |> Enum.map(&{&1, objective}) |> Enum.sort()

  # -- a zone with one event -----------------------------------------------------------------------

  defp zone(id, fields) do
    definition =
      Map.merge(
        %{
          "id" => id,
          "start" => %{"kind" => "script"},
          "scope" => "instance",
          "anchor" => [0.0, 0.0, 0.0],
          "radius" => 60
        },
        fields
      )

    start_zone(
      public_events: Map.values(Definitions.parse(%{"events" => [definition]})),
      scripts: [{:map, :all, BezgelorWorld.EventTargetsTest.Spawner, nil}]
    )
  end

  defp units(zone, creature_id),
    do: for(c <- creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 120.0), do: c.entity.guid)

  defp spawn_units(zone, creature_id, position, count) do
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, count}])
    units = units(zone, creature_id)
    assert length(units) == count
    units
  end

  defp members(zone, id, n),
    do: assert(eventually(fn -> match?(%{^id => %{members: ^n}}, public_events(zone)) end, 5_000))

  # The player `id` comes in with the test (or a task) as the connection: the zone, then the view of it, as
  # `WorldEntryHandler` does. The view's session.
  defp arrive({world_id, instance_id} = zone, id, position) do
    guid =
      enter(zone, self(),
        id: id,
        position: position,
        character: [level: 45, faction_id: 167],
        health: 1_000_000
      )

    session = %{entity_guid: guid, instance_id: instance_id}
    {_packets, session} = CreatureView.enter_world(session, world_id, position)
    Map.merge(session, %{world_id: world_id, entity: %{guid: guid, position: position}})
  end

  # The player walks to `position`, as far as their view goes.
  defp look_from(session, position) do
    session = put_in(session.entity.position, position)
    CreatureView.maybe_sync(%{session_data: session}).session_data
  end

  setup do
    me = self()
    on_exit(fn -> CreatureViewers.remove_all(me) end)
  end

  # -- the rule --------------------------------------------------------------------------------------

  describe "a unit the objective names" do
    test "is told once as the event starts, one of an objective without the flag is not, and the close takes it back" do
      zone = zone(447, %{"sequence" => [[@marked, @plain]]})
      enter(zone, connection(), position: {3.0, 0.0, 3.0}, health: 1_000_000)
      valves = spawn_units(zone, @valve, {5.0, 0.0, 5.0}, 3)
      spawn_units(zone, @cortex, {8.0, 0.0, 8.0}, 1)
      assert told(collect_packets_for(500)) == [], "no event runs yet"

      assert :ok = activity(zone, {:start, 447, :gm})
      members(zone, 447, 1)
      packets = collect_packets_for(1_500)
      assert Enum.sort(told(packets)) == pairs(valves, @marked)
      assert Enum.sort(refreshed(packets)) == Enum.sort(valves)

      assert :ok = activity(zone, {:advance, 447, @marked, 5})
      packets = collect_packets_for(1_000)
      assert Enum.sort(taken(packets)) == pairs(valves, @marked)
      assert told(packets) == []
    end

    test "is told when the objective opens, before the packet that opens it, and not while another one is open" do
      zone = zone(447, %{"sequence" => [[@plain], [@marked]]})
      enter(zone, connection(), position: {3.0, 0.0, 3.0}, health: 1_000_000)
      valves = spawn_units(zone, @valve, {5.0, 0.0, 5.0}, 2)
      spawn_units(zone, @cortex, {8.0, 0.0, 8.0}, 1)

      assert :ok = activity(zone, {:start, 447, :gm})
      members(zone, 447, 1)
      assert told(collect_packets_for(1_500)) == []

      assert :ok = activity(zone, {:advance, 447, @plain, 1})
      packets = collect_packets_for(1_000)
      assert Enum.sort(told(packets)) == pairs(valves, @marked)

      # (the packet that opens the objective makes the client look at every unit again)
      order =
        for {op, _} <- packets,
            op in [:server_public_event_unit_add, :server_public_event_objective_update],
            do: op

      assert List.last(order) == :server_public_event_objective_update
    end

    test "is told to who comes into the event later, once, and again when they come back to it" do
      zone = zone(447, %{"sequence" => [[@marked, @plain]]})

      # (The first player's messages go to a process of their own: the view of the one who comes later reads what waits
      # here, and would take the units shown to the first for units it has been sent.)
      elsewhere = spawn_link(fn -> Process.sleep(:infinity) end)
      enter(zone, connection(elsewhere), position: {3.0, 0.0, 3.0}, health: 1_000_000)
      valves = spawn_units(zone, @valve, {5.0, 0.0, 5.0}, 2)
      spawn_units(zone, @cortex, {8.0, 0.0, 8.0}, 1)
      assert :ok = activity(zone, {:start, 447, :gm})
      members(zone, 447, 1)

      session = arrive(zone, 7_702, {3.0, 0.0, 3.0})
      members(zone, 447, 2)
      assert Enum.sort(told(own_packets(1_500))) == pairs(valves, @marked)

      # Out of sight the client has neither the unit nor what it was told of it.
      session = look_from(session, {2_000.0, 0.0, 0.0})
      packets = own_packets(500)
      assert List.keymember?(packets, :server_entity_destroy, 0)
      assert told(packets) == []

      look_from(session, {3.0, 0.0, 3.0})
      packets = own_packets(500)
      assert Enum.sort(told(packets)) == pairs(valves, @marked)
      # (a message about a unit the client does not have is dropped)
      created = Enum.find_index(packets, &match?({:server_entity_create, _}, &1))
      assert created < Enum.find_index(packets, &match?({:server_public_event_unit_add, _}, &1))
    end

    test "is no target any more for the player who used it" do
      zone = zone(447, %{"sequence" => [[@marked]]})
      player = enter(zone, connection(), position: {5.0, 0.0, 5.0}, health: 1_000_000)
      [valve, _other] = spawn_units(zone, @valve, {5.0, 0.0, 5.0}, 2)
      assert :ok = activity(zone, {:start, 447, :gm})
      members(zone, 447, 1)
      collect_packets_for(1_500)

      Instance.activate_unit(zone, player, valve, :cast)

      {:ok, cast_id, _} =
        @jumpstart |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

      assert taken(collect_packets_for(500)) == [], "the minigame is not won yet"

      for started_then_won <- [3, 1],
          do: Instance.client_side_interaction(zone, player, cast_id, started_then_won)

      assert taken(collect_packets_for(2_000)) == [{valve, @marked}]
    end
  end

  test "a unit the event brings is refreshed when it is registered, and its death takes it back" do
    spawn = %{"creature_id" => @contractor, "count" => 2, "radius" => 4}
    zone = zone(262, %{"objective_spawns" => %{"#{@mine}" => [spawn]}})
    player = enter(zone, connection(), position: {20.0, 0.0, 20.0}, health: 10_000_000)
    assert :ok = activity(zone, {:start, 262, :gm})
    members(zone, 262, 1)

    [first, second] = units(zone, @contractor)
    packets = collect_packets_for(1_500)
    assert Enum.sort(Enum.uniq(told(packets))) == pairs([first, second], @mine)
    assert Enum.sort(Enum.uniq(refreshed(packets))) == Enum.sort([first, second])

    damage(zone, first, player, 100_000_000)
    packets = collect_packets_for(1_000)
    assert taken(packets) == [{first, @mine}]
    assert first in refreshed(packets)
  end

  # -- Power by Proxy ---------------------------------------------------------------------------------

  test "Power by Proxy: the pods and seedlings, a grown one no more, and the rest to who comes later" do
    [a, b] = characters(2)
    Enum.each([a, b], &hold(&1, 9086))
    zone = proxy_zone()
    %{entity_guid: guid} = arrive(zone, a, @glade_end)
    assert eventually(fn -> event(zone) != nil end, 5_000), "event 512 did not start"
    members(zone, 512, 1)

    # The steps before them have no marked units; "Gain Genesis Prime powers from Drusera" names Drusera all the same.
    own_packets(500)
    skip_to(zone, @trees)
    assert_open(zone, [@trees, @plants])

    guids = fn creature_id ->
      for(c <- creatures_of(zone, creature_id, @glade_end), do: c.entity.guid)
    end

    {pods, seedlings} = {guids.(@seed_pod), guids.(@seedling)}
    assert {length(pods), length(seedlings)} == {4, 7}
    plants = Enum.sort(pairs(pods, @trees) ++ pairs(seedlings, @plants))
    assert Enum.sort(told(own_packets(1_000))) == plants

    # One seedling is grown with Drusera's power: it stays standing, and is a target no more.
    await_power(zone, guid, Glade.gift())

    %{entity: %{guid: grown, position: {x, y, z} = at}} =
      hd(creatures_of(zone, @seedling, @glade_end))

    go(zone, guid, {x + 6.0, y, z})
    own_packets(100)
    assert press(zone, guid, at) == :cast
    packets = own_packets(6_000)
    assert taken(packets) == [{grown, @plants}]
    assert grown in refreshed(packets)

    # Who comes later is told of the others.
    later =
      Task.async(fn ->
        arrive(zone, b, @glade_end)
        members(zone, 512, 2)
        told = told(own_packets(1_500))
        CreatureViewers.remove_all(self())
        told
      end)

    assert Enum.sort(Task.await(later, 20_000)) == plants -- [{grown, @plants}]

    # The plants are done: the seedlings left over are no targets, the pods still are.
    own_packets(100)

    assert eventually(
             fn -> open(zone) == [@trees] or (advance(zone, @plants) && false) end,
             10_000
           )

    gone = taken(own_packets(1_000))
    assert Enum.sort(Enum.uniq(gone)) == pairs(seedlings, @plants)
    assert script_errors(zone) == []
  end
end
