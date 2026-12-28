defmodule BezgelorWorld.Housing.SmallPlugsFlowTest do
  @moduledoc """
  The Geyser Gully (HousingPlugItem 537), the Hedge Maze (98), the Zen Pond (290), the Retris Tower (562) and the seats of
  the Tiki Hangout (575) through the real residence zone instance (#1020): a geyser throws the player who steps into it,
  the maze's jabbits hop about and can be killed, both count for their achievements, the fish swim, the tower makes its
  players light, a chair is sat on, and all of it goes with the plug.
  """
  use BezgelorWorld.Test.PlugHome

  alias BezgelorCore.TimeScale
  alias BezgelorProtocol.Packets.World.{ClientEntityInteractChair, ServerEntityCreate}
  alias BezgelorWorld.Handler.ChairHandler
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Scripts.Housing.{GeyserGully, PlugCritters, RetrisTower}
  alias BezgelorWorld.Zone.Instance

  @plot 2
  @water_dancer 6214
  @hedge_defender 2424

  # An achievement's count so far.
  defp counted(owner, id) do
    {:ok, %{achievements: achievements}} = Progress.state(owner.id)
    Map.get(achievements.rows, id, %{data0: 0}).data0
  end

  describe "the Geyser Gully" do
    defp leaps(home), do: Enum.count(log(home), &match?({:apply_aura, _, 82_015}, &1))

    test "each geyser throws a player who steps in, counts for Water Dancer, and one who stays in goes again",
         %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(537, 3, @plot)
      [first, second, third] = Enum.map(home.nodes, & &1.position)
      {x, y, z} = first

      for {vent, n} <- [{first, 1}, {second, 2}, {third, 3}] do
        go(home, vent)
        # (the script looks for a new plug every 5 s)
        wait_until(fn -> leaps(home) == n end, 8_000)
        wait_until(fn -> has?(home, GeyserGully.leap()) end, 2_000)
        wait_until(fn -> counted(owner, @water_dancer) == n end, 2_000)
        # (in the air)
        go(home, {elem(vent, 0), elem(vent, 1) + 20.0, elem(vent, 2)})
        Process.sleep(600)
      end

      # Beside one: nothing.
      go(home, {x + 3.0, y - 2.0, z})
      Process.sleep(1_500)
      assert leaps(home) == 3

      # Not thrown (held, say): again after a while, not with every look.
      go(home, first)
      wait_until(fn -> leaps(home) == 4 end, 3_000)
      Process.sleep(1_000)
      assert leaps(home) == 4
      wait_until(fn -> leaps(home) == 5 end, GeyserGully.again_ms())

      unplug(home)
      wait_until(fn -> nodes(home.key, @plot) == [] end, 5_000)
      gone = counted(owner, @water_dancer)
      assert gone >= 5
      Process.sleep(GeyserGully.again_ms() + 500)
      assert counted(owner, @water_dancer) == gone
    end
  end

  describe "the Zen Pond" do
    test "its fish swim about under the water of the pond, and go with it", %{
      owner: owner,
      state: state
    } do
      home = state |> at_home(owner) |> build(290, 4, @plot)
      fish = PlugCritters.fish()
      {:pool, pool} = PlugCritters.stops(fish)
      at = fn -> Map.new(units(home, fish), &{&1.entity.guid, &1.entity.position}) end
      start = at.()
      assert map_size(start) == 4
      {:ok, legs} = Agent.start_link(fn -> MapSet.new() end)
      # The middle of the pond's places, in the zone: from the first fish, that is at {-4, 2}.
      %{position: {x, y, z}} = hd(home.nodes)
      {mx, mz} = {x + 4.0, z - 2.0}

      wait_until(
        fn ->
          # On the way between two of the places, under the water.
          for {_, {fx, fy, fz}} <- at.() do
            assert_in_delta fy, y, 0.05
            ways = for a <- pool, b <- pool, a != b, do: off({fx - mx, fz - mz}, a, b)
            assert Enum.min(ways) < 0.7
          end

          # (kept here, as the zone's log is short)
          for %{at: ms, action: {:move_to, guid, to, _}} <- Instance.scripts(home.key, :log),
              is_map_key(start, guid),
              do: Agent.update(legs, &MapSet.put(&1, {guid, ms, to}))

          legs
          |> Agent.get(& &1)
          |> Enum.frequencies_by(&elem(&1, 0))
          |> Enum.count(&(elem(&1, 1) >= 2)) == 4
        end,
        30_000
      )

      # Each got to its first place, at 0.8 m/s, before it left for the second.
      for {guid, {sx, _, sz}} <- start do
        [{_, left, {x, _, z}}, {_, again, _} | _] =
          legs
          |> Agent.get(& &1)
          |> Enum.filter(&(elem(&1, 0) == guid))
          |> Enum.sort_by(&elem(&1, 1))

        assert again - left >= :math.sqrt((x - sx) ** 2 + (z - sz) ** 2) / 0.8 * 1_000
      end

      unplug(home)
      wait_until(fn -> count(home, fish) == 0 end, 5_000)
    end
  end

  describe "the Retris Tower" do
    test "makes who comes on its plot light, at any height and until they are down again beside it",
         %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(562, 1, @plot)
      light = RetrisTower.gravity()
      %{position: {x, y, z}} = node(home, RetrisTower.tower())
      given = fn -> Enum.count(log(home), &match?({:apply_aura, _, ^light}, &1)) end

      # (the script looks for a new plug every 5 s)
      go(home, {x + 12.0, y, z})
      wait_until(fn -> has?(home, light) end, 8_000)

      # Up the tower and off it: light still, and never given twice.
      for at <- [{x, y + 190.0, z}, {x + 30.0, y + 100.0, z}] do
        go(home, at)
        Process.sleep(600)
        assert has?(home, light)
      end

      assert given.() == 1
      go(home, {x + 30.0, y, z})
      wait_until(fn -> not has?(home, light) end, 4_000)

      # Beside the plot: nothing.
      go(home, {x + 20.0, y, z})
      Process.sleep(1_000)
      refute has?(home, light)

      # In a room far below the plot: nothing either, and who is moved there loses it.
      go(home, {x, y - 100.0, z})
      Process.sleep(1_000)
      refute has?(home, light)
      go(home, {x, y, z})
      wait_until(fn -> has?(home, light) end, 4_000)
      go(home, {x, y - 100.0, z})
      wait_until(fn -> not has?(home, light) end, 4_000)

      # Light again, and the plug goes.
      go(home, {x, y, z})
      wait_until(fn -> has?(home, light) end, 4_000)
      unplug(home)
      wait_until(fn -> not has?(home, light) end, 5_000)
    end
  end

  describe "the Tiki Hangout" do
    test "a player sits on one of its chairs, which the client is told is the one it draws", %{
      owner: owner,
      state: state
    } do
      home = state |> at_home(owner) |> build(575, 28, @plot)
      zone = :sys.get_state(home.pid)

      chairs =
        for %{guid: guid, creature_id: 75_863} <- home.nodes,
            do: zone.zone_creatures.creatures[guid]

      assert length(chairs) == 28

      packets = Enum.map(chairs, &ServerEntityCreate.from_creature/1)
      assert Enum.all?(packets, &(&1.active_prop_id in 7_316_226..7_316_318 and &1.socket_id > 0))

      %{entity: %{guid: chair, position: at}} = hd(chairs)
      go(home, at)

      sat =
        ChairHandler.interact(home.state, %ClientEntityInteractChair{
          chair_unit_id: chair,
          remove: false
        })

      assert sat.session_data[:chair] == chair
      refute ChairHandler.stand_up(sat).session_data[:chair]
    end
  end

  describe "the Hedge Maze" do
    defp runs, do: PlugCritters.jabbit() |> PlugCritters.stops() |> elem(1)

    # Where a jabbit is from the middle of its plot, by the place the plug stood the first one at.
    defp middle(home) do
      %{position: {x, _, z}} = hd(home.nodes)
      {sx, sz} = runs() |> hd() |> Enum.at(1)
      {x - sx, z - sz}
    end

    defp off(point, stop, next) do
      {{x, z}, {ax, az}, {bx, bz}} = {point, stop, next}
      {dx, dz} = {bx - ax, bz - az}
      t = ((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz)
      t = t |> max(0.0) |> min(1.0)
      :math.sqrt((ax + t * dx - x) ** 2 + (az + t * dz - z) ** 2)
    end

    # How far a place is from the nearest way between two stops.
    defp off_ways({x, z}, {cx, cz}) do
      for(
        run <- runs(),
        [stop, next] <- Enum.chunk_every(run, 2, 1, :discard),
        do: off({x - cx, z - cz}, stop, next)
      )
      |> Enum.min()
    end

    defp at(home),
      do:
        for(
          %{entity: e} <- units(home, PlugCritters.jabbit()),
          into: %{},
          do: {e.guid, e.position}
        )

    test "three jabbits hop from stop to stop, on their ways", %{owner: owner, state: state} do
      home = state |> at_home(owner) |> build(98, 3, @plot)
      middle = middle(home)
      start = at(home)
      assert map_size(start) == 3

      wait_until(
        fn ->
          now = at(home)

          for {_, {x, _, z}} <- now, do: assert(off_ways({x, z}, middle) < 0.7)

          Enum.all?(start, fn {guid, {x, _, z}} ->
            {nx, _, nz} = now[guid]
            :math.sqrt((nx - x) ** 2 + (nz - z) ** 2) > 1.0
          end)
        end,
        20_000
      )
    end

    test "a killed one drops nothing, also before the script has seen it", %{
      owner: owner,
      state: state
    } do
      previous = Application.get_env(:bezgelor_world, :loot)
      tier = %{junk: 1.0, junk_max: 1, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0}
      Application.put_env(:bezgelor_world, :loot, %{tiers: %{minor: tier, standard: tier}})

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :loot, previous),
          else: Application.delete_env(:bezgelor_world, :loot)
      end)

      home = state |> at_home(owner) |> build(98, 3, @plot)
      [%{entity: jabbit}, %{entity: other} | _] = units(home, PlugCritters.jabbit())
      {x, y, z} = jabbit.position
      go(home, {x, y, z + 1.0})
      dropped = fn guid -> Enum.any?(Instance.loot_list(home.pid).drops, &(&1.owner == guid)) end

      {:ok, :killed, _} = Instance.damage_creature(home.key, jabbit.guid, home.player, 1_000_000)
      refute dropped.(jabbit.guid)

      # The same unit without the two words in its spawn drops something: the loot here is sure.
      :ok =
        Instance.update_creature(
          home.key,
          other.guid,
          &%{&1 | spawn_def: Map.drop(&1.spawn_def, [:no_loot, :no_experience])}
        )

      {:ok, :killed, _} = Instance.damage_creature(home.key, other.guid, home.player, 1_000_000)
      assert dropped.(other.guid)
    end

    test "one that is hit does not fight back; killed, it counts for Hedge Defender and another comes",
         %{owner: owner, state: state} do
      on_exit(fn -> TimeScale.put_factor!(1) end)
      home = state |> at_home(owner) |> build(98, 3, @plot)
      wait_until(fn -> Enum.any?(log(home), &match?({:auto_attack, _, false}, &1)) end, 5_000)
      health = fn -> :sys.get_state(home.pid).entities[home.player].health end

      [%{entity: jabbit}, %{entity: other} | _] = units(home, PlugCritters.jabbit())
      assert jabbit.max_health > 1
      {x, y, z} = jabbit.position
      go(home, {x, y, z + 1.0})
      full = health.()
      {:ok, _, _} = Instance.damage_creature(home.key, jabbit.guid, home.player, 1)
      Process.sleep(3_000)
      assert health.() >= full

      # (a minute is 2 s from here on)
      TimeScale.put_factor!(30)
      {:ok, :killed, _} = Instance.damage_creature(home.key, other.guid, home.player, 1_000_000)
      wait_until(fn -> counted(owner, @hedge_defender) == 1 end, 3_000)
      assert count(home, PlugCritters.jabbit()) == 2
      wait_until(fn -> count(home, PlugCritters.jabbit()) == 3 end, 10_000)

      unplug(home)
      wait_until(fn -> count(home, PlugCritters.jabbit()) == 0 end, 5_000)
    end
  end
end
