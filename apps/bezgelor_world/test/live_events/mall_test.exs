defmodule BezgelorWorld.LiveEvents.MallTest do
  @moduledoc """
  The SuperMall-in-the-Sky behind the Winterfest switch (docs/design/live-events.md): off by
  default, the city teleporters and Papa Phineas, a private instance with its standing cast, the
  way out, and what closing the event does.
  """
  use BezgelorWorld.ScriptCase

  alias BezgelorData.Instances, as: Data
  alias BezgelorWorld.{Instances, LiveEvents}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Matching.Data, as: Finder
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, LiveEventHooks, PortalPads, VisibilityGates}

  @mall 3094
  # A world with no spawns of its own to try the teleporters' zone in.
  @illium 22
  @thayd 51

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)
  end

  defp event_units(state),
    do:
      for(
        {_, %{spawn_def: %{live_event: _}} = c} <- state.zone_creatures.creatures,
        do: c.entity.creature_id
      )
      |> Enum.sort()

  # The units kept standing for a hand-in are hidden from a player who has none.
  defp shown_units(state) do
    kept =
      state
      |> Map.get(:event_hand_ins, %{})
      |> VisibilityGates.hand_in_hidden(QuestLog.new())

    event_units(update_in(state.zone_creatures.creatures, &Map.drop(&1, MapSet.to_list(kept))))
  end

  defp empty(world_id),
    do: %{zone_id: world_id, instance_id: 1, zone_creatures: %Creatures{world_id: world_id}}

  describe "the switch" do
    test "Winterfest is off unless scheduled or forced on, and a GM override wins" do
      # The mall is its own event since the 1.2.7 split: Winterfest keeps the cities, supermall the mall.
      assert %{live_event_id: 14, public_event_ids: [671], world_ids: []} =
               LiveEvents.get("winterfest")

      assert %{public_event_ids: [], world_ids: [@mall]} = LiveEvents.get("supermall")
      refute LiveEvents.active?("supermall")

      refute LiveEvents.active?("winterfest")
      refute LiveEvents.active?("nothing")
      refute LiveEvents.world_open?(@mall)
      assert LiveEvents.world_open?(@illium)

      LiveEvents.schedule(["winterfest", "supermall"])
      assert LiveEvents.active() == ["winterfest", "supermall"]
      assert LiveEvents.world_open?(@mall)

      assert :ok = LiveEvents.override("winterfest", :off)
      refute LiveEvents.active?("winterfest")
      assert :ok = LiveEvents.override("winterfest", :auto)
      assert LiveEvents.active?("winterfest")

      LiveEvents.schedule([])
      assert :ok = LiveEvents.override("winterfest", :on)
      assert LiveEvents.active?("winterfest")
      assert {:error, :unknown_event} = LiveEvents.override("nothing", :on)
    end

    test "the GM command lists and switches" do
      assert BezgelorWorld.LiveEvents.Commands.run([], %{}) =~
               "winterfest (Protostar Winterfest): off"

      assert BezgelorWorld.LiveEvents.Commands.run(["winterfest", "on"], %{}) =~
               "on (GM override on"

      assert BezgelorWorld.LiveEvents.Commands.run(["winterfest", "auto"], %{}) =~
               "off (schedule)"

      assert BezgelorWorld.LiveEvents.Commands.run(["x", "on"], %{}) =~ "No event x"
    end
  end

  describe "the capital cities" do
    test "the teleporter, Papa Phineas and the ColdCash vendor stand only while the event is on" do
      for {world, expected} <- [
            {@illium, [68_648, 68_653, 72_585]},
            {@thayd, [68_652, 68_654, 72_585]}
          ] do
        # (and the Snowtron Smash's ring: the ice field and the city's Snowtron)
        expected = Enum.sort(expected ++ [70_816, if(world == @illium, do: 70_852, else: 70_853)])
        # Off: only those that take in a quest stand, kept back for a player with one to hand in.
        {state, _} = LiveEventHooks.sync(empty(world))
        assert shown_units(state) == []

        hand_ins = event_units(state)

        # (every event, so no other one leaves a unit for a hand-in)
        for %{id: id} <- LiveEvents.definitions(), do: LiveEvents.override(id, :on)
        {state, added} = LiveEventHooks.sync(state)
        assert length(added) + length(hand_ins) == length(event_units(state))
        assert state.event_hand_ins == %{}
        # The event's own units (the city's Winterfest dailies) stand beside these two.
        assert Enum.sort(expected -- event_units(state)) == []
        # Asked again, nothing is doubled.
        {state, []} = LiveEventHooks.sync(state)
        assert Enum.sort(expected -- event_units(state)) == []

        for %{id: id} <- LiveEvents.definitions(), do: LiveEvents.override(id, :off)
        {state, []} = LiveEventHooks.sync(state)
        assert shown_units(state) == []
        assert Enum.sort(event_units(state)) == Enum.sort(hand_ins)
      end
    end

    test "an instance of a world gets none of them" do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)
      assert {_, []} = LiveEventHooks.sync(%{empty(@illium) | instance_id: 2})
    end
  end

  describe "the way in and out" do
    test "the teleporters are clickable portals into the mall, the exit leads out" do
      for teleporter <- [68_653, 68_654] do
        assert {:ok, %{direction: :enter, world_id: @mall, type: 1, levels: {10, 50}}} =
                 Instances.portal(teleporter)

        assert PortalPads.clickable_portal?(teleporter)
      end

      assert {:ok, %{direction: :exit, type: 3}} = Instances.portal(68_926)
      assert PortalPads.clickable_portal?(68_926)
    end

    test "a private expedition for one to five players, not in the group finder" do
      assert Rules.kind(@mall) == :expedition
      assert Rules.max_players(@mall) == 5
      assert Rules.lockout_period(@mall) == :none
      assert Data.validate(Data.for_world(@mall)) == []
      refute Enum.any?(Finder.maps(), &(&1.world_id == @mall and Finder.available?(&1)))
    end

    test "players appear at the Grand Entrance" do
      assert %{world_location_id: 47_085, position: {x, _y, z}} =
               Data.start(Data.for_world(@mall))

      assert_in_delta x, 594.6, 0.1
      assert_in_delta z, 81.2, 0.1
    end

    test "closed while the event is off: no entry, and a login inside goes back where it came from" do
      session = %{character_id: 1, world_id: @illium, instance_id: 1}

      assert {:error, :event_closed} =
               Instances.destination(session, %{world_id: @mall, position: :entrance})

      spawn = %{
        world_id: @mall,
        zone_id: 4671,
        position: {594.6, -896.3, 81.2},
        rotation: {0.0, 0.0, 0.0}
      }

      character = %{id: 999_999_001, name: "Shopper", faction_id: 167, bind_point_id: 0}
      assert {%{world_id: world, instance_id: 1}, _} = Instances.login_spawn(character, spawn)
      refute world == @mall
    end
  end

  describe "the standing cast" do
    setup do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)

      zone =
        start_zone(
          world_id: @mall,
          instance_id: 4_201,
          instance: %{kind: :expedition, difficulty: 0, defeated: []}
        )

      %{zone: zone}
    end

    defp units(zone) do
      {:ok, pid} = {:ok, GenServer.whereis({:via, Registry, {BezgelorWorld.ZoneRegistry, zone}})}
      :sys.get_state(pid).zone_creatures.creatures |> Map.values()
    end

    test "every placed unit spawns: greeter, exit portal, Papa Phineas, shoppers, markers", %{
      zone: zone
    } do
      units = units(zone)
      # (the units of a station the run does not finish stay out of the mall)
      closed =
        BezgelorWorld.PublicEvent.Run.closed_creatures(
          BezgelorWorld.PublicEvent.Definitions.get(679)
        )

      placed = Data.spawns(Data.for_world(@mall), :normal)
      {absent, standing} = Enum.split_with(placed, &(&1.creature_id in closed))
      assert length(units) == length(standing)
      assert absent == [] or not Enum.any?(units, &(&1.entity.creature_id in closed))
      ids = MapSet.new(units, & &1.entity.creature_id)

      for id <- [68_635, 68_926, 72_563, 72_564, 68_349],
          do: assert(id in ids, "creature #{id}")

      # AutoMania's 68270 stands in the mall only while that station is open.
      assert 68_270 in ids == 68_270 not in closed
    end

    test "using the exit portal and answering yes sends the player through it", %{zone: zone} do
      exit_unit = Enum.find(units(zone), &(&1.entity.creature_id == 68_926))
      {x, y, z} = exit_unit.entity.position
      conn = connection()
      guid = enter(zone, conn, position: {x + 1.0, y, z}, character: [level: 20])
      collect_packets(200)

      Instance.activate_unit(zone, guid, exit_unit.entity.guid, :cast, 7)
      assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 3_000
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)

      unit = exit_unit.entity.guid
      assert_receive {:connection_message, {:use_portal, ^unit}}, 3_000
    end
  end
end
