defmodule BezgelorWorld.Zone.CreatureIndexLongLegTest do
  @moduledoc """
  The creature index files a creature in every cell its leg's box covers, and it is kept up even with
  the index switched off. A leg can be kilometres long (a pet leads its owner by the owner's velocity,
  and a teleport reads as an enormous one), which meant a hundred thousand cells and a stalled zone.
  A box past the cap is filed as `:mobile` instead: every query looks at it.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.Path.Tracking
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, InstanceSupervisor, Pets}

  @max_cells 64

  defp one_creature do
    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(Creatures.new(51), %{creature_id: 67_602, position: [10.0, 0.0, 10.0]})

    {cs, guid}
  end

  defp leg(length, now),
    do: %{from: {10.0, 0.0, 10.0}, to: {10.0 + length, 0.0, 10.0 + length}, started_at: now, arrives_at: now + 10_000}

  defp guids(creatures), do: creatures |> Enum.map(& &1.entity.guid) |> Enum.sort()

  # The creature is half way along the leg after 5 s: both ways of asking must find it there, and the
  # view must show it there.
  defp assert_found_half_way(cs, guid, length, now) do
    half = {10.0 + length / 2, 0.0, 10.0 + length / 2}
    later = now + 5_000

    assert guids(Creatures.in_range_walk(cs, half, 30.0, false, later)) == [guid]
    assert guids(Creatures.in_range_index(cs, half, 30.0, false, later)) == [guid]
    assert guids(Creatures.in_range_index(cs, {-5_000.0, 0.0, 5_000.0}, 30.0, false, later)) == []

    {newcomers, drop} = Creatures.view_diff(cs, half, 200.0, 250.0, MapSet.new(), MapSet.new(), later)
    assert Enum.map(newcomers, &elem(&1, 0)) == [guid]
    assert Enum.empty?(drop)
  end

  test "a very long move leg is filed as mobile, not cell by cell" do
    {cs, guid} = one_creature()
    now = System.monotonic_time(:millisecond)
    cs = Creatures.update(cs, guid, &Map.put(&1, :move, leg(8_000.0, now)))

    assert cs.grid_cells[guid] == :mobile
    assert map_size(cs.grid) == 0
    assert Creatures.index_consistent?(cs)
    assert_found_half_way(cs, guid, 8_000.0, now)

    # Back to a standing creature: one cell again, and nothing left in the mobile set.
    cs = Creatures.update(cs, guid, &Map.put(&1, :move, nil))
    assert [_] = cs.grid_cells[guid]
    assert cs.grid_mobile == %{}
  end

  test "an ordinary leg is still filed cell by cell" do
    {cs, guid} = one_creature()
    now = System.monotonic_time(:millisecond)
    cs = Creatures.update(cs, guid, &Map.put(&1, :move, leg(150.0, now)))

    assert length(cs.grid_cells[guid]) in 2..@max_cells
    assert cs.grid_mobile == %{}
    assert_found_half_way(cs, guid, 150.0, now)
  end

  test "a path that bends out of the box of its two ends is found on the bend, and a tether holds its walker" do
    {cs, guid} = one_creature()
    now = System.monotonic_time(:millisecond)
    # 100 m east, 100 m north, 100 m back west: half way it is 100 m east of both ends.
    points = [{110.0, 0.0, 10.0}, {110.0, 0.0, 110.0}, {10.0, 0.0, 110.0}]
    walking = Creatures.update(cs, guid, &CreatureCombat.script_path(&1, points, 10.0, now))
    later = now + 15_000

    for find <- [&Creatures.in_range_walk/5, &Creatures.in_range_index/5] do
      assert guids(find.(walking, {110.0, 0.0, 60.0}, 5.0, false, later)) == [guid]
      assert guids(find.(walking, {10.0, 0.0, 60.0}, 30.0, false, later)) == []
    end

    assert Creatures.index_consistent?(walking)

    tether = %{
      cc_state: 20,
      expires_at: now + 60_000,
      tether: %{anchor_id: 1, anchor_position: {10.0, 0.0, 10.0}, length: 8.0}
    }

    held =
      Creatures.update(
        cs,
        guid,
        &(&1 |> Map.put(:auras, %{1 => tether}) |> CreatureCombat.script_path(points, 10.0, now))
      )

    assert Creatures.get(held, guid, later).entity.position == {18.0, 0.0, 10.0}
  end

  # A player report after 1.2.13: the Lopp of 3145 vanished 440 m along its way, a loop of 1,695 m that ends beside its
  # start: its cells were those of the two ends alone.
  test "whoever keeps up with the traveler of a tracking mission has it in view all the way" do
    plans =
      for %{"mission_id" => id} <- Tracking.records(),
          {:ok, plan} <- [Tracking.plan(id)],
          do: plan

    assert 3145 in Enum.map(plans, & &1.mission_id)

    for plan <- plans, leg <- plan.legs do
      # It stands where the leg begins, which begins at 0.
      {{:ok, guid}, cs} =
        Creatures.spawn_dynamic(Creatures.new(plan.world_id), %{
          creature_id: plan.creature_id,
          position: Tuple.to_list(hd(leg.points))
        })

      walking =
        Creatures.update(cs, guid, &CreatureCombat.script_path(&1, leg.points, leg.speed, 0))

      %{move: %{arrives_at: arrives}} = walking.creatures[guid]

      for now <- 0..arrives//5_000 do
        at = Creatures.get(walking, guid, now).entity.position

        assert {_, []} =
                 Creatures.view_diff_index(
                   walking,
                   at,
                   200.0,
                   220.0,
                   MapSet.new([guid]),
                   MapSet.new(),
                   now
                 ),
               "mission #{plan.mission_id}: out of view after #{now} ms, at #{inspect(at)}"
      end
    end
  end

  test "a very long walked path (patrol or wander) is filed as mobile too" do
    {cs, guid} = one_creature()

    cs =
      Creatures.update(cs, guid, fn c ->
        %{c | ai: %AI{c.ai | state: :patrol, movement_start_time: 0, movement_path: [{10.0, 0.0, 10.0}, {9_000.0, 0.0, 9_000.0}]}}
      end)

    assert cs.grid_cells[guid] == :mobile
    assert map_size(cs.grid) == 0
    assert Creatures.index_consistent?(cs)
  end

  test "a teleport with a pet out files no more than the cap for the pet" do
    instance_id = 920_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(51, instance_id, %{id: 51, name: "long leg"})
    on_exit(fn -> InstanceSupervisor.stop_instance(51, instance_id) end)
    zone = {51, instance_id}
    # The zone has loaded its spawns.
    _ = :sys.get_state(pid, 180_000)

    {x, y, z} = home = {4_587.5, -1_109.6, -4_053.0}
    guid = EntityId.player(9_700_000 + System.unique_integer([:positive]))

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "Porter",
      level: 20,
      position: home,
      rotation: {0.0, 0.0, 0.0},
      health: 100_000,
      max_health: 100_000
    }

    connection = spawn(fn -> Process.sleep(:infinity) end)
    character = %{id: 9_700_001, class: 2, race: 1, level: 20, total_xp: 0, faction_id: 166}
    :ok = Instance.enter(zone, entity, character, connection)

    spec = %{effect: %{dataBits00: 59_846, durationTime: 0}, spell4_id: 42_814, cast_root: 1}
    :sys.replace_state(pid, &Pets.summon(&1, guid, spec), 60_000)
    Process.sleep(1_000)

    pet_guid =
      pid
      |> :sys.get_state(60_000)
      |> Map.fetch!(:zone_creatures)
      |> Map.fetch!(:creatures)
      |> Enum.find_value(fn {g, c} -> if get_in(c, [:spawn_def, :pet]), do: g end)

    assert pet_guid, "no pet was summoned"

    # A combat pet more than combat_pet_catch_up_distance from its owner is placed beside it, with no leg to
    # walk (release 1.2.1); the long leg of this case is the walk the catch-up would have replaced.
    saved = Application.get_env(:bezgelor_world, :combat_pet_catch_up_distance)
    Application.put_env(:bezgelor_world, :combat_pet_catch_up_distance, 1.0e9)

    on_exit(fn ->
      if saved == nil,
        do: Application.delete_env(:bezgelor_world, :combat_pet_catch_up_distance),
        else: Application.put_env(:bezgelor_world, :combat_pet_catch_up_distance, saved)
    end)

    for i <- 1..12 do
      Instance.player_moved(zone, guid, {x + i * 0.9, y, z}, {0.0, 0.0, 0.0})
      Process.sleep(125)
    end

    Instance.player_relocated(zone, guid, {x + 6_000.0, y, z + 3_000.0}, {0.0, 0.0, 0.0})

    {longest, most_cells} =
      Enum.reduce(1..40, {0.0, 0}, fn _, {longest, most} ->
        Process.sleep(100)
        zc = :sys.get_state(pid, 60_000).zone_creatures

        length =
          case zc.creatures[pet_guid] do
            %{move: %{from: {a, _, b}, to: {c, _, d}}} -> :math.sqrt((a - c) ** 2 + (b - d) ** 2)
            _ -> 0.0
          end

        cells = if is_list(zc.grid_cells[pet_guid]), do: length(zc.grid_cells[pet_guid]), else: 0
        {max(longest, length), max(most, cells)}
      end)

    assert longest > 1_000.0, "the teleport gave the pet no long leg (#{longest} m): the test lost its case"
    assert most_cells <= @max_cells, "#{most_cells} cells filed for a leg of #{round(longest)} m"
  end
end
