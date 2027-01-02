defmodule BezgelorCore.AITest do
  use ExUnit.Case, async: true

  alias BezgelorCore.AI

  defp make_ai(attrs \\ %{}) do
    spawn_pos = Map.get(attrs, :spawn_position, {0.0, 0.0, 0.0})

    %AI{
      state: Map.get(attrs, :state, :idle),
      target_guid: Map.get(attrs, :target_guid, nil),
      spawn_position: spawn_pos,
      threat_table: Map.get(attrs, :threat_table, %{})
    }
  end

  describe "new/1" do
    test "creates idle AI with spawn position" do
      ai = AI.new({10.0, 20.0, 30.0})

      assert ai.state == :idle
      assert ai.spawn_position == {10.0, 20.0, 30.0}
      assert ai.target_guid == nil
      assert ai.threat_table == %{}
    end
  end

  describe "get_state/1" do
    test "returns current state" do
      ai = make_ai(%{state: :combat})
      assert AI.get_state(ai) == :combat
    end
  end

  describe "in_combat?/1" do
    test "returns true when in combat" do
      ai = make_ai(%{state: :combat})
      assert AI.in_combat?(ai)
    end

    test "returns false when not in combat" do
      assert not AI.in_combat?(make_ai(%{state: :idle}))
      assert not AI.in_combat?(make_ai(%{state: :evade}))
      assert not AI.in_combat?(make_ai(%{state: :dead}))
    end
  end

  describe "dead?/1" do
    test "returns true when dead" do
      ai = make_ai(%{state: :dead})
      assert AI.dead?(ai)
    end

    test "returns false when alive" do
      refute AI.dead?(make_ai(%{state: :idle}))
      refute AI.dead?(make_ai(%{state: :combat}))
    end
  end

  describe "targetable?/1" do
    test "returns false when dead" do
      ai = make_ai(%{state: :dead})
      refute AI.targetable?(ai)
    end

    test "returns true when alive" do
      assert AI.targetable?(make_ai(%{state: :idle}))
      assert AI.targetable?(make_ai(%{state: :combat}))
      assert AI.targetable?(make_ai(%{state: :evade}))
    end
  end

  describe "enter_combat/2" do
    test "transitions to combat state" do
      ai = make_ai()
      ai = AI.enter_combat(ai, 12345)

      assert ai.state == :combat
      assert ai.target_guid == 12345
      assert ai.combat_start_time != nil
    end

    test "a fight that goes on keeps its start, the next one has its own" do
      ai = %{make_ai(%{state: :combat}) | combat_start_time: 5}
      assert AI.enter_combat(ai, 12345).combat_start_time == 5

      ai = %{make_ai() | combat_start_time: 5}
      assert AI.enter_combat(ai, 12345).combat_start_time != 5
    end

    test "adds target to threat table" do
      ai = make_ai()
      ai = AI.enter_combat(ai, 12345)

      assert Map.has_key?(ai.threat_table, 12345)
      assert ai.threat_table[12345] == 100
    end

    test "keeps the threat of the hit that pulled it" do
      # Creatures.damage/5 adds the hit's threat, then enters combat: a 300 opener stays 300
      # (it was replaced by 100), a 40 one is raised to the opening 100.
      ai = make_ai() |> AI.add_threat(12345, 300) |> AI.enter_combat(12345)
      assert ai.threat_table[12345] == 300

      ai = make_ai() |> AI.add_threat(12345, 40) |> AI.enter_combat(12345)
      assert ai.threat_table[12345] == 100
    end

    test "entering combat again leaves the threat already earned" do
      ai = make_ai() |> AI.enter_combat(1) |> AI.add_threat(1, 5_000) |> AI.add_threat(2, 900)
      ai = AI.enter_combat(ai, 2)

      assert ai.threat_table == %{1 => 5_100, 2 => 900}
    end

    test "does nothing when dead" do
      ai = make_ai(%{state: :dead})
      ai = AI.enter_combat(ai, 12345)

      assert ai.state == :dead
      assert ai.target_guid == nil
    end
  end

  describe "exit_combat/1" do
    test "returns to idle state" do
      ai = make_ai(%{state: :combat, target_guid: 12345, threat_table: %{12345 => 100}})
      ai = AI.exit_combat(ai)

      assert ai.state == :idle
      assert ai.target_guid == nil
      assert ai.threat_table == %{}
    end
  end

  describe "start_evade/1" do
    test "transitions to evade state" do
      ai = make_ai(%{state: :combat, target_guid: 12345})
      ai = AI.start_evade(ai)

      assert ai.state == :evade
      assert ai.target_guid == nil
    end
  end

  describe "complete_evade/1" do
    test "returns to idle and clears threat" do
      ai = make_ai(%{state: :evade, threat_table: %{12345 => 100}})
      ai = AI.complete_evade(ai)

      assert ai.state == :idle
      assert ai.threat_table == %{}
    end
  end

  describe "set_dead/1" do
    test "transitions to dead state" do
      ai = make_ai(%{state: :combat, target_guid: 12345, threat_table: %{12345 => 100}})
      ai = AI.set_dead(ai)

      assert ai.state == :dead
      assert ai.target_guid == nil
      assert ai.threat_table == %{}
    end
  end

  describe "respawn/1" do
    test "a unit made before the field for units under way existed is idle again" do
      old = AI.new({0.0, 0.0, 0.0}) |> Map.delete(:patrol_always)
      assert %{state: :idle, movement_start_time: nil} = AI.respawn(old)
    end

    test "returns to idle from dead" do
      ai = make_ai(%{state: :dead})
      ai = AI.respawn(ai)

      assert ai.state == :idle
    end
  end

  describe "threat management" do
    test "add_threat/3 adds threat for target" do
      ai = make_ai()
      ai = AI.add_threat(ai, 12345, 50)

      assert ai.threat_table[12345] == 50
    end

    test "add_threat/3 stacks with existing threat" do
      ai = make_ai(%{threat_table: %{12345 => 50}})
      ai = AI.add_threat(ai, 12345, 30)

      assert ai.threat_table[12345] == 80
    end

    test "highest_threat_target/1 returns target with most threat" do
      ai = make_ai(%{threat_table: %{1 => 50, 2 => 100, 3 => 75}})

      assert AI.highest_threat_target(ai) == 2
    end

    test "highest_threat_target/1 keeps the current target on a tie, else takes the lowest guid" do
      ai = %{AI.new({0.0, 0.0, 0.0}) | state: :combat, threat_table: %{1 => 100, 2 => 100, 3 => 50}}

      assert AI.highest_threat_target(%{ai | target_guid: 2}) == 2
      assert AI.highest_threat_target(%{ai | target_guid: 3}) == 1
    end

    test "highest_threat_target/1 returns nil when no threats" do
      ai = make_ai()

      assert AI.highest_threat_target(ai) == nil
    end

    test "remove_threat_target/2 removes target" do
      ai = make_ai(%{threat_table: %{1 => 50, 2 => 100}, target_guid: 1})
      ai = AI.remove_threat_target(ai, 1)

      refute Map.has_key?(ai.threat_table, 1)
    end

    test "remove_threat_target/2 switches to highest threat if current removed" do
      ai = make_ai(%{state: :combat, threat_table: %{1 => 50, 2 => 100}, target_guid: 1})
      ai = AI.remove_threat_target(ai, 1)

      assert ai.target_guid == 2
    end

    test "remove_threat_target/2 exits combat when no targets left" do
      ai = make_ai(%{state: :combat, threat_table: %{1 => 50}, target_guid: 1})
      ai = AI.remove_threat_target(ai, 1)

      assert ai.state == :idle
      assert ai.target_guid == nil
    end
  end

  describe "attack timing" do
    test "can_attack?/2 respects attack speed" do
      ai = make_ai()
      # Should be able to attack immediately (last_attack_time is 0)
      assert AI.can_attack?(ai, 2000)
    end

    test "record_attack/1 updates last attack time" do
      ai = make_ai()
      ai = AI.record_attack(ai)

      # Should not be able to attack again immediately
      refute AI.can_attack?(ai, 2000)
    end
  end

  describe "distance/2" do
    test "calculates 3D distance" do
      assert AI.distance({0.0, 0.0, 0.0}, {3.0, 4.0, 0.0}) == 5.0
      assert AI.distance({0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}) == 0.0
    end
  end

  describe "within_leash?/3" do
    test "returns true when within range" do
      ai = make_ai(%{spawn_position: {0.0, 0.0, 0.0}})
      assert AI.within_leash?(ai, {10.0, 0.0, 0.0}, 40.0)
    end

    test "returns false when outside range" do
      ai = make_ai(%{spawn_position: {0.0, 0.0, 0.0}})
      refute AI.within_leash?(ai, {50.0, 0.0, 0.0}, 40.0)
    end
  end

  describe "in_aggro_range?/3" do
    test "returns true when within aggro range" do
      assert AI.in_aggro_range?({0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}, 10.0)
    end

    test "returns false when outside aggro range" do
      refute AI.in_aggro_range?({0.0, 0.0, 0.0}, {15.0, 0.0, 0.0}, 10.0)
    end
  end

  describe "tick/2" do
    test "returns :none when dead" do
      ai = make_ai(%{state: :dead})
      assert :none == AI.tick(ai, %{})
    end

    test "returns :none when idle" do
      # Wandering is a random roll; this test is about the idle state itself.
      ai = %{make_ai(%{state: :idle}) | wander_enabled: false}
      assert :none == AI.tick(ai, %{})
    end

    test "returns move_to spawn when evading" do
      ai = make_ai(%{state: :evade, spawn_position: {10.0, 20.0, 30.0}})
      assert {:move_to, {10.0, 20.0, 30.0}} == AI.tick(ai, %{})
    end

    test "returns :none in combat with no target" do
      ai = make_ai(%{state: :combat, target_guid: nil})
      assert :none == AI.tick(ai, %{})
    end

    test "returns attack when can attack target" do
      ai = make_ai(%{state: :combat, target_guid: 12345})
      assert {:attack, 12345} == AI.tick(ai, %{attack_speed: 2000})
    end

    test "returns :none in combat when attack on cooldown" do
      ai =
        make_ai(%{state: :combat, target_guid: 12345})
        |> AI.record_attack()

      assert :none == AI.tick(ai, %{attack_speed: 2000})
    end
  end
  describe "current_position/2" do
    test "halfway through a wander leg the creature is halfway along it" do
      ai = AI.start_wander(AI.new({0.0, 0.0, 0.0}), [{0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}], 4_000, 1_000)

      {x, _y, _z} = AI.current_position(ai, 3_000)
      assert_in_delta x, 5.0, 0.01
      assert {10.0, +0.0, +0.0} = AI.current_position(ai, 9_000)
    end

    test "idle or finished creatures aren't moving" do
      ai = AI.new({1.0, 2.0, 3.0})
      assert AI.current_position(ai, 0) == nil

      done = ai |> AI.start_wander([{0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}], 4_000, 0) |> AI.complete_wander()
      assert AI.current_position(done, 1_000) == nil
    end
  end

  describe "a patrol over the floors of its place (patrol_floors)" do
    # An upper deck, a flight of stairs down to the east, and a lower deck.
    @floors [
      {{0.0, 10.0}, {0.0, 10.0}, 10.0},
      {{10.0, 30.0}, {0.0, 10.0}, {:x, 10.0, 0.0}},
      {{30.0, 50.0}, {0.0, 10.0}, 0.0}
    ]
    @up {2.0, 10.0, 5.0}
    @down {48.0, 0.0, 5.0}

    defp deck_patrol(floors) do
      points = for p <- [@up, @down], do: %{position: p, pause_ms: 0}

      ai =
        AI.new(@up,
          wander_enabled: false,
          patrol_waypoints: points,
          patrol_speed: 10.0,
          patrol_mode: :back_and_forth,
          patrol_floors: floors
        )

      {:start_patrol, ai} = AI.tick(ai, %{position: @up})
      ai
    end

    test "goes down the stairs and up again, not in the straight line between its points" do
      assert deck_patrol(@floors).movement_path == [
               @up,
               {10.0, 10.0, 5.0},
               {30.0, 0.0, 5.0},
               @down,
               {30.0, 0.0, 5.0},
               {10.0, 10.0, 5.0},
               @up
             ]

      # Without the plan it is under the upper deck where that ends.
      straight = deck_patrol(nil)
      assert Enum.any?(straight.movement_path, fn {x, y, _} -> x < 11.0 and y < 9.0 end)
    end

    test "sets off again by the stairs from wherever a fight has left it" do
      ai = %{deck_patrol(@floors) | state: :idle, patrol_current_index: 1}
      {:start_patrol, ai} = AI.tick(ai, %{position: {40.0, 0.0, 5.0}})

      assert [{40.0, 0.0, 5.0}, {30.0, 0.0, 5.0}, {10.0, 10.0, 5.0}, @up | _] = ai.movement_path
    end

    test "a stop past a waypoint is told by the length over the stairs" do
      ai = deck_patrol(@floors)
      # 48.4 m down: 8 on the upper deck, 22.4 on the stairs, 18 on the lower one.
      after_metres = fn m -> ai.movement_start_time + round(ai.movement_duration * m / 96.72) end
      assert AI.stop_patrol_leg(ai, after_metres.(47.8)).patrol_current_index == 0
      assert AI.stop_patrol_leg(ai, after_metres.(48.8)).patrol_current_index == 1
    end
  end

  describe "stop_patrol_leg/2" do
    @a {0.0, 0.0, 0.0}
    @b {30.0, 0.0, 0.0}
    @c {30.0, 6.0, 30.0}
    @d {0.0, 0.0, 30.0}

    # A patrol over A, B, C and D, with its first leg under way since now.
    defp walking(mode, opts \\ []) do
      points = for p <- [@a, @b, @c, @d], do: %{position: p, pause_ms: Keyword.get(opts, :pause_ms, 0)}

      ai = AI.new(@a, wander_enabled: false, patrol_waypoints: points, patrol_speed: 10.0, patrol_mode: mode)
      {:start_patrol, ai} = AI.tick(%{ai | patrol_direction: Keyword.get(opts, :direction, :forward)}, %{position: @a})
      ai
    end

    # Stopped when `share` of the leg is done, then the waypoints of its next leg, in order.
    defp route_after(ai, share) do
      at = ai.movement_start_time + round(ai.movement_duration * share)
      position = AI.current_position(ai, at)
      stopped = AI.stop_patrol_leg(ai, at)
      assert stopped.movement_path == [] and stopped.movement_start_time == nil and stopped.state == :patrol

      {:start_patrol, next} = AI.tick(stopped, %{position: position})
      assert hd(next.movement_path) == position
      Enum.filter(next.movement_path, &(&1 in [@a, @b, @c, @d]))
    end

    test "the next leg goes to the waypoint it was walking to, and on along the route" do
      one_shot = walking(:one_shot)
      assert route_after(one_shot, 0.1) == [@b, @c, @d]
      assert route_after(one_shot, 0.5) == [@c, @d]
      assert route_after(one_shot, 0.9) == [@d]

      cyclic = walking(:cyclic)
      assert route_after(cyclic, 0.1) == [@b, @c, @d, @a]
      assert route_after(cyclic, 0.35) == [@c, @d, @a, @b]
      assert route_after(cyclic, 0.65) == [@d, @a, @b, @c]
      assert route_after(cyclic, 0.9) == [@a, @b, @c, @d]
    end

    test "backwards, and on the way back of a back-and-forth route" do
      assert route_after(walking(:cyclic, direction: :backward), 0.35) == [@c, @b, @a, @d]

      back_and_forth = walking(:back_and_forth)
      # Four waypoints a leg: B, C, D and C again.
      assert List.last(back_and_forth.movement_path) == @c
      assert route_after(back_and_forth, 0.9) == [@c, @b, @a, @b]
    end

    test "a leg that ends at a pause starts again to the same waypoint" do
      assert route_after(walking(:cyclic, pause_ms: 2_000), 0.5) == [@b]
    end

    test "a patrol that follows a slope: the waypoints lie as far along as the ground is long" do
      # A to B and C to D climb and fall one for one; B to C and D to A are level.
      points = for {x, _, z} <- [@a, @b, @c, @d], do: %{position: {x, x, z}, pause_ms: 0}

      ai =
        AI.new(@a,
          wander_enabled: false,
          patrol_waypoints: points,
          patrol_speed: 10.0,
          patrol_mode: :one_shot,
          patrol_ground: fn x, _z -> x end
        )

      {:start_patrol, ai} = AI.tick(ai, %{position: @a})
      length = BezgelorCore.Movement.path_length(ai.movement_path)
      assert_in_delta length, 30 * :math.sqrt(2) * 2 + 30, 1.0

      # 36 along: more than the 30 to B on the map, less than the 42 on the ground.
      at = ai.movement_start_time + round(ai.movement_duration * 36 / length)
      assert AI.stop_patrol_leg(ai, at).patrol_current_index == 0
      at = ai.movement_start_time + round(ai.movement_duration * 46 / length)
      assert AI.stop_patrol_leg(ai, at).patrol_current_index == 1
    end

    test "with no leg under way the patrol keeps its waypoint" do
      ai = %{walking(:cyclic) | movement_start_time: nil, movement_path: [], patrol_current_index: 2}
      assert %{patrol_current_index: 2, patrol_direction: :forward} = AI.stop_patrol_leg(ai, 0)
    end
  end
end
