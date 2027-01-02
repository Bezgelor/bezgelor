defmodule BezgelorWorld.Quest.JourneyToWoodhavenTest do
  @moduledoc """
  "Journey to Woodhaven" (Quest2 6805, Celestion), GitHub #1295: a Greenbough Guardian stood at the Shrine of the Guardian
  before anybody had called it, a second one at Woodhaven, and the call itself brought nobody.

  As the recordings of the retail quest have it (https://www.youtube.com/watch?v=Locb3H-F3X4, 0:04 to 1:32, and
  https://www.youtube.com/watch?v=UAxCB21ogxQ): nobody stands at the shrine; the quest ability brings a Guardian out of the
  ground for the player who used it; it sets off as they climb, under the scene "Forest Fights Back"; it is gone as it
  arrives, and the last step counts then.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketReader, TaxiFlight}
  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.ServerQuestSpellShortcut
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.ForestFightsBack
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}

  @moduletag timeout: 120_000

  @quest 6805
  @call 35_424
  # Spell4 "Q6805 - Summoned Greenbough Guardian": on the caller while their Guardian is there.
  @summoned 46_158
  @called 31_734
  @called_again 47_728
  # The marker of the climb (WorldLocation2 24672), and the end of the ride.
  @shrine {1568.969, -879.082, -3033.37}
  @woodhaven {1245.108, -949.091, -2578.344}
  # The subzone of the shrine, and the one round it.
  @shrine_zone 2839
  @celestion 1620
  @left_the_area 508_718

  setup_all do
    # (the scripts of a live server: what they bind to counts too)
    {:ok,
     zone: start_zone(world_id: 51, instance_id: 868_050, scripts: nil, load_timeout: 240_000)}
  end

  setup do
    id = 68_050_000 + 2 * System.unique_integer([:positive])

    for i <- [id, id + 1] do
      MemoryStore.reset(i)
      on_exit(fn -> MemoryStore.reset(i) end)
    end

    {:ok, id: id}
  end

  describe "the call" do
    test "nobody stands at the shrine or at Woodhaven before it", %{zone: zone} do
      for creature <- [@called, @called_again],
          do: assert(creatures_of(zone, creature, @shrine, 5_000.0) == [])
    end

    test "brings a Guardian out of the ground for the one who called, and only one", %{
      zone: zone,
      id: id
    } do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      guardian = call(zone, guid, @called)
      assert objectives(id) == [1, 0, 0]
      assert %{only_for: ^guid, birth: true} = guardian.spawn_def
      assert distance(guardian.entity.position, @shrine) < 1.0
      assert summoned?(zone, guid)

      # The button is dark while it stands: the client's reading of the spell's cast prerequisite, and the server's.
      cast(zone, guid)
      Process.sleep(2_600)
      assert guids(zone, guid) == [guardian.entity.guid]
    end

    test "can be made again when the Guardian went without its player", %{zone: zone, id: id} do
      for {objectives, state, creature} <- [
            {[1, 0, 0], 1, @called},
            {[1, 1, 0], 1, @called_again},
            {[1, 1, 1], 2, @called_again}
          ] do
        guid = at_the_shrine(zone, id, objectives, state)
        call(zone, guid, creature)
        # Logged out before the climb.
        Instance.leave(zone, guid)

        assert eventually(fn -> guids(zone, guid) == [] end, 2_000),
               "still there at #{inspect(objectives)}"

        guid = at_the_shrine(zone, id, objectives, state)
        refute summoned?(zone, guid)
        call(zone, guid, creature)
        Instance.leave(zone, guid)
        assert eventually(fn -> guids(zone, guid) == [] end, 2_000)
      end
    end

    test "a player who leaves the shrine is told to call another", %{zone: zone, id: id} do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      call(zone, guid, @called)
      collect_packets(200)
      Instance.zone_entered(zone, guid, @celestion)
      assert eventually(fn -> guids(zone, guid) == [] and not summoned?(zone, guid) end, 2_000)

      assert <<@left_the_area::little-32, _::binary>> =
               Keyword.fetch!(collect_packets(500), :server_story_panel_custom_show)

      Instance.zone_entered(zone, guid, @shrine_zone)
      call(zone, guid, @called)
    end

    test "a player who died at the shrine calls again once they are back", %{zone: zone, id: id} do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      call(zone, guid, @called)
      {world_id, instance_id} = zone

      :sys.replace_state(
        Instance.via_tuple(world_id, instance_id),
        &put_in(&1.entities[guid].health, 0)
      )

      # They wake at a Holo-Crypt, out of the shrine's subzone.
      Instance.zone_entered(zone, guid, @celestion)
      assert eventually(fn -> guids(zone, guid) == [] and not summoned?(zone, guid) end, 2_000)
      Instance.leave(zone, guid)

      guid = at_the_shrine(zone, id, [1, 0, 0])
      call(zone, guid, @called)
    end

    test "the Guardian goes with a player whose connection is lost", %{zone: zone, id: id} do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      call(zone, guid, @called)
      client = info(zone, guid).connection
      Process.unlink(client)
      Process.exit(client, :kill)
      assert eventually(fn -> guids(zone, guid) == [] end, 2_000)
      assert info(zone, guid) == nil
    end

    test "the Guardian goes with a quest that is dropped", %{zone: zone, id: id} do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      call(zone, guid, @called)
      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> guids(zone, guid) == [] and not summoned?(zone, guid) end, 2_000)
    end

    test "two at the shrine have a Guardian each, and neither sees or climbs the other's", %{
      zone: zone,
      id: id
    } do
      one = at_the_shrine(zone, id, [0, 0, 0])
      two = at_the_shrine(zone, id + 1, [0, 0, 0])
      first = call(zone, one, @called)
      second = call(zone, two, @called)
      assert first.entity.guid != second.entity.guid
      assert BezgelorProtocol.CreatureView.shown_to?(first, one)
      refute BezgelorProtocol.CreatureView.shown_to?(first, two)

      Instance.board_vehicle(zone, two, first.entity.guid, 3, 0)
      refute_receive {:connection_message, {:vehicle_route, _}}, 500

      for {guid, guardian} <- [{two, second}, {one, first}] do
        assert %{vehicle: %{creature_id: @called}} = climb(zone, guid, guardian)
        assert eventually(fn -> guids(zone, guid) == [] end, 1_000)
      end
    end

    test "its button is on the quest's own line in every step, and until the hand-in" do
      button = [{@call, ServerQuestSpellShortcut.reason_quest(), @quest}]

      for {objectives, state} <- [{[0, 0, 0], 1}, {[1, 0, 0], 1}, {[1, 1, 0], 1}, {[1, 1, 1], 2}],
          do: assert(shortcuts(log(objectives, state)) == button, inspect(objectives))

      assert shortcuts(log([1, 1, 1], 3)) == []
    end
  end

  describe "the scene" do
    test "is the ten actors' five sequences in order, each with its camera, and hides the world once it is black" do
      viewer = %{guid: 0x2000_0042, position: @shrine, faction: 167, race: 1}
      packets = viewer |> ForestFightsBack.build() |> Cinematic.packets(viewer)
      lead = ForestFightsBack.lead_ms()

      actors = for %World.ServerCinematicActorAdd{} = a <- packets, do: a.creature2_id
      assert Enum.sort(actors) == Enum.to_list(42_000..42_009)

      # VisualEffect rows whose modelSequenceIdTarget00 is ModelSequence 5645 to 5649 (Cinematic_Misc_01 to 05). The cuts
      # of the recording (https://www.youtube.com/watch?v=Locb3H-F3X4) fall on these times, counted from 0:22.07.
      played =
        for %World.ServerCinematicVisualEffectAdd{} = e <- packets,
            e.visual_effect_id in [11_096, 11_097, 11_098, 15_318, 15_319],
            uniq: true,
            do: {e.delay - lead, e.visual_effect_id}

      assert played == [
               {0, 11_096},
               {11_500, 11_097},
               {18_700, 11_098},
               {22_533, 15_318},
               {24_933, 15_319}
             ]

      attached =
        for %World.ServerCinematicCameraAttach{} = a <- packets, do: {a.delay - lead, a.attach_id}

      assert attached == [{-lead, 7}, {11_500, 8}, {18_700, 9}, {22_533, 10}, {24_933, 11}]

      # The first camera comes through black (type 2), from the climb on: 1.5 s to black, 0.9 s of it, 1.4 s out of it
      # (0:19.65, 0:21.2 and 0:22.07 to 0:23.5 of the recording). The others are cuts.
      changes =
        for %World.ServerCinematicCameraTransition{} = t <- packets,
            do: {t.delay, t.type, t.duration_start, t.duration_mid, t.duration_end}

      assert [{0, 2, to_black, black, 1_400} | cuts] = changes
      assert {to_black, black, to_black + black} == {1_500, 900, lead}
      assert Enum.map(cuts, &Tuple.delete_at(&1, 0)) == List.duplicate({0, 0, 0, 0}, 4)

      hidden =
        for %World.ServerCinematicActorVisibility{unit_id: 0} = v <- packets,
            do: {v.delay, v.hide}

      assert hidden == [{to_black, true}]
    end
  end

  describe "the ride" do
    test "the Guardian sets off as the player climbs, under the scene, and nobody is left at the shrine",
         %{zone: zone, id: id} do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      flight = climb(zone, guid, call(zone, guid, @called))

      assert %{
               splines: [%{spline_id: 9447, points: [start | _], cycle_ms: ms}],
               origin: %{position: start},
               vehicle: %{creature_id: @called}
             } = flight

      # 676 m at 10 m/s: 68.2 to 68.4 s on the recordings.
      assert_in_delta ms, 68_000, 700
      assert distance(start, @shrine) < 5.0

      assert_action(zone, {:cinematic, ^guid, BezgelorWorld.Cinematic.ForestFightsBack})
      assert eventually(fn -> guids(zone, guid) == [] and not summoned?(zone, guid) end, 1_000)
      assert objectives(id) == [1, 1, 0]

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      # No time on the pad, no climb, no turn and no descent: the spline and nothing else.
      assert [%{kind: :hold, ms: 0}, %{kind: :spline} = leg] = state.session_data.taxi_flight.legs
      refute Map.has_key?(leg, :turn)
    end

    test "it is gone as it arrives, its rider drops to the ground, and the last step counts then, once",
         %{zone: zone, id: id} do
      # (the tests' own waits are short: a vehicle that waited for its rider or stayed parked would show)
      for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
        old = Application.get_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, 5_000)
        on_exit(fn -> Application.put_env(:bezgelor_world, key, old) end)
      end

      guid = at_the_shrine(zone, id, [0, 0, 0])
      flight = climb(zone, guid, call(zone, guid, @called))
      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      # The player ends the scene at once: the ride goes on.
      Instance.cinematic_state(zone, guid, 3)
      collect_packets(300)
      assert objectives(id) == [1, 1, 0]
      assert is_map_key(state.session_data, :taxi_flight)

      state = fly(state)
      refute is_map_key(state.session_data, :taxi_flight)
      ops = 500 |> collect_packets() |> Enum.map(&elem(&1, 0))
      assert :server_vehicle_passenger_remove in ops
      assert :server_entity_destroy in ops
      assert eventually(fn -> objectives(id) == [1, 1, 1] end, 1_000)
      assert quest_state(id) == 2

      {x, ground, z} = flight.destination.position
      assert distance(flight.destination.position, @woodhaven) < 15.0
      assert {:ok, %{position: {^x, seat, ^z}}} = Instance.get_entity(zone, guid)
      assert seat > ground
      assert creatures_of(zone, @called_again, @woodhaven, 100.0) == []
    end

    test "a player who logs out on the way is at Woodhaven, and can ride again", %{
      zone: zone,
      id: id
    } do
      guid = at_the_shrine(zone, id, [0, 0, 0])
      flight = climb(zone, guid, call(zone, guid, @called))
      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      state = TaxiFlight.land(state)
      assert state.session_data.entity.position == flight.destination.position
      Instance.leave(zone, guid)
      assert scene?(collect_packets(300))
      assert objectives(id) == [1, 1, 0]
      refute_received {:connection_message, {:vehicle_route, _}}

      ride_again(zone, id, [1, 1, 0], 1)
      assert eventually(fn -> objectives(id) == [1, 1, 1] end, 1_000)
      assert quest_state(id) == 2
    end

    test "one who has done the ride can ask for another until the hand-in", %{zone: zone, id: id} do
      ride_again(zone, id, [1, 1, 1], 2)
      assert quest_state(id) == 2
    end
  end

  # -- helpers

  # The call of a player whose climb is done already, the ride it brings, and no scene a second time.
  defp ride_again(zone, id, objectives, state) do
    guid = at_the_shrine(zone, id, objectives, state)
    since = System.system_time(:millisecond)
    guardian = call(zone, guid, @called_again)
    flight = climb(zone, guid, guardian)
    assert %{splines: [%{spline_id: 9447}], vehicle: %{creature_id: @called}} = flight
    # The climb itself does not do the last step, and it plays the player no scene.
    refute scene?(collect_packets(300))

    assert for(
             %{at: at, action: {:cinematic, ^guid, _} = scene} <- Instance.scripts(zone, :log),
             at >= since,
             do: scene
           ) == []

    assert objectives(id) == objectives
    assert eventually(fn -> guids(zone, guid) == [] end, 1_000)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    fly(state)
    collect_packets(500)
  end

  # The scene as the player's client gets it: its actors. (The zone's list of actions keeps the last hundred of the whole
  # zone: how many of a player's scenes are in it goes down as others act.)
  defp scene?(packets), do: Enum.any?(packets, &match?({:server_cinematic_actor_add, _}, &1))

  defp at_the_shrine(zone, id, objectives, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    {x, y, z} = @shrine

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z - 2.5},
        character: [level: 13],
        health: 1_000
      )

    # (the tests share the zone, and it may hear of a lost connection only during the next one: the player leaves, and the
    # Guardian with them, before that)
    on_exit(fn -> Instance.leave(zone, guid) end)
    Instance.zone_entered(zone, guid, @shrine_zone)
    collect_packets(200)
    guid
  end

  # The quest ability, 2 s of casting: the Guardian it brings, for the caller.
  defp call(zone, guid, creature_id) do
    before = at_shrine(zone)
    cast(zone, guid)
    assert eventually(fn -> at_shrine(zone) -- before != [] end, 5_000), "nobody came to the call"
    assert [{^creature_id, unit}] = at_shrine(zone) -- before

    [guardian] =
      Enum.filter(creatures_of(zone, creature_id, @shrine, 30.0), &(&1.entity.guid == unit))

    assert guardian.spawn_def[:only_for] == guid, "it came for everybody"
    guardian
  end

  defp at_shrine(zone) do
    for creature <- [@called, @called_again],
        unit <- creatures_of(zone, creature, @shrine, 30.0),
        do: {creature, unit.entity.guid}
  end

  defp cast(zone, guid),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @call,
        target_id: 0,
        client_cast_id: 1
      })

  # The client's ClientVehicleBoard on the Guardian: the flight the zone asks of the player's connection.
  defp climb(zone, guid, guardian) do
    Instance.board_vehicle(zone, guid, guardian.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    flight
  end

  # (the empty wait, then the spline)
  defp fly(state) do
    %{ref: ref} = state.session_data.taxi_flight
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    state
  end

  # The Guardians that stand for `player`.
  defp guids(zone, player) do
    for creature <- [@called, @called_again],
        unit <- creatures_of(zone, creature, @shrine, 5_000.0),
        unit.spawn_def[:only_for] == player,
        do: unit.entity.guid
  end

  defp summoned?(zone, guid),
    do:
      Enum.any?(info(zone, guid)[:auras] || %{}, fn {_, aura} -> aura.spell4_id == @summoned end)

  defp info({world_id, instance_id}, guid),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]

  defp objectives(id), do: saved(id)[:objectives]
  defp quest_state(id), do: saved(id)[:state]
  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}

  defp log(objectives, state),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  defp shortcuts(log) do
    for {:server_quest_spell_shortcut, data} <- Abilities.entry_packets(log) do
      {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
      {:ok, source, _reader} = PacketReader.read_bits(reader, 32)
      {spell, reason, source}
    end
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp connection_state({world_id, instance_id} = zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid,
        entity: entity
      }
    }
  end
end
