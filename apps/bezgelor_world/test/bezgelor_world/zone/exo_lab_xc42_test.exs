defmodule BezgelorWorld.Zone.ExoLabXc42Test do
  @moduledoc """
  Exo-Lab XC42 (world 1833), the lab under the Unstable Ground of Flamedancer Enclave, Malgrave: the place of "A Great
  Discovery" (7375 Exile, 8551 Dominion), "A Race Against Time" (7376), "No Time to Lose" (7377) and "Defenders of the
  Cube" (7384). GitHub #2598 and #3865: nobody could go in, so Artemis Zin was nowhere to be located.

  `exo-lab-xc42.json` is the lab; what is read off the recordings, derived or a guess is said there and in
  docs/design/designed-values.md ("Exo-Lab XC42"). The scenes inside are `BezgelorWorld.Quest.ExoLabXc42SceneTest`.

  Through the real handlers; the test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{EntityId, TimeScale}
  alias BezgelorData.Instances, as: Data
  alias BezgelorData.Store
  alias BezgelorDb.Characters
  alias BezgelorProtocol.{Connection, PacketReader, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{DesignedSpawns, Instances}
  alias BezgelorWorld.Instances.{Manager, Rules}
  alias BezgelorWorld.Quest.{Info, KillCredit, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceHooks, InstanceSupervisor, PortalPads}

  @moduletag timeout: 300_000

  @lab 1833
  @malgrave 1061
  @floor_creature 36_236
  @floor {2228.5, -868.4, 3767.0}
  @landing 29_456
  @west_dais 29_589
  @mesa 29_485
  @arch 32_703
  @exit 37_523
  @body 36_606
  @constructs [35_924, 35_925, 35_926, 35_927, 35_928]
  @kevo 36_265
  @accepted 1
  @achieved 2
  @completed 3
  @sides %{exile: {167, 7375}, dominion: {166, 8551}}

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp spawn_defs, do: InstanceHooks.spawn_defs(Data.for_world(@lab), :normal)

  describe "the data" do
    test "world 1833 is a small quest map that starts on the pad of its east room" do
      doc = Data.for_world(@lab)
      assert doc["slug"] == "exo-lab-xc42"
      assert Data.validate(doc) == []
      assert Rules.kind(@lab) == :micro
      assert Rules.instanced?(@lab)
      assert %{position: at, yaw: yaw, world_location_id: @landing} = Data.start(doc)
      assert distance(at, marker(@landing)) < 0.01
      assert yaw == 0.0
    end

    test "both teleporter pads lead out, walked into, without a dialog" do
      assert {:ok, %{direction: :exit}} = Instances.portal(@exit)
      assert PortalPads.walk_in?(@exit)
      assert PortalPads.radius_of(@exit) == 4.0

      at = for %{creature_id: @exit, position: p} <- spawn_defs(), do: List.to_tuple(p)
      assert length(at) == 2

      for id <- [@landing, @west_dais],
          do: assert(Enum.any?(at, &(distance(&1, marker(id)) < 0.01)))
    end

    test "seventeen constructs for 7384, and its giver on the way in" do
      constructs = for %{creature_id: id} <- spawn_defs(), id in @constructs, do: id
      assert length(constructs) == 17
      assert Enum.uniq(Enum.sort(constructs)) == @constructs

      # Together they are worth more than the whole step.
      {:ok, %{objectives: [step]}} = Info.get(7384)
      assert constructs |> Enum.map(&KillCredit.permille(step, &1)) |> Enum.sum() >= 1000

      # The giver lies beside the landing, on the marker no table names.
      assert [%{position: body}] = Enum.filter(spawn_defs(), &(&1.creature_id == @body))
      assert distance(List.to_tuple(body), marker(44_841)) < 0.01
    end

    test "only this lab's constructs come back; no other instance's units do" do
      # (every phase: a phase's spawns come with their event)
      back =
        for doc <- Data.all(),
            difficulty <- [:normal, :veteran],
            spawn <- Data.spawns(doc, difficulty),
            %{respawn_time_ms: ms} = InstanceHooks.spawn_def(spawn, nil),
            ms != 0,
            uniq: true,
            do: {doc["slug"], spawn.creature_id, ms}

      assert Enum.sort(back) == for(id <- @constructs, do: {"exo-lab-xc42", id, 240_000})
    end

    test "nothing of the lab stands about in Malgrave any more" do
      ids = DesignedSpawns.creature_ids(@malgrave)
      for id <- [@kevo | @constructs], do: refute(MapSet.member?(ids, id), "#{id}")
    end
  end

  # -- through the handlers ----------------------------------------------------------

  setup do
    limit = Application.get_env(:bezgelor_world, :instance_creation_limit)

    on_exit(fn ->
      TimeScale.put_factor!(1)

      if limit,
        do: Application.put_env(:bezgelor_world, :instance_creation_limit, limit),
        else: Application.delete_env(:bezgelor_world, :instance_creation_limit)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [{@malgrave, 1}] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    # Malgrave is a whole continent: let its zone load before anyone enters it.
    pid =
      case InstanceSupervisor.start_instance(@malgrave, 1, %{id: @malgrave, name: "Isigrol"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 240_000)
    # (the Augmented Bucktooths near the floor would kill a player who stands there)
    for %{entity: %{guid: guid, creature_id: id}} <-
          Instance.creatures_in_range({@malgrave, 1}, @floor, 90.0),
        id != @floor_creature,
        do: :ok = Instance.update_creature({@malgrave, 1}, guid, &lay_down/1)

    :ok
  end

  defp lay_down(%{ai: %{} = ai} = creature), do: %{creature | ai: %{ai | state: :dead}}
  defp lay_down(creature), do: creature

  # A player of `side` at the floor, with `quests` (`{id, state, objectives}`) in the log.
  defp player(side, quests) do
    {faction, _discovery} = @sides[side]
    {x, y, z} = @floor
    account = create_account()

    character =
      create_character!(account.id, %{
        faction_id: faction,
        level: 45,
        world_id: @malgrave,
        world_zone_id: 1948,
        location_x: x,
        location_y: y,
        location_z: z
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    for {id, state, objectives} <- quests do
      MemoryStore.save_quest(character.id, %{
        id: id,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })
    end

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {character, log_in(state, character)}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    # The instance occupancy cast reaches the Manager before the next call.
    _ = Manager.call(:list)
    state
  end

  defp guid(character), do: EntityId.player(character.id)

  defp position(state, character) do
    {:ok, entity} = Instance.get_entity(state.session_data.zone_key, guid(character))
    entity.position
  end

  # The player walks through `points`; the connection knows where they are, as it does from their moves.
  defp walk(state, character, points) do
    key = state.session_data.zone_key
    for p <- points, do: Instance.player_moved(key, guid(character), p, nil)
    _ = Instance.info(key)
    put_in(state.session_data.entity.position, List.last(points))
  end

  # The Unstable Ground is used, as ClientActivateUnitCast asks for it, and the zone sends the player on.
  defp use_floor(character) do
    [%{entity: %{guid: floor}}] =
      Enum.filter(
        Instance.creatures_in_range({@malgrave, 1}, @floor, 5.0),
        &(&1.entity.creature_id == @floor_creature)
      )

    # (SetBusy: nobody else uses it in the first seconds after a use)
    wait_until(fn -> Instance.get_creature({@malgrave, 1}, floor)[:busy] != true end, 10_000)
    Instance.activate_unit({@malgrave, 1}, guid(character), floor, :cast, 1)
    assert_receive {:teleport_to, location}, 8_000
    location
  end

  defp go_in(state, character) do
    {:ok, _packets, state} = Teleport.teleport_to(state, use_floor(character))
    enter_world(state)
  end

  # Onto the pad of `marker_id` from beside it, and through its portal, as the connection does it.
  defp go_out(state, character, marker_id) do
    {x, y, z} = at = marker(marker_id)
    state = walk(state, character, [{x, y, z - 12.0}, {x, y, z - 6.0}, at])
    assert_receive {:use_portal, unit}, 3_000
    {_packets, state} = Instances.portal_interact(state, unit)
    assert_receive {:teleport_to, location}, 3_000
    {:ok, _packets, state} = Teleport.teleport_to(state, location)
    enter_world(state)
  end

  defp to_the_floor(state, character), do: walk(state, character, [@floor])

  defp assert_inside(state, character) do
    assert {@lab, instance} = state.session_data.zone_key
    assert instance > 1
    assert distance(position(state, character), marker(@landing)) < 0.5
  end

  defp assert_on_the_mesa(state, character) do
    assert state.session_data.zone_key == {@malgrave, 1}
    assert distance(position(state, character), marker(@mesa)) < 1.0
  end

  defp objectives(character, quest),
    do: get_in(MemoryStore.dump(character.id), [:quests, quest, :objectives])

  defp quest_state(character, quest),
    do: get_in(MemoryStore.dump(character.id), [:quests, quest, :state])

  for side <- [:exile, :dominion] do
    test "#{side}: the floor leads to the pad of the east room, and arriving there is the step; both pads lead to the Mesa" do
      {_faction, discovery} = @sides[unquote(side)]
      {character, state} = player(unquote(side), [{discovery, @accepted, [0]}])

      location = use_floor(character)
      assert objectives(character, discovery) == [0]
      {:ok, _packets, state} = Teleport.teleport_to(state, location)
      assert objectives(character, discovery) == [0]
      state = enter_world(state)
      assert_inside(state, character)
      wait_until(fn -> objectives(character, discovery) == [1] end)

      # The pad is a way out: it does not throw the arriving player out again, not even as they turn on it.
      {x, y, z} = marker(@landing)
      state = walk(state, character, [{x, y, z + 0.5}, {x + 1.0, y, z}])
      refute_receive {:use_portal, _}, 500

      state = go_out(state, character, @landing)
      assert_on_the_mesa(state, character)

      # In again, into the same lab, and out by the west room.
      state = state |> to_the_floor(character) |> go_in(character)
      assert_inside(state, character)
      state = go_out(state, character, @west_dais)
      assert_on_the_mesa(state, character)
    end
  end

  test "whatever a player holds of the lab's quests, they get in" do
    # The first is done where the floor counted it before the lab could be entered.
    done = {7375, @achieved, [1]}
    closed = {7375, @completed, [1]}

    for quests <- [
          [done],
          [closed],
          [closed, {7376, @accepted, [0, 0, 0, 0]}],
          [closed, {7376, @accepted, [1, 1, 0, 0]}, {7384, @accepted, [300]}],
          [closed, {7376, @achieved, [1, 1, 1, 1]}, {7384, @achieved, [1000]}],
          [closed, {7376, @completed, [1, 1, 1, 1]}, {7384, @completed, [1000]}]
        ] do
      {character, state} = player(:exile, quests)
      state = go_in(state, character)
      assert_inside(state, character)

      for {id, quest_state, progress} <- quests do
        assert quest_state(character, id) == quest_state, "#{inspect(quests)}: #{id}"
        assert objectives(character, id) == progress
      end

      _ = Connection.leave_world(state)
    end
  end

  test "with ten new instances in the hour: a message, no credit, and the floor works again afterwards" do
    Application.put_env(:bezgelor_world, :instance_creation_limit, {0, 3_600_000})
    {character, state} = player(:exile, [{7375, @accepted, [0]}])

    assert {:error, :limit_exceeded, [{:server_generic_error, data}], state} =
             Teleport.teleport_to(state, use_floor(character))

    # GenericError 0x6E, "you have entered too many instances recently".
    assert {:ok, 0x6E, _} = PacketReader.read_bits(PacketReader.new(data), 8)
    assert state.session_data.zone_key == {@malgrave, 1}
    assert distance(position(state, character), @floor) < 1.0
    assert objectives(character, 7375) == [0]

    Application.put_env(:bezgelor_world, :instance_creation_limit, {10, 3_600_000})
    state = go_in(state, character)
    assert_inside(state, character)
    wait_until(fn -> objectives(character, 7375) == [1] end)
  end

  test "going back into one's own running lab does not count against the limit; a new one does" do
    Application.put_env(:bezgelor_world, :instance_creation_limit, {1, 3_600_000})
    {character, state} = player(:exile, [{7375, @accepted, [0]}])
    state = go_in(state, character)
    lab = state.session_data.zone_key

    state =
      Enum.reduce(1..3, state, fn _, state ->
        state = go_out(state, character, @landing)
        state = state |> to_the_floor(character) |> go_in(character)
        assert state.session_data.zone_key == lab
        state
      end)

    state = go_out(state, character, @landing)
    :ok = Instances.force_reset(lab)
    state = to_the_floor(state, character)

    assert {:error, :limit_exceeded, _, _} =
             Teleport.teleport_to(state, use_floor(character))
  end

  test "Artemis Zin is located in the arch, and nowhere before it" do
    {character, state} =
      player(:exile, [{7375, @completed, [1]}, {7376, @accepted, [0, 0, 0, 0]}])

    {x, y, z} = @floor
    state = walk(state, character, [{x + 1.0, y, z}, @floor])
    state = go_in(state, character)
    {ax, ay, az} = marker(@arch)

    # The landing, whose room has the arch for its exit; the round room; and 8 m before the arch.
    for place <- [{116.2, -9.4, 190.0}, {116.0, -9.4, 135.0}, {ax + 8.0, ay, az}] do
      assert objectives(character, 7376) == [0, 0, 0, 0]
      walk(state, character, [place])
      Process.sleep(200)
    end

    assert objectives(character, 7376) == [0, 0, 0, 0]

    walk(state, character, [{ax, ay, az}])
    wait_until(fn -> objectives(character, 7376) == [1, 0, 0, 0] end)
  end

  test "Defenders of the Cube: enough constructs for its step, and the killed ones are back after a while" do
    {character, state} = player(:exile, [{7375, @completed, [1]}, {7384, @accepted, [500]}])
    state = go_in(state, character)
    key = state.session_data.zone_key

    constructs = fn ->
      for %{entity: %{creature_id: id, health: health} = e, ai: ai} <-
            Instance.creatures_in_range(key, {0.0, 0.0, 120.0}, 400.0, true),
          id in @constructs and health > 0 and ai.state != :dead,
          do: e.guid
    end

    assert length(constructs.()) == 17
    # (240 s in the game)
    TimeScale.put_factor!(60)

    sturdy = &%{&1 | health: 10_000_000, max_health: 10_000_000}
    :ok = Instance.update_entity(key, guid(character), sturdy)

    # (its step counts in thousandths, a construct for more the harder it is: four to eight do the half that is left)
    killed =
      Enum.reduce_while(constructs.(), 0, fn unit, killed ->
        walk(state, character, [Instance.get_creature(key, unit).entity.position])
        Instance.damage_creature(key, unit, guid(character), 10_000_000)
        _ = Instance.info(key)

        if objectives(character, 7384) == [1000],
          do: {:halt, killed + 1},
          else: {:cont, killed + 1}
      end)

    assert killed in 4..8
    assert quest_state(character, 7384) == @achieved
    assert length(constructs.()) == 17 - killed
    assert wait_until(fn -> length(constructs.()) == 17 end, 20_000)
  end

  test "who logs out inside comes back inside; who was inside as the server stopped wakes at the floor" do
    {character, state} =
      player(:exile, [{7375, @completed, [1]}, {7376, @accepted, [1, 0, 0, 0]}])

    state = go_in(state, character)
    key = state.session_data.zone_key

    state = Connection.leave_world(state)
    _ = Manager.call(:list)
    character = Characters.get_character(character.id)
    state = log_in(state, character)
    assert state.session_data.zone_key == key

    state = Connection.leave_world(state)
    _ = Manager.call(:list)
    :ok = Instances.force_reset(key)
    InstanceSupervisor.stop_instance(@lab, elem(key, 1))
    character = Characters.get_character(character.id)
    assert character.world_id == @lab
    state = log_in(state, character)
    assert state.session_data.zone_key == {@malgrave, 1}
    assert distance(position(state, character), @floor) < 5.0
    assert objectives(character, 7376) == [1, 0, 0, 0]
    assert state |> go_in(character) |> assert_inside(character)

    # With no place of return on record it is the lab's entrance, not a bind point.
    assert %{world_id: @malgrave, position: entrance} = Instances.default_return(@lab, character)
    assert distance(entrance, @floor) < 3.0
  end
end
