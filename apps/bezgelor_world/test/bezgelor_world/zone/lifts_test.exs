defmodule BezgelorWorld.Zone.LiftsTest do
  @moduledoc """
  The Arboretum's pit lift (Exo-Lab 71, world 990; reports 142, 143, 148, 231, 233, 328, 330, 331):
  what the data says about it (a Platform unit the capture parked on the pit floor, and the client's
  own spline from there to the lab floor), how the zone spawns it, and when it goes.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{Creatures, Lifts}

  @world 990
  @lift_creature 36_162
  @spline 10_881
  # The capture of the unit (NexusForever EverstarGrove.sql, "Eldan Lift") and the lab floor.
  @captured {-191.3209, -1154.89, -3214.109}
  @captured_yaw -2.816263
  @lab_floor_y -1119.1

  defp dist({ax, ay, az}, {bx, by, bz}), do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp record, do: hd(Lifts.for_world(@world))

  defp lift do
    {:ok, lift} = Lifts.build(0x4000_0001, record())
    lift
  end

  describe "what the client data says" do
    test "the unit is a lift platform" do
      assert {:ok, row} = BezgelorData.get_creature(@lift_creature)
      assert row.description =~ "lift platform elevator"
      assert Map.get(row, :creation_type) == 11
    end

    test "the capture has one Platform unit there, parked: the zone's spawn data matches" do
      {:ok, zone} = Store.get_creature_spawns(@world)

      assert [captured] =
               for(s <- Map.get(zone, :object_spawns, []), s.creature_id == @lift_creature, do: s)

      assert captured.entity_type == 11
      [x, y, z] = captured.position
      assert dist({x, y, z}, @captured) < 0.01

      # The record places the unit where the capture did.
      [rx, ry, rz] = record()["position"]
      assert dist({rx, ry, rz}, @captured) < 0.01
    end

    test "the client's spline 10881 runs from the capture to the lab floor and faces as the capture does" do
      assert {:ok, spline} = Store.get_spline(@spline)
      assert spline.world_id == @world
      nodes = spline.nodes
      # The unit travels nodes 1..n-2 (BezgelorCore.Spline).
      first = hd(tl(nodes))
      last = hd(tl(Enum.reverse(nodes)))

      assert dist({first.position0, first.position1, first.position2}, @captured) < 0.3
      assert abs(last.position1 - @lab_floor_y) < 1.0

      # Its facing quaternion (x, y, z, w) is a turn about the vertical: the capture's rotation.
      yaw = 2 * :math.atan2(first.facing1, first.facing3)
      yaw = if yaw > :math.pi(), do: yaw - 2 * :math.pi(), else: yaw
      assert abs(yaw - @captured_yaw) < 0.01
    end
  end

  describe "the zone spawns it" do
    test "the world's spawn definitions carry one lift, a plain Platform unit at its captured height" do
      {:ok, defs, designed} = Creatures.world_spawn_defs(@world)
      assert [lift_def] = for(d <- defs, d.creature_id == @lift_creature, do: d)
      assert lift_def in designed
      assert lift_def.entity_type == 11
      assert lift_def.keep_height
      assert lift_def.plain
      assert lift_def.lift["spline"] == @spline
    end

    test "another world has its own, and a world without a record has none" do
      # MAU 9000's lift
      assert [%{creature_id: 33_250, lift: %{"spline" => 9_835}}] = Lifts.spawn_defs(22)
      assert Lifts.for_world(870) == []
      assert Lifts.spawn_defs(870) == []
    end

    test "it is created for the client as a Platform unit with the explicit state, nothing to fight" do
      [spawn_def] = Lifts.spawn_defs(@world)
      {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
      [creature] = Map.values(cs.creatures)

      packet = ServerEntityCreate.from_creature(creature)
      assert packet.entity_type == 11
      assert packet.creature_id == @lift_creature
      assert packet.stats == []
      assert packet.initial_commands == :explicit

      {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
      r = PacketReader.new(PacketWriter.to_binary(writer))
      {:ok, _guid, r} = PacketReader.read_bits(r, 32)
      assert {:ok, 11, r} = PacketReader.read_bits(r, 6)
      # The NonPlayer layout: CreatureId 18, QuestChecklistIdx 8.
      assert {:ok, @lift_creature, r} = PacketReader.read_bits(r, 18)
      assert {:ok, 0, _r} = PacketReader.read_bits(r, 8)

      assert BezgelorWorld.Spell.Unit.attackable?(%{entity_type: 11}) == false
    end

    test "the zone indexes it as a lift with both ends and a trip of 3.87 s" do
      [spawn_def] = Lifts.spawn_defs(@world)
      {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
      assert [{guid, lift}] = Map.to_list(Lifts.index(cs))
      assert guid == hd(Map.values(cs.creatures)).entity.guid

      assert dist(lift.bottom, @captured) < 0.3
      assert abs(elem(lift.top, 1) - @lab_floor_y) < 1.0
      assert_in_delta lift.up.cycle_ms, 3874.0, 5.0
      assert lift.down.mode == 3
    end
  end

  describe "when it goes" do
    defp at(lift, y_offset \\ 0.0), do: put_elem(lift.bottom, 1, elem(lift.bottom, 1) + y_offset)

    test "a player standing on it for the boarding time takes it up; a passer-by does not" do
      lift = lift()
      on_it = %{1 => at(lift)}

      {lift, nil} = Lifts.step(lift, 10_000, on_it)
      assert lift.waiting == %{1 => 10_000}
      {lift, nil} = Lifts.step(lift, 10_000 + lift.board_ms - 1, on_it)
      assert {_lift, {:go, :top}} = Lifts.step(lift, 10_000 + lift.board_ms, on_it)

      # Walking past: seen once, gone before the boarding time.
      {passing, nil} = Lifts.step(lift(), 5_000, on_it)
      {passing, nil} = Lifts.step(passing, 5_500, %{})
      assert passing.waiting == %{}
      {_passing, nil} = Lifts.step(passing, 5_000 + lift.board_ms + 1, on_it)
    end

    test "it goes on the zone's own clock, which is negative (System.monotonic_time)" do
      # The zone times everything with System.monotonic_time(:millisecond), which the BEAM starts
      # far below zero (about -576_460_752_000 ms): a lift that only goes once `now` passes 0
      # never goes. On a test server a player stood on it for 40 s and no trip was sent.
      now = System.monotonic_time(:millisecond)
      assert now < 0

      lift = lift()
      on_it = %{1 => at(lift)}

      {lift, nil} = Lifts.step(lift, now, on_it)
      assert {_lift, {:go, :top}} = Lifts.step(lift, now + lift.board_ms, on_it)

      # Through the zone's tick, as the instance runs it.
      {state, sent} = tick_state(lift(), on_it, [now, now + 1_500])
      assert [commands] = sent
      assert Enum.any?(commands, &match?(%{type: :set_position_spline, spline_id: @spline, mode: 0}, &1))
      assert %{moving: %{to: :top}} = the_lift(state)
    end

    test "a player on the pit floor beside it is on it; one on the lab floor above is not" do
      lift = lift()
      {x, y, z} = lift.bottom
      # On the pit floor (1.7 m below the platform's origin), within reach.
      pit_floor = {x + 1.0, y - 1.7, z}
      lab_floor = {x, @lab_floor_y, z}

      {l, nil} = Lifts.step(lift, 0, %{1 => pit_floor, 2 => lab_floor})
      assert Map.keys(l.waiting) == [1]
    end

    test "a trip is the spline's 3.87 s; it arrives, waits, and nothing interrupts it" do
      lift = lift()
      on_it = %{1 => at(lift)}
      # Start a trip through the zone's own path.
      {state, sent} = tick_state(lift, on_it, [0, 1_500])

      assert [commands] = sent
      assert Enum.any?(commands, &match?(%{type: :set_position_spline, spline_id: @spline, mode: 0, speed: -1.0}, &1))
      assert %{moving: %{to: :top}} = the_lift(state)

      # The zone's record of the unit is where the trip ends.
      top = the_lift(state).top
      assert Creatures.get(state.zone_creatures, the_lift(state).guid, 0).entity.position == top

      # Mid-trip: on the spline, rising; the player on it does not start another trip.
      mid = Lifts.position(the_lift(state), 1_500 + 2_000)
      assert elem(mid, 1) > elem(lift.bottom, 1) + 5 and elem(mid, 1) < elem(top, 1)

      {state, sent} = tick_state(state, on_it, [1_500 + 3_000])
      assert sent == []
      assert %{moving: %{}} = the_lift(state)

      # Arrived.
      {state, sent} = tick_state(state, %{}, [1_500 + 3_880])
      assert [[%{type: :set_state, state: 0}]] = sent
      assert %{at: :top, moving: nil, ready_at: ready} = the_lift(state)
      assert ready == 1_500 + 3_880 + 4_000
    end

    test "a player at the top landing calls it up; it carries a player down after waiting" do
      lift = lift()
      caller = %{7 => lift.top}

      {state, sent} = tick_state(lift, caller, [0, 1_500])
      assert [[_, _, %{type: :set_position_spline, mode: 0}]] = sent

      # It arrives; the caller is aboard now, and goes down with it after the wait.
      {state, _} = tick_state(state, caller, [1_500 + 3_900])
      assert %{at: :top} = the_lift(state)
      {state, sent} = tick_state(state, caller, [1_500 + 3_900 + 100, 1_500 + 3_900 + 4_100, 1_500 + 3_900 + 5_700])
      assert [[_, _, %{type: :set_position_spline, mode: 3}]] = sent
      assert %{moving: %{to: :bottom}} = the_lift(state)
    end

    test "left at the top with nobody about, it goes back to the pit" do
      lift = %{lift() | at: :top, idle_since: 0, ready_at: 4_000}

      {_, nil} = Lifts.step(lift, 14_999, %{})
      assert {_, {:go, :bottom}} = Lifts.step(lift, 15_000, %{})
      # A player standing there keeps it.
      {_, nil} = Lifts.step(lift, 15_000, %{1 => lift.top})
    end

    test "a platform rider reported by the client counts as aboard wherever its relative position puts it" do
      lift = lift()

      {l, nil} = Lifts.step(%{lift | platform_riders: MapSet.new([5])}, 0, %{5 => {0.5, 0.0, 0.5}})
      assert Map.has_key?(l.waiting, 5)

      {l, nil} = Lifts.step(lift, 0, %{5 => {0.5, 0.0, 0.5}})
      assert l.waiting == %{}
    end
  end

  describe "riders" do
    test "a position relative to the platform turns into the zone's: its place plus the offset turned by its yaw" do
      lift = lift()
      assert Lifts.to_world(lift, 0, {0.0, 0.0, 0.0}) == lift.bottom

      {bx, by, bz} = lift.bottom
      {x, y, z} = Lifts.to_world(lift, 0, {1.0, 0.5, 0.0})
      assert_in_delta y, by + 0.5, 1.0e-9
      # A metre to the side, whichever way the platform faces.
      assert_in_delta :math.sqrt((x - bx) ** 2 + (z - bz) ** 2), 1.0, 1.0e-6
    end

    test "during a trip the rider is where the lift is" do
      lift = %{lift() | moving: %{to: :top, started: 1_000, duration_ms: 3_874.0}}
      {_, y, _} = Lifts.to_world(lift, 3_000, {0.0, 0.0, 0.0})
      assert y > elem(lift.bottom, 1) + 5
      assert Lifts.to_world(lift, 1_000, {0.0, 0.0, 0.0}) == lift.bottom
    end
  end

  defp the_lift(state), do: state |> Lifts.lifts() |> Map.values() |> hd()

  # Runs the zone's tick at each of `times` on a state holding `lift` (or an earlier state) and the
  # players' `positions`; returns the state and the commands sent.
  defp tick_state(%{zone_creatures: _} = state, positions, times), do: run_ticks(state, positions, times)

  defp tick_state(lift, positions, times) do
    [spawn_def] = Lifts.spawn_defs(@world)
    {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
    creature = hd(Map.values(cs.creatures))
    lift = %{lift | guid: creature.entity.guid}

    state = %{
      zone_creatures: cs,
      lifts: %{lift.guid => lift},
      players: MapSet.new(Map.keys(positions)),
      entities: for({g, p} <- positions, into: %{}, do: {g, %Entity{guid: g, type: :player, position: p}})
    }

    run_ticks(state, positions, times)
  end

  defp run_ticks(state, positions, times) do
    me = self()
    state = %{state | players: MapSet.new(Map.keys(positions)), entities: entities(positions)}

    state =
      Enum.reduce(times, state, fn now, state ->
        Lifts.tick(state, now, fn _guid, commands -> send(me, {:sent, commands}) end)
      end)

    {state, drain()}
  end

  defp entities(positions),
    do: for({g, p} <- positions, into: %{}, do: {g, %Entity{guid: g, type: :player, position: p}})

  defp drain do
    receive do
      {:sent, commands} -> [commands | drain()]
    after
      0 -> []
    end
  end
end
