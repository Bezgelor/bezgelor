defmodule BezgelorWorld.Zone.ObstacleCourseTest do
  @moduledoc """
  GitHub #3210 (report 3639): Back to Basic (challenge 956), the obstacle course of Legion's Way in
  Illium, had a timer and nothing to run to. Drill Sergeant Corvia now shows the runner one target after
  the other, as in a retail recording, and the fifteenth ends the challenge
  (`BezgelorWorld.Scripts.ObstacleCourse`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.{ObstacleCourse, ObstacleCourseTarget}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @illium 22
  @course 4429
  # Beside Drill Sergeant Corvia, and a place off the course's way.
  @start {-3009.5, -905.2, -534.0}
  @aside {-3006.0, -905.2, -520.0}

  setup_all do
    instance = 956_000 + System.unique_integer([:positive])
    targets = for {creature, _} <- ObstacleCourse.targets(), do: creature

    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@illium, instance, %{
        id: @illium,
        scripts: [
          {:creature, [56_446], ObstacleCourse, nil},
          {:creature, targets, ObstacleCourseTarget, nil}
        ]
      })

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@illium, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@illium, instance}}
  end

  setup %{zone: zone} do
    {:ok, guid: arrive(zone)}
  end

  test "the client has the fifteen places in the course's zone, and the medals ask for time alone" do
    places =
      for id <- 43_616..43_630 do
        {:ok, wl} = BezgelorData.get_world_location(id)
        assert {wl.worldId, wl.worldZoneId} == {@illium, @course}
        {wl.position0, wl.position1, wl.position2}
      end

    targets = for {_, place} <- ObstacleCourse.targets(), do: place
    assert length(targets) == 15
    for target <- targets, do: assert(Enum.any?(places, &(apart(&1, target) < 0.01)))
    for place <- places, do: assert(Enum.any?(targets, &(apart(&1, place) < 0.01)))

    info = Challenge.info(ObstacleCourse.challenge())
    assert info.time_tiered
    assert Challenge.goal(info, 0) == 1
    assert info.tiers == [0, 18_000, 25_000]
  end

  test "no target stands while nobody runs the challenge", %{zone: zone} do
    assert eventually(fn -> targets(zone) == [] end, 4_000)
    Process.sleep(2 * ObstacleCourse.watch_ms())
    assert targets(zone) == []
  end

  test "one target after the other, for the runner alone; the last one ends the challenge", %{
    zone: zone,
    guid: guid
  } do
    run(zone, guid)

    for {{creature, place}, n} <- Enum.with_index(ObstacleCourse.targets(), 1) do
      assert eventually(fn -> newest(zone) == creature end, 4_000), "target #{n} did not come"
      [target] = targets(zone, creature)
      assert apart(target.entity.position, place) < 0.01
      assert CreatureView.shown_to?(target, guid)
      refute CreatureView.shown_to?(target, guid + 1)
      assert running?(zone, guid), "over before target #{n}"
      Instance.player_moved(zone, guid, place, nil)
    end

    assert eventually(fn -> not running?(zone, guid) end, 4_000), "the finish did not end it"
    assert %{completion_count: 1, last_tier: 3} = record(zone, guid)
    assert eventually(fn -> targets(zone) == [] end, 4_000)
  end

  test "a target counts only when it is the next one", %{zone: zone, guid: guid} do
    run(zone, guid)
    [{first, _}, {second, second_place} | _] = ObstacleCourse.targets()
    assert eventually(fn -> newest(zone) == first end, 4_000)

    {_, finish} = List.last(ObstacleCourse.targets())
    Instance.player_moved(zone, guid, finish, nil)
    Process.sleep(1_000)
    assert running?(zone, guid)
    assert newest(zone) == first

    # Nor the second one's place while the first still stands.
    {x, y, z} = second_place
    Instance.player_moved(zone, guid, {x + 1.0, y, z - 1.0}, nil)
    Process.sleep(1_000)
    assert targets(zone, second) == []
  end

  test "abandoned and started again, the course begins at the first target", %{
    zone: zone,
    guid: guid
  } do
    run(zone, guid)
    [{first, place}, {second, _} | _] = ObstacleCourse.targets()
    assert eventually(fn -> newest(zone) == first end, 4_000)
    Instance.player_moved(zone, guid, place, nil)
    assert eventually(fn -> newest(zone) == second end, 4_000)

    assert activity(zone, {:challenge, guid, :abandon, ObstacleCourse.challenge(), 1}) == :ok
    assert eventually(fn -> targets(zone) == [] end, 4_000)

    Instance.player_moved(zone, guid, @start, nil)
    run(zone, guid)
    assert eventually(fn -> newest(zone) == first end, 4_000)
  end

  test "the sergeant sends the runner off, and an arrow points to each target", %{
    zone: zone,
    guid: guid
  } do
    [sergeant] = creatures_of(zone, 56_446, @start, 10.0)
    in_view(zone, guid, sergeant)
    _ = collect_packets_for(500)
    run(zone, guid)
    [{first, place}, {second, _} | _] = ObstacleCourse.targets()
    assert eventually(fn -> newest(zone) == first end, 4_000)
    in_view(zone, guid, hd(targets(zone, first)))
    # (The test connection can be behind the zone: read up to what it has sent by now.)
    sent = packets_so_far(zone, guid)
    assert Enum.any?(sent, fn {op, _} -> op == :server_chat end), "she said nothing"
    assert arrows(zone, sent) == [first]

    Instance.player_moved(zone, guid, place, nil)
    assert eventually(fn -> newest(zone) == second end, 4_000)
    assert arrows(zone, packets_so_far(zone, guid)) == [second]
  end

  # -- helpers ------------------------------------------------------------------------------

  defp arrive(zone) do
    guid =
      enter(zone, connection(),
        id: 95_000 + System.unique_integer([:positive]),
        position: @aside,
        character: [level: 20, faction_id: 166, world_zone_id: @course],
        health: 100_000
      )

    # The zone is shared. Corvia clears a departed runner's targets on her next watch.
    on_exit(fn ->
      Instance.remove_entity(zone, guid)
      assert eventually(fn -> targets(zone) == [] end, 4_000)
    end)

    guid
  end

  defp run(zone, guid) do
    id = ObstacleCourse.challenge()
    assert activity(zone, {:challenge, guid, :unlock, id, 1}) == :ok
    assert activity(zone, {:challenge, guid, :activate, id, 1}) == :ok
    assert running?(zone, guid)
  end

  defp running?(zone, guid),
    do: Map.has_key?(challenges(zone, guid).active, ObstacleCourse.challenge())

  defp record(zone, guid), do: challenges(zone, guid).records[ObstacleCourse.challenge()]
  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp targets(zone) do
    Enum.flat_map(ObstacleCourse.targets(), fn {creature, _} -> targets(zone, creature) end)
  end

  defp targets(zone, creature), do: creatures_of(zone, creature, @start, 200.0)

  # The Creature2 of the last target of the order that stands (the one before it goes a moment later).
  defp newest(zone) do
    case List.last(targets(zone)) do
      nil -> nil
      unit -> unit.entity.creature_id
    end
  end

  # The arrows sent: the Creature2 each one points to (ServerSpellStart: cast, spell, root and parent
  # spell, caster, an unused field, primary target).
  defp arrows(zone, packets) do
    units = Map.new(targets(zone), &{&1.entity.guid, &1.entity.creature_id})

    for {:server_spell_start, data} <- packets,
        {spell, target} = start(data),
        spell == ObstacleCourse.arrow(),
        do: units[target]
  end

  defp start(data) do
    r = PacketReader.new(data)
    {:ok, _cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, _caster, r} = PacketReader.read_uint32(r)
    {:ok, _unused, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {spell, target}
  end

  # A creature's packets go to the connections that have it (`CreatureViewers`): the client's own notes each unit it is
  # sent, the test's is told.
  defp in_view(zone, guid, unit) do
    %{connection: connection} =
      :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[guid]

    BezgelorWorld.CreatureViewers.add(unit.entity.guid, connection)
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove_all(connection) end)
  end

  defp apart({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
