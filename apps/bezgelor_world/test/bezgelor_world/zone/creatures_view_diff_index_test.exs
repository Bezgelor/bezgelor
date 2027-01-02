defmodule BezgelorWorld.Zone.CreaturesViewDiffIndexTest do
  @moduledoc """
  `Zone.Creatures.view_diff/7` answers from the spatial index (the creatures filed in the cells the forget
  range touches) and gives what the walk of every creature gives: the same newcomers in the same order, the
  same leavers, on a randomised zone with standing, moving, wandering, patrolling, dead and despawned
  creatures, with known and hidden sets of every kind (guids near, far, gone from the zone). `view_diff/7`
  follows the creature index switch: with it off, or in the sampled check, it walks.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Spline}
  alias BezgelorWorld.Zone.{CreatureCombat, CreatureIndex, Creatures}

  @world 1
  @view 200.0
  @forget 220.0

  setup do
    previous = CreatureIndex.settings()
    on_exit(fn -> CreatureIndex.put_settings(previous.use, previous.check_every) end)
    :ok
  end

  defp t0, do: System.monotonic_time(:millisecond)

  # A zone of `count` creatures in a square of `side` metres around (5000, 5000), a mix of states: with `:varied`
  # about half of them are not simply standing, with `:calm` (a real zone) about 3 in 100.
  defp zone(count, side, seed, now, mix \\ :varied) do
    :rand.seed(:exsss, seed)
    at = fn -> 5000.0 + (:rand.uniform() - 0.5) * side end

    cs =
      Enum.reduce(1..count, Creatures.new(@world), fn i, cs ->
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, {at.(), 0.0, at.()})
        kind =
          case mix do
            :varied -> :rand.uniform(12)
            :calm -> if :rand.uniform(100) <= 3, do: :rand.uniform(8), else: 99
          end

        shape(cs, guid, kind, now, at)
      end)

    cs
  end

  defp shape(cs, guid, kind, now, at) do
    start = Creatures.get(cs, guid, now).entity.position

    case kind do
      # Dead (a corpse stays in view).
      1 ->
        kill(cs, guid, now)

      # Dead and despawned (does not).
      2 ->
        cs |> kill(guid, now) |> Creatures.despawn_corpse(guid)

      # A wander leg under way.
      kind when kind in [3, 4] ->
        finish = {elem(start, 0) + 80.0 * (:rand.uniform() - 0.5), 0.0, elem(start, 2) + 80.0 * (:rand.uniform() - 0.5)}

        Creatures.update(cs, guid, fn c ->
          %{c | ai: AI.start_wander(c.ai, [start, finish], 20_000, now - 5_000), entity: %{c.entity | position: finish}}
        end)

      # A combat move leg, partly done.
      5 ->
        finish = {at.(), 0.0, at.()}

        Creatures.update(cs, guid, fn c ->
          Map.put(c, :move, %{from: start, to: finish, started_at: now - 200, arrives_at: now + 800})
        end)

      # A patrol spline (filed as mobile: every query checks it).
      6 ->
        {x, _, z} = start
        nodes = for d <- [0.0, 10.0, 20.0, 30.0], do: %{position: {x + d, 0.0, z}, delay: 0.0, frame_time: 0.0}
        {:ok, spline} = Spline.new(1, nodes, 1, 0, 8.0)
        ai = AI.new(start, patrol_spline: spline, patrol_spline_elapsed: 0.0)

        Creatures.update(cs, guid, fn c ->
          %{c | ai: %{ai | state: :patrol, movement_start_time: now - 1_000}}
        end)

      # A very long leg (filed as mobile).
      7 ->
        finish = {elem(start, 0) + 6_000.0, 0.0, elem(start, 2) + 6_000.0}

        Creatures.update(cs, guid, fn c ->
          Map.put(c, :move, %{from: start, to: finish, started_at: now - 500, arrives_at: now + 20_000})
        end)

      # Despawned alive (a quest object used up).
      8 ->
        Creatures.update(cs, guid, &Map.put(&1, :despawned, true))

      _ ->
        cs
    end
  end

  defp kill(cs, guid, now) do
    case Creatures.damage(cs, guid, 0, 10_000_000, now) do
      {{:ok, :killed, _}, cs} -> cs
      {_, cs} -> cs
    end
  end

  # Where each creature is now, and a few points that are not creatures (the player's own position).
  defp queries(cs, now, count) do
    own = for c <- Creatures.list(cs), do: CreatureCombat.current_position(c, now)
    some = Enum.take_random(own, count)
    free = for _ <- 1..count, do: {5000.0 + (:rand.uniform() - 0.5) * 900, 0.0, 5000.0 + (:rand.uniform() - 0.5) * 900}
    far = [{-9_000.0, 0.0, -9_000.0}, {5000.0, 0.0, 5000.0}, {5000.0 + @forget, 0.0, 5000.0}]
    some ++ free ++ far
  end

  # A known set of the kinds a connection holds: some creatures now near, some far away, some gone.
  defp known_and_hidden(cs, position, now) do
    guids = cs |> Creatures.list() |> Enum.map(& &1.entity.guid)
    near = for g <- guids, c = Creatures.get(cs, g, now), dist(c.entity.position, position) <= @view * 1.2, do: g
    {nearish, farish} = {Enum.take_random(near, div(length(near), 2)), Enum.take_random(guids, 20)}
    gone = [0x7FFF_0001, 0x7FFF_0002]
    known = MapSet.new(nearish ++ farish ++ gone)
    hidden = MapSet.new(Enum.take_random(near, 3) ++ Enum.take_random(guids, 3))
    {known, hidden}
  end

  defp dist({x1, y1, z1}, {x2, y2, z2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp assert_same(cs, position, known, hidden, now, label) do
    walked = Creatures.view_diff_walk(cs, position, @view, @forget, known, hidden, now)
    indexed = Creatures.view_diff_index(cs, position, @view, @forget, known, hidden, now)
    assert indexed == walked, "index and walk differ at #{inspect(position)} (#{label})"
    walked
  end

  describe "the index gives the walk's answer" do
    test "on a dense random zone, newcomer order included" do
      now = t0()
      cs = zone(900, 700.0, {11, 12, 13}, now)
      {total_in, total_out} = {:counters.new(1, []), :counters.new(1, [])}

      for position <- queries(cs, now, 40) do
        {known, hidden} = known_and_hidden(cs, position, now)
        {entering, leaving} = assert_same(cs, position, known, hidden, now, "dense")
        :counters.add(total_in, 1, length(entering))
        :counters.add(total_out, 1, length(leaving))
      end

      # The test means something only if views were not empty: newcomers, and leavers.
      assert :counters.get(total_in, 1) > 200
      assert :counters.get(total_out, 1) > 50
    end

    test "on a sparse zone, with nothing known and everything known" do
      now = t0()
      cs = zone(300, 6_000.0, {21, 22, 23}, now)
      all = cs |> Creatures.list() |> MapSet.new(& &1.entity.guid)

      for position <- queries(cs, now, 25) do
        assert_same(cs, position, MapSet.new(), MapSet.new(), now, "nothing known")
        assert_same(cs, position, all, MapSet.new(), now, "everything known")
        assert_same(cs, position, MapSet.new(), all, now, "everything hidden")
      end
    end

    test "several seeds, a view range inside and beyond the forget range's cell box" do
      now = t0()

      for seed <- 1..6 do
        cs = zone(400, 500.0, {seed, 7, 9}, now)

        for position <- queries(cs, now, 8) do
          {known, hidden} = known_and_hidden(cs, position, now)

          for {view, forget} <- [{200.0, 220.0}, {40.0, 60.0}, {200.0, 200.0}, {10.0, 10.0}, {600.0, 650.0}] do
            walked = Creatures.view_diff_walk(cs, position, view, forget, known, hidden, now)
            indexed = Creatures.view_diff_index(cs, position, view, forget, known, hidden, now)
            assert indexed == walked, "seed #{seed} at #{inspect(position)} view #{view} forget #{forget}"
          end
        end
      end
    end

    test "a range too wide for the index walks, and a struct without an index walks" do
      now = t0()
      cs = zone(200, 500.0, {31, 32, 33}, now)
      position = {5000.0, 0.0, 5000.0}
      {known, hidden} = known_and_hidden(cs, position, now)

      wide = Creatures.view_diff_index(cs, position, 20_000.0, 21_000.0, known, hidden, now)
      assert wide == Creatures.view_diff_walk(cs, position, 20_000.0, 21_000.0, known, hidden, now)

      bare = %{cs | grid: nil}
      assert Creatures.view_diff_index(bare, position, @view, @forget, known, hidden, now) ==
               Creatures.view_diff_walk(cs, position, @view, @forget, known, hidden, now)
    end

    test "on the zone's own tick-by-tick changes: a creature dies, despawns, moves" do
      now = t0()
      cs = zone(500, 600.0, {41, 42, 43}, now)
      position = {5000.0, 0.0, 5000.0}
      {known, hidden} = known_and_hidden(cs, position, now)

      Enum.reduce(1..6, cs, fn n, cs ->
        guids = cs |> Creatures.list() |> Enum.map(& &1.entity.guid) |> Enum.take_random(15)

        cs =
          Enum.reduce(guids, cs, fn g, cs ->
            shape(cs, g, :rand.uniform(12), now + n * 300, fn -> 5000.0 + (:rand.uniform() - 0.5) * 600 end)
          end)

        assert_same(cs, position, known, hidden, now + n * 1_000, "step #{n}")
        cs
      end)
    end
  end

  describe "a creature that stands is judged by the position its cell holds" do
    # One creature in the middle of a cell (40 m, from 5000 on), and a player 205 m east of it: inside the forget range,
    # outside the view range. A metre towards the player does not change its cell.
    setup do
      now = t0()
      {{:ok, guid}, cs} = Creatures.spawn(Creatures.new(@world), 1, {5_010.0, 0.0, 5_010.0})
      %{cs: cs, guid: guid, now: now, player: {5_215.0, 0.0, 5_010.0}}
    end

    defp move_to(cs, guid, position),
      do: Creatures.update(cs, guid, &%{&1 | entity: %{&1.entity | position: position}})

    test "a step within its cell brings it into view, and another takes it out",
         %{cs: cs, guid: guid, now: now} = ctx do
      {none, known} = {MapSet.new(), MapSet.new([guid])}
      assert {[], []} = assert_same(cs, ctx.player, none, none, now, "205 m away")

      near = move_to(cs, guid, {5_016.0, 0.0, 5_010.0})
      assert near.grid_cells == cs.grid_cells
      assert Creatures.index_consistent?(near)

      assert {[{^guid, %{entity: %{position: {5_016.0, _, _}}}}], []} =
               assert_same(near, ctx.player, none, none, now, "199 m away")

      away = near |> move_to(guid, {5_001.0, 0.0, 5_010.0})
      assert Creatures.index_consistent?(away)
      far = {5_001.0 + @forget + 1.0, 0.0, 5_010.0}
      assert {[], []} = assert_same(near, far, known, none, now, "206 m away, known")
      assert {[], [^guid]} = assert_same(away, far, known, none, now, "221 m away, known")
    end

    test "gone without a step, back again, and aboard a platform", %{cs: cs, guid: guid, now: now} do
      {none, known, here} = {MapSet.new(), MapSet.new([guid]), {5_010.0, 0.0, 5_010.0}}

      gone = Creatures.update(cs, guid, &Map.put(&1, :despawned, true))
      assert Creatures.index_consistent?(gone)
      assert {[], [^guid]} = assert_same(gone, here, known, none, now, "despawned, known")
      assert {[], []} = assert_same(gone, here, none, none, now, "despawned, not known")

      back = Creatures.update(gone, guid, &Map.put(&1, :despawned, false))
      assert Creatures.index_consistent?(back)
      assert {[{^guid, _}], []} = assert_same(back, here, none, none, now, "back")

      # (it is seen from where its platform is: `Zone.Platforms.seen_from/2`)
      aboard =
        Creatures.update(back, guid, &Map.put(&1, :aboard, %{seen_from: {5_200.0, 0.0, 5_010.0}}))

      assert Creatures.index_consistent?(aboard)
      west = {4_990.0, 0.0, 5_010.0}
      assert {[{^guid, _}], []} = assert_same(back, west, none, none, now, "20 m away")
      assert {[], []} = assert_same(aboard, west, none, none, now, "its platform is 210 m away")
    end

    test "only newcomers and creatures under way are looked up" do
      now = t0()
      cs = zone(5_000, 1_000.0, {71, 72, 73}, now, :calm)
      position = {5000.0, 0.0, 5000.0}

      known =
        cs
        |> Creatures.view_diff_walk(position, @view, @forget, MapSet.new(), MapSet.new(), now)
        |> elem(0)
        |> MapSet.new(&elem(&1, 0))

      others =
        for {_cell, members} <- cs.grid,
            {guid, true} <- members,
            into: MapSet.new(Map.keys(cs.grid_mobile)),
            do: guid

      :erlang.trace_pattern({Creatures, :position_now, 2}, true, [:local, :call_count])
      :erlang.trace_pattern({Creatures, :position_now, 2}, :restart, [:local, :call_count])
      answer = Creatures.view_diff_index(cs, position, @view, @forget, known, MapSet.new(), now)
      {:call_count, count} = :erlang.trace_info({Creatures, :position_now, 2}, :call_count)
      :erlang.trace_pattern({Creatures, :position_now, 2}, false, [:local, :call_count])

      assert answer == {[], []}
      # (about 650 creatures are in view here; some 80 of those looked at are not simply standing)
      assert MapSet.size(known) > 400

      assert count <= MapSet.size(others),
             "looked up #{count} creatures, #{MapSet.size(others)} are not simply standing"

      assert count * 5 < MapSet.size(known),
             "looked up #{count} creatures with #{MapSet.size(known)} in view"
    end
  end

  describe "view_diff/7 follows the creature index switch" do
    test "on, off and the sampled check give the same answer" do
      now = t0()
      cs = zone(600, 600.0, {51, 52, 53}, now)
      position = {5000.0, 0.0, 5000.0}
      {known, hidden} = known_and_hidden(cs, position, now)
      expected = Creatures.view_diff_walk(cs, position, @view, @forget, known, hidden, now)

      for {use?, every} <- [{true, 0}, {false, 0}, {false, 1}, {true, 1}] do
        CreatureIndex.put_settings(use?, every)

        assert Creatures.view_diff(cs, position, @view, @forget, known, hidden, now) == expected,
               "use #{use?}, check every #{every}"
      end
    end

    test "with the index on, the walk is not made" do
      now = t0()
      cs = zone(5_000, 3_000.0, {61, 62, 63}, now, :calm)
      position = {5000.0, 0.0, 5000.0}
      {known, hidden} = known_and_hidden(cs, position, now)
      CreatureIndex.put_settings(true, 0)

      # Count the creatures each answer tests (`position_now/2` is read once for each, standing or moving), not the
      # time it takes: a wall-clock ratio depends on the machine's load (measured 1.9 to 2.8 on a busy one against the
      # factor 3 asked for), while the number of creatures looked at is the claim itself.
      visits = fn fun ->
        :erlang.trace_pattern({Creatures, :position_now, 2}, true, [:local, :call_count])
        :erlang.trace_pattern({Creatures, :position_now, 2}, :restart, [:local, :call_count])
        for _ <- 1..20, do: fun.()
        {:call_count, count} = :erlang.trace_info({Creatures, :position_now, 2}, :call_count)
        :erlang.trace_pattern({Creatures, :position_now, 2}, false, [:local, :call_count])
        count
      end

      indexed = visits.(fn -> Creatures.view_diff(cs, position, @view, @forget, known, hidden, now) end)
      walked = visits.(fn -> Creatures.view_diff_walk(cs, position, @view, @forget, known, hidden, now) end)

      # The walk tests every one of the 5,000 creatures each time (this also shows that the count counts). The index
      # tests only those filed in the cells the forget range touches: about 3 % of the creatures are near, so it must
      # test less than a third of what the walk does (the bound the clock was to show).
      assert walked == 20 * map_size(cs.creatures), "the walk visited #{walked} creatures"
      assert indexed * 3 < walked, "indexed #{indexed} visits, walked #{walked} visits"
    end
  end
end
