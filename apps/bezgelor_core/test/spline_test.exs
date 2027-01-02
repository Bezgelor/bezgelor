defmodule BezgelorCore.SplineTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Spline}

  # An open, straight Catmull-Rom path along +x: control node, travelled nodes at
  # x = 0, 10, 20, 30, control node. Delays (seconds) on the travelled ends.
  defp nodes(first_delay \\ 0.0, last_delay \\ 0.0) do
    [
      %{position: {-50.0, 40.0, 0.0}, delay: 0.0},
      %{position: {0.0, 0.0, 0.0}, delay: first_delay},
      %{position: {10.0, 0.0, 0.0}, delay: 0.0},
      %{position: {20.0, 0.0, 0.0}, delay: 0.0},
      %{position: {30.0, 0.0, 0.0}, delay: last_delay},
      %{position: {80.0, -40.0, 0.0}, delay: 0.0}
    ]
  end

  defp spline(mode, opts \\ []) do
    {:ok, spline} =
      Spline.new(
        42,
        nodes(Keyword.get(opts, :first_delay, 0.0), Keyword.get(opts, :last_delay, 0.0)),
        Keyword.get(opts, :type, 0),
        mode,
        Keyword.get(opts, :speed, 3.0)
      )

    spline
  end

  defp x_at(spline, seconds) do
    {x, _y, _z} = Spline.position_at(spline, seconds * 1000)
    x
  end

  describe "next_pass_ms/3" do
    test "counts to the next pass of a node on a round, in this lap or the next" do
      round = spline(2)
      # Nodes at 0, 10, 20 and 30 m, 3 m/s.
      assert_in_delta Spline.next_pass_ms(round, 1, 0), 3_333, 2
      assert_in_delta Spline.next_pass_ms(round, 1, 5_000), 8_333, 2
      assert_in_delta Spline.next_pass_ms(round, 2, 25_000), 1_667, 2
    end

    test "nothing for a way back, or a node the spline does not have" do
      assert Spline.next_pass_ms(spline(8), 1, 0) == nil
      assert Spline.next_pass_ms(spline(2), 4, 0) == nil
    end
  end

  describe "new/5" do
    test "needs the two control nodes plus at least two travelled nodes" do
      assert {:error, :too_few_nodes} = Spline.new(1, Enum.take(nodes(), 3), 0, 2, 3.0)
      assert {:error, :invalid_mode} = Spline.new(1, nodes(), 0, 11, 3.0)
    end

    test "cycle time is travel time over the travelled nodes plus their delays" do
      # 30 units at 3 u/s = 10 s, plus 5 s + 7 s of delays
      assert_in_delta spline(2, first_delay: 5.0, last_delay: 7.0).cycle_ms, 22_000.0, 1.0
    end

    test "speed -1 times the spline from frameTime (which includes delays)" do
      timed =
        nodes(2.0, 0.0)
        |> Enum.zip([0.0, 0.0, 6.0, 8.0, 10.0, 12.0])
        |> Enum.map(fn {node, ft} -> Map.put(node, :frame_time, ft) end)

      {:ok, spline} = Spline.new(1, timed, 0, 2, -1)
      # travel 4 + 2 + 2 s, plus the 2 s delay
      assert_in_delta spline.cycle_ms, 10_000.0, 1.0
    end
  end

  describe "position_at/2 never visits the control nodes" do
    for mode <- 0..10 do
      test "mode #{mode}" do
        spline = spline(unquote(mode), type: 1)

        for ms <- 0..60_000//500 do
          {x, y, _z} = Spline.position_at(spline, ms)
          assert x >= -0.001 and x <= 30.001
          # Catmull-Rom tangents come from the control nodes but the curve
          # passes through every travelled node
          assert abs(y) < 5.0
        end
      end
    end
  end

  describe "modes" do
    test "cyclic (2) wraps from the last node to the first" do
      spline = spline(2)
      assert_in_delta x_at(spline, 5), 15.0, 0.01
      assert_in_delta x_at(spline, 12), 6.0, 0.01
    end

    test "back and forth (1) reverses at the end" do
      spline = spline(1)
      assert_in_delta x_at(spline, 5), 15.0, 0.01
      assert_in_delta x_at(spline, 12), 24.0, 0.01
    end

    test "one shot (0) stops at the end and finishes" do
      spline = spline(0)
      refute Spline.finished?(spline, 9_000)
      assert Spline.finished?(spline, 10_000)
      assert_in_delta x_at(spline, 30), 30.0, 0.01
    end

    test "reverse modes start from the last node" do
      assert_in_delta x_at(spline(3), 0), 30.0, 0.01
      assert_in_delta x_at(spline(5), 2), 24.0, 0.01
    end

    test "mode 8 leaves at once, pauses once at each end and comes back" do
      # travel 10 s each way, 5 s pauses
      spline = spline(8, first_delay: 5.0, last_delay: 5.0)

      # moving immediately (mode 1 would wait the first 5 s)
      assert_in_delta x_at(spline, 2), 6.0, 0.05
      assert_in_delta x_at(spline, 10), 30.0, 0.05
      # one 5 s pause at the far end
      assert_in_delta x_at(spline, 14), 30.0, 0.05
      assert_in_delta x_at(spline, 17), 24.0, 0.05
      # back at the start after 25 s, pause 5 s, then out again
      assert_in_delta x_at(spline, 27), 0.0, 0.05
      assert_in_delta x_at(spline, 32), 6.0, 0.05
      refute Spline.finished?(spline, 1_000_000)
    end
  end

  describe "elapsed_nearest/2" do
    test "starts a creature at the point of its first pass nearest its spawn" do
      spline = spline(8, first_delay: 5.0, last_delay: 5.0)
      elapsed = Spline.elapsed_nearest(spline, {18.0, 0.5, 0.0})
      assert_in_delta x_at(spline, elapsed / 1000), 18.0, 0.5
    end

    test "one-shot splines always start at the beginning" do
      assert Spline.elapsed_nearest(spline(0), {18.0, 0.0, 0.0}) == 0.0
    end

    test "elapsed_beside/2 finds the place on a one-shot spline too" do
      spline = spline(0)
      assert_in_delta x_at(spline, Spline.elapsed_beside(spline, {18.0, 0.5, 0.0}) / 1000), 18.0, 0.5
    end

    test "elapsed_beside/2 finds it within a metre on a way of kilometres" do
      far = for {x, y} <- [{-1_000.0, 0.0}, {0.0, 0.0}, {2_000.0, 0.0}, {4_300.0, 0.0}, {5_000.0, 0.0}], do: %{position: {x, y, 0.0}, delay: 0.0}
      {:ok, spline} = Spline.new(42, far, 0, 0, 50.0)

      for x <- [0.0, 7.0, 1_234.0, 3_990.0, 4_300.0],
          do: assert_in_delta(x_at(spline, Spline.elapsed_beside(spline, {x, 0.0, 0.0}) / 1000), x, 1.0)
    end
  end

  describe "AI spline patrol" do
    test "launches the spline once, then tracks the position" do
      ai = AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(2))
      assert ai.patrol_enabled

      assert {:start_spline_patrol, ai, {x, _, _}} = AI.tick(ai, %{})
      assert ai.state == :patrol
      assert_in_delta x, 0.0, 0.5
      assert {_elapsed, t} = AI.spline_progress(ai, System.monotonic_time(:millisecond))
      assert t >= 0.0 and t < 0.01

      assert {:spline_patrol_moved, ^ai, _position} = AI.tick(ai, %{})
    end

    test "combat pauses the spline and idle resumes it from the same point" do
      ai = AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(2), patrol_spline_elapsed: 5_000)
      {:start_spline_patrol, ai, {x, _, _}} = AI.tick(ai, %{})
      assert_in_delta x, 15.0, 0.2

      ai = AI.enter_combat(ai, 99)
      assert ai.state == :combat
      assert_in_delta ai.patrol_spline_elapsed, 5_000, 200
      assert AI.spline_position(ai, System.monotonic_time(:millisecond)) == nil

      ai = AI.exit_combat(ai)
      {:start_spline_patrol, _ai, {x, _, _}} = AI.tick(ai, %{})
      assert_in_delta x, 15.0, 0.2
    end

    test "a pause stands still where it has got to, and goes on from there" do
      Process.put(:ai_clock, 1_000)
      ai = AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(2), patrol_spline_elapsed: 5_000)
      {:start_spline_patrol, ai, _} = AI.tick(ai, %{})

      # 3 m/s: 18 m along the line after another second.
      ai = AI.pause_patrol(ai, 2_000, 4_000)
      assert AI.current_position(ai, 3_000) == nil
      Process.put(:ai_clock, 5_999)
      assert AI.tick(ai, %{}) == :none

      # (A second pause within the first counts from its own start.)
      longer = AI.pause_patrol(ai, 5_000, 4_000)
      Process.put(:ai_clock, 6_000)
      assert AI.tick(longer, %{}) == :none

      assert {:start_spline_patrol, ai, {x, _, _}} = AI.tick(ai, %{})
      assert_in_delta x, 18.0, 0.2
      assert {:spline_patrol_moved, _ai, _position} = AI.tick(ai, %{})
    end

    test "a pause on a walk between points goes on to the point it was walking to, and does not cut a longer one short" do
      Process.put(:ai_clock, 1_000)
      points = for x <- [0.0, 30.0], do: %{position: {x, 0.0, 0.0}, pause_ms: 0}
      ai = AI.new({0.0, 0.0, 0.0}, patrol_waypoints: points, patrol_speed: 3.0)
      {:start_patrol, ai} = AI.tick(ai, %{position: {0.0, 0.0, 0.0}})
      {x, _, _} = here = AI.current_position(ai, 3_000)
      assert x > 0.0 and x < 30.0

      ai = ai |> AI.pause_patrol(3_000, 4_000) |> AI.pause_patrol(3_000, 1_000)
      Process.put(:ai_clock, 6_999)
      assert AI.tick(ai, %{position: here}) == :none
      Process.put(:ai_clock, 7_000)
      assert {:start_patrol, ai} = AI.tick(ai, %{position: here})
      assert hd(ai.movement_path) == here

      # 3 m/s, from the 6 m it had gone: on at once, and at the point at 30 m after 8 s more.
      for {later, there} <- [{1_000, 9.0}, {8_000, 30.0}] do
        {x, _, _} = AI.current_position(ai, 7_000 + later)
        assert_in_delta x, there, 0.2
      end
    end

    test "a pause leaves a fight and a creature without a patrol alone" do
      fighting = AI.enter_combat(AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(2)), 99)
      assert AI.pause_patrol(fighting, 0, 1_000) == fighting
      standing = AI.new({0.0, 0.0, 0.0})
      assert AI.pause_patrol(standing, 0, 1_000) == standing
    end

    test "a finished one-shot spline is not relaunched" do
      ai = AI.new({0.0, 0.0, 0.0}, patrol_spline: spline(0), patrol_spline_elapsed: 20_000)
      {:start_spline_patrol, ai, _} = AI.tick(ai, %{})
      assert {:spline_patrol_complete, ai, {x, _, _}} = AI.tick(ai, %{})
      assert_in_delta x, 30.0, 0.01
      assert ai.state == :idle
      assert AI.tick(ai, %{}) == :none
    end
  end

  describe "position_at_offset/2" do
    # The place as the lists tell it, walked from the start: what the index has to agree with to the last bit.
    defp walked(
           %Spline{points: points, tangents: tangents, arrive: arrive, depart: depart} = spline,
           u
         ) do
      last = length(points) - 1
      i = Enum.find_index(tl(arrive), &(u < &1)) || last

      cond do
        i >= last ->
          List.last(points)

        u <= Enum.at(depart, i) ->
          Enum.at(points, i)

        true ->
          {from, to} = {Enum.at(depart, i), Enum.at(arrive, i + 1)}
          s = if to > from, do: (u - from) / (to - from), else: 1.0
          # (a spline of this one segment, without a wait, is at the same share of it)
          two = fn list -> Enum.slice(list, i, 2) end

          alone = %{
            spline
            | points: two.(points),
              tangents: two.(tangents),
              arrive: [0.0, 1.0],
              depart: [0.0, 1.0]
          }

          Spline.position_at_offset(%{alone | by_index: nil}, s)
      end
    end

    defp winding(type, count) do
      nodes =
        for i <- 1..count do
          %{
            position: {i * 5.0 + :rand.uniform() * 4, :rand.uniform() * 10, :rand.uniform() * 50},
            # every third point is waited at, and every fifth is reached in no time
            delay: if(rem(i, 3) == 0, do: :rand.uniform() * 4, else: 0.0),
            frame_time: i * 3.0 - if(rem(i, 5) == 0, do: 3.0, else: 0.0)
          }
        end

      {:ok, spline} = Spline.new(1, nodes, type, 2, if(rem(count, 2) == 0, do: 7.0, else: -1.0))
      spline
    end

    test "is the place the lists tell, at every point, at its departure, between two and past the ends" do
      :rand.seed(:exsss, {1, 2, 3})

      for type <- [0, 1], count <- [4, 5, 6, 9, 32, 33, 200, 801] do
        spline = winding(type, count)
        times = spline.arrive ++ spline.depart
        between = for _ <- 1..200, do: :rand.uniform()

        for u <- times ++ between ++ [-0.5, 0.0, 1.0, 1.5] do
          assert {type, count, u, Spline.position_at_offset(spline, u)} ==
                   {type, count, u, walked(spline, u)}
        end
      end
    end

    test "does not read the lists of a long route" do
      spline = winding(1, 801)
      bare = %{spline | points: [], tangents: [], arrive: [], depart: []}

      for u <- [0.0, 0.3, 0.999, 1.0],
          do: assert(Spline.position_at_offset(bare, u) == Spline.position_at_offset(spline, u))
    end

    test "a spline without an index, built before there was one, has the same place" do
      spline = winding(1, 33)
      old = Map.delete(spline, :by_index)

      for u <- [0.0, 0.3, 0.999, 1.0],
          do: assert(Spline.position_at_offset(old, u) == Spline.position_at_offset(spline, u))
    end
  end

  describe "a route timed by the nodes (speed -1)" do
    test "a step that takes no time is a jump, and the rest keeps its timing" do
      timed =
        for {x, at} <- [
              {-5.0, 0.0},
              {0.0, 0.0},
              {2.0, 0.0},
              {12.0, 1.0},
              {22.0, 3.0},
              {30.0, 0.0}
            ],
            do: %{position: {x, 0.0, 0.0}, delay: 0.0, frame_time: at}

      {:ok, route} = Spline.new(1, timed, 0, 2, -1)
      assert route.cycle_ms == 3_000.0
      assert_in_delta x_at(route, 0.5), 7.0, 0.01
      assert_in_delta x_at(route, 2.0), 17.0, 0.01
    end

    test "a point timed later than the one after it takes that one's time" do
      timed =
        for {x, at} <- [{-5.0, 0.0}, {0.0, 0.0}, {10.0, 1.0}, {20.0, 4.0}, {30.0, 2.0}, {40.0, 3.0}, {50.0, 3.0}],
            do: %{position: {x, 0.0, 0.0}, delay: 0.0, frame_time: at}

      {:ok, route} = Spline.new(1, timed, 0, 2, -1)
      assert route.cycle_ms == 3_000.0
      assert_in_delta x_at(route, 1.5), 15.0, 0.01
      assert_in_delta x_at(route, 2.5), 35.0, 0.01
    end

    test "a route without times goes at a walk" do
      {:ok, route} = Spline.new(1, nodes(), 0, 2, -1)
      assert route.cycle_ms == 10_000.0
    end
  end
end
