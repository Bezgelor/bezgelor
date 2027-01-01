defmodule BezgelorWorld.Zone.FallDamageGroundedTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.FallDamage

  @guid 7

  defp state, do: %{player_info: %{@guid => %{}}}

  test "a server move down more than a step reads as mid-air until the server grounds the player" do
    s =
      state()
      |> FallDamage.note_step(@guid, {0.0, 100.0, 0.0})
      |> FallDamage.note_step(@guid, {50.0, 40.0, 0.0})

    assert FallDamage.airborne?(s, @guid)

    s = FallDamage.grounded(s, @guid)
    refute FallDamage.airborne?(s, @guid)

    # The client's next step is judged as usual.
    s = FallDamage.note_step(s, @guid, {50.0, 20.0, 0.0})
    assert FallDamage.airborne?(s, @guid)
  end

  test "a walk down a slope is not mid-air" do
    s =
      for {y, i} <- Enum.with_index([100.0, 99.5, 99.0, 98.4]), reduce: state() do
        s -> FallDamage.note_step(s, @guid, {i * 1.0, y, 0.0})
      end

    refute FallDamage.airborne?(s, @guid)
  end

  describe "the place to store" do
    # The steps `{ms, x, y}` of a player, as the zone takes them.
    defp timed(state, places, ground \\ &nowhere/2) do
      for {now, x, y} <- places, reduce: state do
        state ->
          position = {x * 1.0, y * 1.0, 0.0}
          from = get_in(state, [:entities, @guid, :position]) || position

          state
          |> put_in([:entities], %{@guid => %{position: position, rotation: {0.5, 0.0, 0.0}}})
          |> FallDamage.note_step(@guid, position)
          |> FallDamage.moved(@guid, position, now, ground)
          |> FallDamage.note_ground(@guid, from, now)
      end
    end

    # The same with a step every 100 ms, `{x, y}` each.
    defp steps(state, places, from \\ 0, ground \\ &nowhere/2),
      do:
        timed(
          state,
          for({{x, y}, i} <- Enum.with_index(places), do: {from + i * 100, x, y}),
          ground
        )

    defp place(state, ground \\ &nowhere/2), do: FallDamage.place(state, @guid, ground)
    defp player(info), do: %{zone_id: 625, player_info: %{@guid => info}, entities: %{}}
    defp mounted, do: player(%{mount: %{guid: 55}, platform_unit: 55, world_zone_id: 29})
    defp nowhere(_x, _z), do: nil

    test "a step over a metre in mid-air: the last place on a floor, with when it stood there" do
      s = steps(mounted(), [{0.0, 50.0}, {2.0, 50.8}, {4.0, 50.8}, {6.0, 52.0}])

      assert place(s) ==
               %{
                 position: {4.0, 50.8, 0.0},
                 rotation: {0.5, 0.0, 0.0},
                 world_zone_id: 29,
                 at: 200
               }

      # Back on its feet, on a floor or not, it is stored where it is.
      assert place(steps(s, [{7.0, 51.4}], 400)) == :here
    end

    # What the steps don't show is no reason to doubt the player's own place. Its last step was not level in any of these,
    # and there is no terrain.
    test "ten idle minutes, a drop of 23 m and a short walk: the place it walked to" do
      ramp = for i <- 0..30, do: {i * 100, i * 0.7, 80.0 + i * 0.05}
      assert place(timed(player(%{}), ramp)) == :here

      idle = 603_000
      fall = for i <- 1..12, do: {idle + i * 100, 21.0 + i * 0.7, max(81.5 - 0.16 * i * i, 58.5)}
      walk = for i <- 13..38, do: {idle + i * 100, 21.0 + i * 0.7, 58.5 + i * 0.03}

      assert player(%{}) |> timed(ramp) |> timed(fall ++ walk) |> place() == :here
    end

    test "25 s of hops over uneven ground: the place it is at, but for the hop itself" do
      # (a hop is 2.2 m high and takes 0.8 s: up, over the top, down, and a step on the ground)
      hop = [0.0, 1.1, 1.8, 2.2, 1.9, 1.2, 0.3]

      hops =
        for n <- 0..35, {h, i} <- Enum.with_index(hop) do
          x = (n * 7 + i) * 0.7
          {(n * 7 + i) * 100, x, 50.0 + rem(n * 5, 7) * 0.11 + h}
        end

      hops
      |> Enum.with_index()
      |> Enum.reduce(player(%{}), fn {step, i}, s ->
        s = timed(s, [step])

        # Only the step off the ground is over a metre: then the zone knows no place, and what is stored stays.
        assert place(s) == if(rem(i, 7) == 1, do: nil, else: :here), "step #{i}"
        s
      end)
    end

    test "up and down a ramp, on foot and mounted: the place it is at" do
      for rider <- [player(%{}), mounted()], climb <- [0.6, -0.6] do
        Enum.reduce(0..30, rider, fn i, s ->
          s = steps(s, [{i * 1.4, 50.0 + i * climb}], i * 100)
          assert place(s) == :here
          s
        end)
      end
    end

    test "a gap in the steps just after an edge keeps no place in the air" do
      # Along a floor, the first step off its edge, and the next one 1.1 s late: 19 m down by then.
      s =
        timed(player(%{}), [
          {0, 0.0, 50.0},
          {100, 0.7, 50.0},
          {200, 1.4, 49.8},
          {1_300, 9.1, 30.6}
        ])

      assert %{position: {0.7, 50.0, +0.0}, at: 100} = place(s)

      # The same with a slow start of it, one more small step after the gap.
      s =
        timed(player(%{}), [
          {0, 0.0, 50.0},
          {100, 0.7, 50.0},
          {200, 1.4, 49.8},
          {1_300, 2.1, 49.4},
          {1_350, 2.8, 48.0}
        ])

      assert %{position: {0.7, 50.0, +0.0}} = place(s)
    end

    test "off an edge: the fall's own steps are no place to store, once they show it" do
      for {rider, speed} <- [{player(%{}), 0.7}, {mounted(), 1.4}] do
        floor = steps(rider, for(i <- 0..5, do: {i * speed, 50.0}))

        Enum.reduce(1..12, floor, fn i, s ->
          s = steps(s, [{(5 + i) * speed, 50.0 - 0.16 * i * i}], 500 + i * 100)
          # (the first steps are as small as a walk's: the player's own place, as for a walk)
          if i >= 4, do: assert(%{at: 500, position: {_, 50.0, _}} = place(s), "step #{i}")
          s
        end)
      end
    end

    test "a mount down a steep slope stands on it, though every step is over a metre" do
      slope = fn x, _z -> 100.0 - x end

      for state <- [mounted(), player(%{})] do
        s = steps(state, for(i <- 0..30, do: {i * 2.0, 100.0 - i * 2.0}), 0, slope)
        assert FallDamage.airborne?(s, @guid)
        assert place(s, slope) == :here
      end
    end

    test "under the terrain is not on it, but for the heights' own error" do
      for {y, place} <- [{52.0, :here}, {49.6, :here}, {52.1, nil}, {49.4, nil}, {48.0, nil}] do
        s = steps(player(%{}), [{0.0, 90.0}, {1.0, y}])
        assert place(s, fn _, _ -> 50.0 end) == place, "#{y}"
      end
    end

    # Up 25 m in the first half second of a throw's arc of 1 s, a step every 100 ms; the one over the top is as small as
    # a walk's.
    defp throw(state, now) do
      state
      |> FallDamage.thrown(@guid, 0, 1_000, now)
      |> steps(
        [{2.0, 59.0}, {4.0, 66.0}, {6.0, 71.0}, {8.0, 74.0}, {10.0, 74.9}, {12.0, 74.2}],
        now + 100
      )
    end

    test "the top of a throw's arc is mid-air though its steps are small" do
      s = player(%{}) |> steps([{-1.0, 50.0}, {0.0, 50.0}]) |> throw(200)
      assert FallDamage.airborne?(s, @guid)
      assert %{position: {+0.0, 50.0, +0.0}, at: 100} = place(s)

      # The same steps without a throw are an ordinary jump's, whose place is stored as it always was.
      s = steps(player(%{}), [{8.0, 74.0}, {10.0, 74.9}, {12.0, 74.2}])
      assert place(s) == :here
    end

    test "a throw's flight is over with its landing, and with its time" do
      s = player(%{}) |> steps([{-1.0, 50.0}, {0.0, 50.0}]) |> throw(200)

      down = steps(s, [{14.0, 60.0}, {15.0, 60.0}, {16.0, 60.4}], 900)
      assert place(down) == :here

      # Onto something uneven, where no step is level: mid-air until a second after the arc.
      slow = fn s, from, to ->
        timed(s, for(ms <- from..to//100, do: {ms, ms / 100, 74.0 - ms / 2_000}))
      end

      assert FallDamage.airborne?(slow.(s, 900, 2_100), @guid)
      assert place(slow.(s, 900, 2_300)) == :here
    end

    test "a throw that did not lift the player is no flight" do
      s = steps(player(%{}), [{-1.0, 50.0}, {0.0, 50.0}])
      s = s |> FallDamage.thrown(@guid, 0, 1_000, 200) |> steps([{1.0, 50.3}, {2.0, 50.5}], 300)
      assert place(s) == :here
    end

    test "a player who died in mid-air is stored where it last stood, however long it lies there" do
      ghost = %{position: {80.0, 10.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

      s = steps(player(%{}), [{-1.0, 50.0}, {0.0, 50.0}, {1.0, 49.5}, {2.0, 46.0}])
      s = put_in(s.player_info[@guid][:ghost], ghost)
      assert %{position: {+0.0, 50.0, +0.0}} = place(s)
    end

    test "after a teleport onto a structure: never the place before it" do
      s = steps(mounted(), [{-1.0, 50.0}, {0.0, 50.0}]) |> FallDamage.forget_ground(@guid)
      s = steps(s, [{400.0, 80.0}], 200)
      assert place(s) == nil

      # Down the last bit onto the floor, and along it.
      assert place(steps(s, [{400.0, 79.7}], 300)) == :here

      s = steps(s, [{400.0, 79.7}, {401.0, 79.7}, {402.0, 85.0}], 300)
      assert %{position: {401.0, 79.7, +0.0}} = place(s)
    end

    test "a taxi's landing is a place to store at once" do
      s = steps(player(%{}), [{-1.0, 90.0}, {0.0, 90.0}, {9.0, 50.0}])
      assert %{position: {+0.0, 90.0, +0.0}} = place(s)

      s = FallDamage.grounded(s, @guid)
      assert place(s) == :here
      assert place(steps(s, [{9.0, 70.0}], 300)) == nil
    end

    test "a place has the zone its step led to, which comes after the step" do
      s = steps(mounted(), [{0.0, 50.0}, {2.0, 50.0}, {4.0, 50.0}])
      over = s |> FallDamage.zone_entered(@guid, 30) |> steps([{6.0, 55.0}], 300)
      assert %{position: {4.0, _, _}, world_zone_id: 30} = place(over)

      # A place on this side of the border keeps its own.
      jump = s |> steps([{6.0, 55.0}], 300) |> FallDamage.zone_entered(@guid, 30)
      assert %{position: {4.0, _, _}, world_zone_id: 29} = place(jump)
    end

    test "a place on a lift is not kept" do
      s = steps(player(%{}), [{-1.0, 10.0}, {0.0, 10.0}])
      s = FallDamage.platform(s, @guid, 77, 150)
      s = steps(s, [{0.0, 11.0}, {1.0, 11.0}], 200)
      assert place(s) == :here
      assert %{position: {+0.0, 10.0, +0.0}} = place(steps(s, [{0.0, 13.0}], 400))
      assert FallDamage.place(s, 99, &nowhere/2) == nil
    end

    test "a place on a moving platform is not stored: the last one on the ground is" do
      {:ok, spline} = BezgelorWorld.Zone.Platforms.build(%{spline_id: 5475, mode: 6, speed: -1.0})
      moving = %{spline: spline, started: 0, yaw: 0.0}
      aboard = fn s -> s |> Map.put(:platforms, %{77 => moving}) |> FallDamage.platform(@guid, 77, 150) |> steps([{0.0, 11.0}, {1.0, 11.0}], 200) end

      s = aboard.(steps(player(%{}), [{-1.0, 10.0}, {0.0, 10.0}]))
      assert %{position: {+0.0, 10.0, +0.0}} = place(s)
      # Never seen on the ground: what is stored stays.
      assert place(aboard.(player(%{}))) == nil
      # Stopped, it is a floor.
      assert place(%{s | platforms: %{77 => Map.put(moving, :halted, 1_000)}}) == :here
      # Set down on the ground by a taxi, the player is off it.
      assert place(FallDamage.grounded(s, @guid)) == :here
    end
  end

  test "grounding a player the zone does not know changes nothing" do
    s = state()
    assert FallDamage.grounded(s, 99) == s
    assert FallDamage.airborne?(s, 99)
  end
end
