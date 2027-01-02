defmodule BezgelorWorld.Scripts.LancerInterceptTest do
  @moduledoc """
  "Lancer Intercept" (public event 287, Southern Auroria; GitHub #369) had no definition: the twelve Decryption Stations of
  the Gold Legion Listening Post could not be used, and nobody came aboard the Starlance.

  Handing in Technician Bayliss's call (7660) starts it, a won window at a station decrypts a message, the teleporter
  leads aboard, Lancer Stonework's death wins it, and who is aboard is put back (`BezgelorWorld.Scripts.LancerIntercept`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, refute_offered: 3]

  import BezgelorWorld.ShiphandHelpers,
    only: [advance: 4, await_status: 5, await_teleport: 1, event: 2, move: 3, objective: 3, wl: 1]

  alias BezgelorData.Store
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.LancerIntercept
  alias BezgelorWorld.Zone.ClientSideInteractions

  @olyssia 22
  @event 287
  @decrypt 1096
  @kill 1114
  @call 7660
  @dominion 166
  @exile 167

  # WorldZones: the post, the ship's far end, Southern Auroria around the post, and "Auroria", the map's zone over the
  # bridge.
  @post 2019
  @starlance 2021
  @auroria 1303
  @over_the_bridge 1547

  @station 37_767
  @use_station 40_710
  @captain 37_764
  @teleporter 37_793
  # creature_spawns.json, world 22: Technician Bayliss.
  @bayliss_at {-988.2576, -919.3406, -1340.551}
  # WorldLocation2: the post's middle, the teleporter, the bridge.
  @middle 29_889
  @teleporter_at 40_213
  @bridge 29_849

  # QuestState
  @achieved 2
  @completed 3
  # CSIResponse
  @failed 0
  @succeeded 1
  @started 3

  defp zone do
    start_zone(
      world_id: @olyssia,
      instance_id: 870_000 + System.unique_integer([:positive]),
      public_events: [Definitions.get(@event)],
      scripts: [
        {:map, :all, LancerIntercept, nil},
        {:public_event, [@event], LancerIntercept.Event, nil},
        {:creature, [@teleporter], LancerIntercept.Teleporter, nil}
      ]
    )
  end

  # A player at Technician Bayliss with the call in the state `call` (nil: never taken).
  defp player(zone, call, faction \\ @dominion) do
    id = 9_287_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if call,
      do:
        MemoryStore.save_quest(id, %{
          id: @call,
          state: call,
          flags: 0,
          objectives: [],
          reset: nil
        })

    guid =
      enter(zone, connection(),
        id: id,
        position: beside(@bayliss_at, 2.0),
        health: 10_000,
        character: [level: 20, faction_id: faction, world_zone_id: @auroria]
      )

    # (The crew of the ship attacks.)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  defp running?(zone), do: match?(%{status: :active}, event(zone, @event))

  defp stations(zone), do: creatures_of(zone, @station, wl(@middle), 60.0)

  defp count(zone), do: objective(zone, @event, @decrypt).count

  # A press of a station, and what the client answers its window with.
  defp use_station(zone, guid, station, answer) do
    move(zone, guid, beside(station.entity.position, 2.0))
    Instance.activate_unit(zone, guid, station.entity.guid, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start([@use_station], 5_000)
    Instance.client_side_interaction(zone, guid, cast_id, @started)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
    # (the spell's global cooldown)
    Process.sleep(500)
  end

  defp at?({x, y, z}, location) do
    {lx, ly, lz} = wl(location)
    abs(x - lx) < 0.5 and abs(y - ly) < 0.5 and abs(z - lz) < 0.5
  end

  defp teleporter?(zone), do: creatures_of(zone, @teleporter, wl(@teleporter_at), 3.0) != []

  test "the call starts it, the stations decrypt, the teleporter leads aboard and the captain's death wins" do
    zone = zone()
    guid = player(zone, @achieved)
    Instance.zone_entered(zone, guid, @post)
    [first, second | others] = stations(zone)
    assert length(others) == 10
    refute running?(zone)
    refute_offered(zone, guid, first)

    Instance.quest_complete(zone, guid, @call, 0, false)
    await_status(zone, @event, @decrypt, :active, 10_000)
    assert eventually(fn -> event(zone, @event).members == 1 end, 3_000)
    assert_offered(zone, guid, first)

    # Every won window counts, at the same station too; a lost one does not.
    use_station(zone, guid, first, @succeeded)
    assert eventually(fn -> count(zone) == 1 end, 3_000)
    use_station(zone, guid, first, @failed)
    use_station(zone, guid, first, @succeeded)
    assert eventually(fn -> count(zone) == 2 end, 3_000)
    use_station(zone, guid, second, @succeeded)
    assert eventually(fn -> count(zone) == 3 end, 3_000)
    refute teleporter?(zone)

    advance(zone, @event, @decrypt, 21)
    await_status(zone, @event, @kill, :active, 5_000)
    assert_action(zone, {:talking_head, ^guid, 3_741})
    assert eventually(fn -> teleporter?(zone) end, 3_000)
    assert [captain] = creatures_of(zone, @captain, wl(@bridge), 5.0)

    move(zone, guid, wl(@teleporter_at))
    assert %{world_id: @olyssia, position: aboard} = await_teleport(5_000)
    assert at?(aboard, LancerIntercept.Teleporter.aboard())
    move(zone, guid, aboard)
    Instance.zone_entered(zone, guid, @starlance)

    # Nobody leaves the event aboard, whatever zone the client names there.
    move(zone, guid, beside(captain.entity.position, 3.0))
    Instance.zone_entered(zone, guid, @over_the_bridge)
    Process.sleep(2_500)
    assert event(zone, @event).members == 1
    damage(zone, captain.entity.guid, guid, 100_000_000)
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 5_000)
    assert eventually(fn -> not teleporter?(zone) end, 3_000)

    assert %{position: back} = await_teleport(20_000)
    assert at?(back, LancerIntercept.ashore())
    assert script_errors(zone) == []
  end

  test "who has answered the call starts it by coming into the post, after the rest; a latecomer aboard is put back" do
    zone = zone()
    stranger = player(zone, nil)
    Instance.zone_entered(zone, stranger, @post)
    Process.sleep(500)
    refute running?(zone)

    guid = player(zone, @completed)
    Instance.zone_entered(zone, guid, @post)
    assert eventually(fn -> running?(zone) end, 3_000)
    assert eventually(fn -> event(zone, @event).members == 2 end, 3_000)
    Instance.zone_entered(zone, stranger, @auroria)
    assert eventually(fn -> event(zone, @event).members == 1 end, 5_000)

    assert :ok = activity(zone, {:stop, @event, :failure})
    assert eventually(fn -> not running?(zone) end, 3_000)
    Instance.zone_entered(zone, guid, @auroria)
    Instance.zone_entered(zone, guid, @post)
    Process.sleep(500)
    refute running?(zone)

    move(zone, guid, wl(LancerIntercept.Teleporter.aboard()))
    Instance.zone_entered(zone, guid, @starlance)
    assert %{position: back} = await_teleport(20_000)
    assert at?(back, LancerIntercept.ashore())
    assert script_errors(zone) == []
  end

  test "a captain killed just before stands on his bridge again, and the teleporter takes the Dominion only" do
    zone = zone()
    exile = player(zone, nil, @exile)
    Instance.zone_entered(zone, exile, @post)
    [captain] = creatures_of(zone, @captain, wl(@bridge), 5.0)
    damage(zone, captain.entity.guid, exile, 100_000_000)

    assert :ok = activity(zone, {:start, @event, :gm})
    await_status(zone, @event, @decrypt, :active, 5_000)
    use_station(zone, exile, hd(stations(zone)), @succeeded)
    assert count(zone) == 0

    advance(zone, @event, @decrypt, 24)
    await_status(zone, @event, @kill, :active, 5_000)
    assert_action(zone, {:spawn, @captain, _, _})
    assert eventually(fn -> teleporter?(zone) end, 3_000)

    move(zone, exile, wl(@teleporter_at))
    refute_receive {:teleport_to, _}, 1_500
    assert script_errors(zone) == []
  end

  test "the client's rows: the window, the calls, the places" do
    {:ok, spell} = Store.get(:spells, @use_station)
    assert %{id: 366} = ClientSideInteractions.row(spell)

    for {location, zone_id} <- [
          {LancerIntercept.Teleporter.aboard(), @starlance},
          {LancerIntercept.ashore(), @post}
        ] do
      assert {:ok, %{worldId: @olyssia, worldZoneId: ^zone_id}} =
               Store.get_world_location(location)

      assert LancerIntercept.aboard?(wl(location)) == (zone_id == @starlance)
    end

    assert LancerIntercept.aboard?(wl(@bridge))
    refute LancerIntercept.aboard?(wl(@teleporter_at))
  end
end
