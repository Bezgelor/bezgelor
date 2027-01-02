defmodule BezgelorWorld.Zone.PathSettlerProjectsTest do
  @moduledoc """
  Settler projects (PathSettlerInfrastructure) through a real zone, on the captured world.

  Reports 3112 and 3121: "progress doesn't fill". The client looks the progress message's id up among
  the projects (PathMission.objectId, WildStar64.exe 0x1403ed09d) and reads a percent from 0 to 100;
  it got the mission's id and a share from 0 to 1. The resource units that stand in the world were not
  counted at all, only the ones the server had added. Every packet is checked by the client oracle.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Missions, Settler}
  alias BezgelorWorld.Zone.PathHooks

  @moduletag skip: not BezgelorData.DataDir.available?() && "needs the extracted client data"

  # PROJECT 1855 (Celestion, Exile): PathSettlerInfrastructure 34, twenty stacks at builder 33662. Its row names
  # no resource creature; 33666 and 33668 carry its resource spell 36895, and 22 of them stand in the world.
  @captured %{
    mission: 1855,
    project: 34,
    # The subzone the carry spell lasts in (Spell4.prerequisiteIdCasterPersistence, InSubZone).
    zone: 1580,
    builder: 33_662,
    creatures: [33_666, 33_668],
    spell: 36_895,
    count: 20,
    place: {2840.4, -927.6, -2307.9}
  }

  # PROJECT 1980 (Algoroc, Exile): PathSettlerInfrastructure 50, thirty stacks at builder 35818. No unit of its
  # resource creature 35819 was captured.
  @ringed %{
    mission: 1980,
    project: 50,
    zone: 459,
    builder: 35_818,
    creatures: [35_819],
    spell: 39_524,
    count: 30,
    place: {3694.7, -1029.0, -4534.3}
  }

  @inactive 0
  @building 1
  @built 2

  defp zone,
    do: start_zone(world_id: 51, instance_id: 870_000 + System.unique_integer([:positive]))

  defp settler(zone, project, path \\ 1, missions \\ [], connection \\ nil),
    do: enter_as(zone, project, character(missions), path, connection || connection())

  # The id of a new character with these missions stored.
  defp character(missions) do
    id = 93_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    Enum.each(missions, &MemoryStore.save_mission(id, &1))
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp enter_as(zone, project, id, path, connection) do
    enter(zone, connection,
      id: id,
      position: project.place,
      character: [level: 14, active_path: path, world_zone_id: project.zone, faction_id: 167]
    )
  end

  # A second player's connection: its packets come as `{:other, opcode, payload, verdict}`, apart from the first's.
  defp other_connection do
    test = self()
    connection(spawn_link(fn -> relay(test) end))
  end

  defp relay(test) do
    receive do
      {:sent, opcode, data, verdict} -> send(test, {:other, opcode, data, verdict})
      _ -> :ok
    end

    relay(test)
  end

  defp other_packet(opcode) do
    assert_receive {:other, ^opcode, data, verdict}, 10_000
    assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
    data
  end

  defp other_status, do: decode_status(other_packet(:server_path_settler_infrastructure_updated))

  defp other_mission_flags(mission) do
    {id, flags} = decode_mission(other_packet(:server_path_mission_update))
    if id == mission, do: flags, else: other_mission_flags(mission)
  end

  defp forget_other_packets do
    receive do
      {:other, _opcode, _data, _verdict} -> forget_other_packets()
    after
      0 -> :ok
    end
  end

  defp units(zone, project),
    do: Enum.flat_map(project.creatures, &creatures_of(zone, &1, project.place, 400.0))

  # The carry spell reaches five metres.
  defp beside(zone, guid, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    _ = Instance.info(zone)
  end

  defp use_builder(zone, guid, project) do
    [builder | _] = creatures_of(zone, project.builder, project.place, 10.0)
    beside(zone, guid, builder)
    Instance.activate_unit(zone, guid, builder.entity.guid)
  end

  defp take(zone, guid, project) do
    [unit | _] = units(zone, project)
    beside(zone, guid, unit)
    Instance.activate_unit(zone, guid, unit.entity.guid)

    assert eventually(fn -> carries?(zone, guid, project.spell) end, 5_000),
           "the resource's carry spell is not on the player"
  end

  defp assert_empty_handed(zone, guid) do
    assert eventually(fn -> not carries?(zone, guid, @captured.spell) end, 3_000),
           "the delivered resource is still carried"
  end

  defp carries?(zone, guid, spell4_id) do
    case Instance.spell_state(zone, guid) do
      %{auras: auras} -> Enum.any?(auras, &(&1.spell4_id == spell4_id))
      _ -> false
    end
  end

  defp decode_status(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 32)
    {:ok, state, r} = PacketReader.read_bits(r, 2)
    {:ok, bits, _} = PacketReader.read_bits(r, 32)
    <<percent::float-32>> = <<bits::32>>
    {id, state, percent}
  end

  defp status,
    do: decode_status(await_packet(:server_path_settler_infrastructure_updated, 10_000))

  defp decode_mission(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, _completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    {id, flags}
  end

  defp mission_flags(mission) do
    {id, flags} = decode_mission(await_packet(:server_path_mission_update, 10_000))
    if id == mission, do: flags, else: mission_flags(mission)
  end

  # Wait for the client's text `text_id` in the player's System channel.
  defp await_line(text_id) do
    text = BezgelorData.Names.text(text_id)
    assert is_binary(text)
    if chat_text(await_packet(:server_chat, 10_000)) == text, do: :ok, else: await_line(text_id)
  end

  defp chat_text(data) do
    r = PacketReader.new(data)
    {:ok, _channel, r} = PacketReader.read_bits(r, 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _from_name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  defp set_progress({world_id, instance_id}, project, progress) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      state = Map.put_new_lazy(state, :path_hooks, &PathHooks.new/0)
      put_in(state.path_hooks.settler.projects[project.project], progress)
    end)
  end

  test "using the builder starts the project, and tells an empty-handed player what to bring" do
    zone = zone()
    guid = settler(zone, @captured)
    _ = collect_packets(500)

    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 0.0}
    refute_packet(:server_path_mission_update, 300)
    assert script_errors(zone) == []
  end

  test "a unit that stands in the world gives its resource; the builder takes it and shows the progress" do
    zone = zone()
    guid = settler(zone, @captured)
    # The captured ones, and none of ours beside them.
    assert length(units(zone, @captured)) == 22
    _ = collect_packets(500)

    use_builder(zone, guid, @captured)
    assert {34, @building, +0.0} = status()

    for round <- 1..2 do
      take(zone, guid, @captured)
      use_builder(zone, guid, @captured)
      assert status() == {34, @building, 5.0 * round}
      assert mission_flags(@captured.mission) == round

      assert_empty_handed(zone, guid)
    end

    assert script_errors(zone) == []
  end

  test "a project whose units were never captured gets some round its builder, and they count" do
    zone = zone()
    assert units(zone, @ringed) == []
    guid = settler(zone, @ringed)
    assert eventually(fn -> length(units(zone, @ringed)) == 6 end, 3_000)

    # A second Settler brings no more.
    other = settler(zone, @ringed)
    assert length(units(zone, @ringed)) == 6
    Instance.leave(zone, other)
    _ = collect_packets(500)

    take(zone, guid, @ringed)
    use_builder(zone, guid, @ringed)
    assert {50, @building, percent} = status()
    assert_in_delta percent, 100 / 30, 0.01
    assert mission_flags(@ringed.mission) == 1
    assert script_errors(zone) == []
  end

  test "the last stack builds it; it stands for its time, then it can be started again" do
    zone = zone()
    guid = settler(zone, @captured)
    set_progress(zone, @captured, %{done: 19, until: nil})
    _ = collect_packets(500)

    take(zone, guid, @captured)
    use_builder(zone, guid, @captured)
    assert {34, @built, percent} = status()
    assert_in_delta percent, 100.0, 0.1

    # Half its hour later.
    set_progress(zone, @captured, %{
      done: 20,
      until: System.monotonic_time(:millisecond) + 1_800_000
    })

    assert {34, @built, percent} = next_status(&(elem(&1, 2) < 60))
    assert_in_delta percent, 50.0, 0.1

    set_progress(zone, @captured, %{done: 20, until: System.monotonic_time(:millisecond) - 1})
    assert {34, @inactive, +0.0} = next_status(&(elem(&1, 1) == @inactive))

    use_builder(zone, guid, @captured)
    assert {34, @building, +0.0} = status()
  end

  defp next_status(fun) do
    status = status()
    if fun.(status), do: status, else: next_status(fun)
  end

  test "a Settler alone finishes a project: it wants more stacks than their own mission" do
    row = BezgelorData.Paths.mission(@captured.mission)
    project = Settler.project(row)
    assert project.row.missionCount < project.count

    zone = zone()
    done = Missions.advance(Missions.new(row), row, {:add, project.row.missionCount})
    assert done.completed
    guid = settler(zone, @captured, 1, [done])
    set_progress(zone, @captured, %{done: 19, until: nil})
    _ = collect_packets(500)

    take(zone, guid, @captured)
    use_builder(zone, guid, @captured)
    assert {34, @built, _percent} = status()
    # The mission stays as it was: nothing is credited or paid twice.
    refute_packet(:server_path_mission_update, 500)
    assert script_errors(zone) == []
  end

  # LocalizedText 69200, "Objective already completed".
  @already_complete 69_200

  test "a finished project takes no parts from a Settler whose mission is done: they keep them for the next one" do
    row = BezgelorData.Paths.mission(@captured.mission)
    needed = Settler.project(row).row.missionCount
    done = Missions.advance(Missions.new(row), row, {:add, needed})

    zone = zone()
    guid = settler(zone, @captured, 1, [done])

    set_progress(zone, @captured, %{
      done: 20,
      until: System.monotonic_time(:millisecond) + 1_800_000
    })

    take(zone, guid, @captured)
    _ = collect_packets(500)

    use_builder(zone, guid, @captured)
    assert await_line(@already_complete) == :ok
    refute_packet(:server_path_mission_update, 500)
    assert carries?(zone, guid, @captured.spell)

    # Its hour is over: the part they kept is the next project's first.
    set_progress(zone, @captured, %{done: 20, until: System.monotonic_time(:millisecond) - 1})
    assert {34, @inactive, +0.0} = next_status(&(elem(&1, 1) == @inactive))
    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 5.0}
    assert script_errors(zone) == []
  end

  test "a finished project still takes the parts of a Settler whose own mission is open" do
    zone = zone()
    guid = settler(zone, @captured)

    set_progress(zone, @captured, %{
      done: 20,
      until: System.monotonic_time(:millisecond) + 1_800_000
    })

    take(zone, guid, @captured)
    _ = collect_packets(500)

    use_builder(zone, guid, @captured)
    assert mission_flags(@captured.mission) == 1

    assert_empty_handed(zone, guid)
    assert script_errors(zone) == []
  end

  test "two Settlers deliver to one project: it counts both, each mission counts its own" do
    zone = zone()
    first = settler(zone, @captured)
    second = settler(zone, @captured, 1, [], other_connection())
    _ = collect_packets(500)
    forget_other_packets()

    use_builder(zone, first, @captured)
    assert status() == {34, @building, 0.0}
    assert other_status() == {34, @building, 0.0}

    take(zone, first, @captured)
    take(zone, second, @captured)

    use_builder(zone, first, @captured)
    assert status() == {34, @building, 5.0}
    assert mission_flags(@captured.mission) == 1
    assert other_status() == {34, @building, 5.0}

    assert carries?(zone, second, @captured.spell),
           "the first Settler's delivery took the second's part"

    use_builder(zone, second, @captured)
    assert other_status() == {34, @building, 10.0}
    assert other_mission_flags(@captured.mission) == 1
    assert status() == {34, @building, 10.0}
    refute_packet(:server_path_mission_update, 500)
    assert script_errors(zone) == []
  end

  test "a Settler who leaves the zone and returns finds the project and their mission as they left them" do
    zone = zone()
    id = character([])
    guid = enter_as(zone, @captured, id, 1, connection())
    _ = collect_packets(500)

    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 0.0}
    take(zone, guid, @captured)
    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 5.0}
    assert mission_flags(@captured.mission) == 1

    # One more in hand, not delivered: it does not leave the zone with them.
    assert_empty_handed(zone, guid)
    take(zone, guid, @captured)
    assert {:ok, _entity} = Instance.leave(zone, guid)
    _ = collect_packets(500)

    assert enter_as(zone, @captured, id, 1, connection()) == guid
    assert status() == {34, @building, 5.0}
    refute carries?(zone, guid, @captured.spell)

    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 5.0}

    take(zone, guid, @captured)
    use_builder(zone, guid, @captured)
    assert status() == {34, @building, 10.0}
    assert mission_flags(@captured.mission) == 2
    assert script_errors(zone) == []
  end

  test "a zone that already ran when the ring came (no such key in its state) gets its units" do
    zone = zone()
    {world_id, instance_id} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      hooks = Map.get(state, :path_hooks) || PathHooks.new()
      Map.put(state, :path_hooks, %{hooks | settler: Map.delete(hooks.settler, :ringed)})
    end)

    settler(zone, @ringed)
    assert eventually(fn -> length(units(zone, @ringed)) == 6 end, 3_000)
    settler(zone, @ringed)
    assert length(units(zone, @ringed)) == 6
  end

  test "a Settler who comes later sees how far the project is" do
    zone = zone()
    set_progress(zone, @captured, %{done: 5, until: nil})
    settler(zone, @captured)
    assert status() == {34, @building, 25.0}
  end

  test "another path's player neither carries nor starts a project" do
    zone = zone()
    guid = settler(zone, @captured, 0)
    _ = collect_packets(500)
    use_builder(zone, guid, @captured)
    refute_packet(:server_path_settler_infrastructure_updated, 500)
  end

  describe "the rules" do
    test "units of ours stand on the ground, or at the builder's height where the terrain is unknown" do
      builder = {100.0, 50.0, 200.0}
      places = Settler.project_places(0, builder, 0, fn _x, _z -> 53.0 end)
      assert length(places) == 6
      assert Enum.all?(places, fn {_x, y, _z} -> y == 53.0 end)

      assert Enum.all?(Settler.project_places(0, builder, 0, fn _x, _z -> nil end), fn {_x, y, _z} ->
               y == 50.0
             end)
    end

    test "a built project takes no more" do
      project = Settler.project(%{objectId: 34})
      built = Settler.deliver(%{done: 19, until: nil}, project, 5, 1_000)
      assert built == %{done: 20, until: 3_601_000}
      assert Settler.deliver(built, project, 1, 2_000) == built
      assert Settler.project_status(built, project, 1_801_000) == {@built, 50.0}
      assert Settler.project_status(nil, project, 0) == {@inactive, 0.0}
    end

    test "the builder refuses parts only while the project stands and the player's mission is done" do
      standing = %{done: 20, until: 3_601_000}
      refute Settler.takes_parts?(standing, %{completed: true})
      assert Settler.takes_parts?(standing, %{completed: false})
      assert Settler.takes_parts?(%{done: 19, until: nil}, %{completed: true})
      assert Settler.takes_parts?(nil, %{completed: true})
    end

    test "every project has a creature that gives each of its resources" do
      for %{objectId: id} = row <- BezgelorData.Store.list(:path_missions),
          row.pathMissionTypeEnum == Settler.infrastructure_type() do
        assert %{resources: [_ | _]} = Settler.project(row),
               "project #{id} has no resource creature"
      end
    end
  end
end
