defmodule BezgelorWorld.Quest.PowerByProxyGladeTest do
  @moduledoc """
  "Power by Proxy" (9086, 9089; issue #2436), part 2: the glade and the Bottomless Chasm, in the real world 2967 on
  the real data. Every step of the event from "Meet with Drusera" to the far side of the chasm by the player's own
  walking, talking and casting; and a player who dies, logs out, leaves, skips ahead, falls or trails behind.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.PowerByProxyHelpers

  alias BezgelorWorld.HoloCrypt
  alias BezgelorWorld.Scripts.PowerByProxy.{Chasm, Glade, Powers}

  @moduletag timeout: 240_000

  @world 2967
  # The event's objectives.
  @meet 2223
  @listen 2268
  @watch 2267
  @learn 2275
  @trees 2226
  @plants 2273
  @chasm 2224
  @learn_pillars 2284
  @climb 2227
  @cross 2228
  @follow 2229

  @drusera 53_461
  @drusera_glade {229.34, -934.51, 78.89}
  @drusera_chasm {12.67, -915.59, 170.71}
  @tree 53_409
  @seed_pod 53_419
  @seedling 53_519
  @pillar 53_062

  # The pillars of the climb and of the crossing, as `Chasm.pillars/0` lists them.
  @climbing 0..7
  @crossing 8..14
  @cliff 42_118
  @far_side 45_342

  # -- the player's own actions ------------------------------------------------------------------------

  # Grow Plants at each of `n` units of a creature id, from 6 m away, no sooner than its cooldown allows.
  defp grow(zone, guid, creature_id, n) do
    for _ <- 1..n do
      unit =
        eventually(
          fn ->
            zone
            |> creatures_of(creature_id, where(zone, guid))
            |> Enum.reject(
              &MapSet.member?(script_state(zone, "PowerByProxy").grown, &1.entity.guid)
            )
            |> Enum.min_by(&distance(&1.entity.position, where(zone, guid)), fn -> nil end)
          end,
          5_000
        )

      assert unit, "no #{creature_id} left to grow"
      {x, y, z} = at = unit.entity.position
      go(zone, guid, {x + 6.0, y, z})
      assert press(zone, guid, at) == :cast
      taken = fn -> MapSet.member?(script_state(zone, "PowerByProxy").grown, unit.entity.guid) end
      assert eventually(taken, 3_000), "the cast at #{creature_id} took nothing"
      Process.sleep(3_050)
      unit.entity
    end
  end

  defp pillars(zone) do
    for {base, stops} <- Chasm.pillars() do
      %{guid: guid} = unit(zone, @pillar, base, 3.0)
      %{guid: guid, base: base, stops: stops}
    end
  end

  defp height(zone, guid) do
    {:ok, {_, y, _}} = Instance.platform_to_world(zone, guid, {0.0, 0.0, 0.0})
    y
  end

  # The middle of a pillar's top.
  defp top(zone, %{guid: guid}) do
    {:ok, at} = Instance.platform_to_world(zone, guid, {0.0, 0.57, 0.0})
    at
  end

  # Move Exanite Pillar at `pillar` until it stands at `y`.
  defp raise_to(zone, guid, pillar, y) do
    at = where(zone, guid)
    if distance(at, pillar.base) > 1.0, do: go(zone, guid, at, facing(at, pillar.base))
    assert press(zone, guid) == :cast

    assert eventually(fn -> abs(height(zone, pillar.guid) - y) < 0.05 end, 4_000),
           "pillar at #{height(zone, pillar.guid)}, not #{y}"
  end

  # Raise the next pillar from where the player stands and go onto it, then ride it to each further stop.
  defp raise_and_mount(zone, guid, %{stops: [first | further]} = pillar) do
    raise_to(zone, guid, pillar, first)
    go(zone, guid, top(zone, pillar))

    for y <- further do
      raise_to(zone, guid, pillar, y)
      go(zone, guid, top(zone, pillar))
    end
  end

  # -- the walk ------------------------------------------------------------------------------------------

  for quest <- [9086, 9089] do
    test "quest #{quest}: every step from the arrival to the far side, by the player's own actions" do
      quest = unquote(quest)
      [id] = characters(1)
      zone = proxy_zone()
      guid = come_in(zone, id, quest: quest)

      # Nothing happens by itself: the player walks up to her.
      collect_packets_for(1_500)
      assert_open(zone, [@meet])
      go(zone, guid, {233.0, -934.5, 83.0})
      assert_open(zone, [@listen])
      assert press(zone, guid, @drusera_glade) == :none

      # She speaks, and grows a tree behind herself.
      assert_open(zone, [@watch], 12_000)
      assert [505_592, 500_665, 518_002] == Enum.take(said(zone), 3)
      assert creatures_of(zone, @tree, @drusera_glade, 15.0) == []
      assert_open(zone, [@learn], 8_000)
      assert [_] = creatures_of(zone, @tree, @drusera_glade, 15.0)

      # The power comes with the talk.
      refute has_power?(zone, guid, Glade.gift())
      talk_to_drusera(zone, guid, @drusera_glade)
      assert_open(zone, [@trees, @plants])
      await_power(zone, guid, Glade.gift())

      # Five plants change their look where they stand; three pods become trees.
      seedlings = grow(zone, guid, @seedling, 5)
      assert eventually(fn -> open(zone) == [@trees] end, 6_000)

      for s <- seedlings,
          do: assert(%{entity: %{creature_id: @seedling}} = Instance.get_creature(zone, s.guid))

      pods = grow(zone, guid, @seed_pod, 3)
      assert_open(zone, [@chasm], 6_000)
      for p <- pods, do: assert([_] = creatures_of(zone, @tree, p.position, 2.0))
      assert Enum.filter(messages(zone), &(&1 in [6727, 6728])) == [6727, 6728]
      await_no_power(zone, guid, Glade.gift())

      # Drusera waits at the chasm, and nowhere else.
      go(zone, guid, @drusera_chasm)
      assert_open(zone, [@learn_pillars])
      assert [_] = creatures_of(zone, @drusera, @drusera_chasm, 3.0)
      assert creatures_of(zone, @drusera, @drusera_glade, 5.0) == []
      talk_to_drusera(zone, guid, @drusera_chasm)
      assert_open(zone, [@climb])
      await_power(zone, guid, Chasm.gift())

      # Up the cliff, from pillar to pillar.
      pillars = pillars(zone)
      [first | climb] = Enum.slice(pillars, @climbing)
      go(zone, guid, top(zone, first))
      raise_to(zone, guid, first, hd(first.stops))
      go(zone, guid, top(zone, first))
      for p <- climb, do: raise_and_mount(zone, guid, p)
      assert_open(zone, [@climb])
      go(zone, guid, place(@cliff))
      assert_open(zone, [@cross])

      # And over the chasm.
      for p <- Enum.slice(pillars, @crossing), do: raise_and_mount(zone, guid, p)
      assert_open(zone, [@cross])
      go(zone, guid, place(@far_side))
      assert_open(zone, [@follow])
      await_no_power(zone, guid, Chasm.gift())

      assert progress(id, quest) == [1, 1, 0]
      assert script_errors(zone) == []
    end
  end

  # -- the powers --------------------------------------------------------------------------------------

  test "the cast script hears exactly the borrowed powers, and each gift's bar has its power" do
    assert Enum.sort(Powers.Casts.__script__().ids) == Enum.sort(Powers.spells())

    # Gift => button. The Wind Blast (57489) casts the one the script hears at the swarms; the Empowering Blaze (78212)
    # is heard by nobody: the script sees it on the player.
    buttons = %{
      57_620 => 57_636,
      57_756 => 57_704,
      58_680 => 57_489,
      58_853 => 58_856,
      58_823 => 58_824,
      58_875 => 60_515,
      58_895 => 57_489,
      59_227 => 78_212,
      63_306 => 58_706
    }

    assert Enum.sort(Map.keys(buttons)) == Enum.sort(Powers.gifts())

    assert Enum.any?(
             BezgelorData.Store.get_spell4_effects(57_489),
             &(&1.effectType == 26 and &1.dataBits00 == 57_598)
           )

    # (effect type 23, ActionBarSet: its first data is the ActionBarShortcutSet)
    for {gift, power} <- buttons do
      assert [bar] =
               for(
                 %{effectType: 23} = e <- BezgelorData.Store.get_spell4_effects(gift),
                 do: e.dataBits00
               )

      assert {_type, ^power} = BezgelorData.Store.action_bar_shortcut(bar, 0)
    end
  end

  test "a cast that takes no pod or seedling grows nothing, and one plant grows once" do
    [id] = characters(1)
    zone = proxy_zone()
    guid = come_in(zone, id)
    skip_to(zone, @trees)
    await_power(zone, guid, Glade.gift())

    # Beside every plant.
    go(zone, guid, {238.0, -934.07, 90.0})
    assert press(zone, guid, {238.0, -934.07, 92.0}) == :cast
    Process.sleep(3_100)
    assert MapSet.size(script_state(zone, "PowerByProxy").grown) == 0

    # The same seedling twice.
    [plant] = grow(zone, guid, @seedling, 1)
    assert press(zone, guid, plant.position) == :cast
    Process.sleep(5_000)
    assert step(zone, @plants).count == 1
    assert step(zone, @trees).count == 0
    assert script_errors(zone) == []
  end

  test "there are more plants than the steps ask for, and what is left over counts nothing" do
    [id] = characters(1)
    zone = proxy_zone()
    guid = come_in(zone, id)
    skip_to(zone, @trees)
    assert length(creatures_of(zone, @seed_pod, place(41_310))) > 3
    assert length(creatures_of(zone, @seedling, place(41_310))) > 5

    await_power(zone, guid, Glade.gift())
    grow(zone, guid, @seed_pod, 4)
    assert eventually(fn -> open(zone) == [@plants] end, 6_000)
    assert step(zone, @trees).count == 3
    assert script_errors(zone) == []
  end

  # -- the pillars -------------------------------------------------------------------------------------

  test "a pillar takes its rider up, answers the player it is in front of, and nobody else's back" do
    [id] = characters(1)
    zone = proxy_zone()
    guid = come_in(zone, id, at: {17.0, -915.6, 172.0})
    skip_to(zone, @climb)
    await_power(zone, guid, Chasm.gift())
    [first, second | _] = pillars(zone)

    # With the back to all of them the cast raises none.
    {x, _, _} = first.base
    foot = {17.0, -915.6, 172.0}
    go(zone, guid, foot, facing(first.base, foot))
    assert press(zone, guid) == :cast
    Process.sleep(2_500)
    assert script_state(zone, "PowerByProxy").pillars == %{}

    # A rider's position relative to the pillar is the zone's, on the way up as well.
    go(zone, guid, top(zone, first))
    before = height(zone, first.guid)
    raise_to(zone, guid, first, hd(first.stops))
    assert height(zone, first.guid) > before + 3.0
    {:ok, {rx, ry, _}} = Instance.platform_to_world(zone, first.guid, {0.0, 0.57, 0.0})
    assert_in_delta rx, x, 0.01
    assert_in_delta ry, hd(first.stops) + 0.57, 0.05

    # Somebody who comes later is shown the pillar where it stands now.
    assert_in_delta elem(Instance.get_creature(zone, first.guid).entity.position, 1),
                    hd(first.stops),
                    0.05

    assert_in_delta height(zone, second.guid), elem(second.base, 1), 0.05
    assert script_errors(zone) == []
  end

  test "a raised pillar nobody stands on sinks back, one with a player on it stays" do
    [a, b] = characters(2)
    zone = proxy_zone()
    rider = come_in(zone, a, at: {17.0, -915.6, 172.0})
    other = come_in(zone, b, at: {17.0, -915.6, 172.0})
    skip_to(zone, @climb)
    for g <- [rider, other], do: await_power(zone, g, Chasm.gift())
    [first, second | _] = pillars(zone)

    for {guid, p} <- [{rider, first}, {other, second}] do
      go(zone, guid, top(zone, p))
      raise_to(zone, guid, p, hd(p.stops))
      go(zone, guid, top(zone, p))
    end

    go(zone, other, {17.0, -915.6, 172.0})
    down = fn p -> abs(height(zone, p.guid) - elem(p.base, 1)) < 0.05 end
    assert eventually(fn -> down.(second) end, Chasm.stays_ms() + 10_000)
    refute down.(first)

    # (and it can be raised again)
    go(zone, other, top(zone, second))
    raise_to(zone, other, second, hd(second.stops))
    assert script_errors(zone) == []
  end

  # -- falling, dying, leaving, trailing behind --------------------------------------------------------

  test "who falls into the chasm is put back where the open step starts" do
    [id] = characters(1)
    zone = proxy_zone()
    guid = come_in(zone, id, at: {17.0, -915.6, 172.0})

    # Before the pillars are given, on the climb and on the crossing.
    for {objective, n} <- Enum.with_index([@chasm, @climb, @cross, @follow]) do
      skip_to(zone, objective)
      {back, _yaw} = Chasm.back(script_state(zone, "PowerByProxy"))
      go(zone, guid, {-44.0, -960.0, 190.0})
      assert eventually(fn -> distance(where(zone, guid), back) < 1.0 end, 3_000)
      assert_receive {:connection_message, {:server_carried, ^back, _}}, 3_000
      assert Enum.count(messages(zone), &(&1 == 6684)) == n + 1
    end

    assert Chasm.back(%{steps: %{}}) != Chasm.back(%{steps: %{@climb => :succeeded}})
    # (the fall costs nothing)
    {:ok, %{health: health, max_health: max}} = Instance.get_entity(zone, guid)
    assert health == max
    assert script_errors(zone) == []
  end

  test "nobody on the ground of the glade or on the pillars is taken for a falling one" do
    for l <- [41_310, 42_025, 42_103, @cliff, @far_side], do: refute(Chasm.falling?(place(l)))
    for {{x, y, z}, _} <- Chasm.pillars(), do: refute(Chasm.falling?({x, y, z}))
  end

  test "a player who skips ahead finds each step in its order" do
    [id] = characters(1)
    zone = proxy_zone()
    # Straight to the far side, past Drusera, the plants and the chasm.
    guid = come_in(zone, id, at: place(@far_side))
    go(zone, guid, place(@cliff))
    go(zone, guid, place(@far_side))
    collect_packets_for(2_000)
    assert_open(zone, [@meet])
    refute has_power?(zone, guid, Chasm.gift())

    # On the cliff before the climb opens: nothing of it counts until Drusera has given the power.
    go(zone, guid, place(@cliff))
    skip_to(zone, @learn_pillars)
    talk_to_drusera(zone, guid, @drusera_chasm)
    go(zone, guid, place(@cliff))
    assert_open(zone, [@cross])
    assert script_errors(zone) == []
  end

  test "a relog in mid-air, and a return into a later step: the power and the way back are there again" do
    [a, b] = characters(2)
    zone = proxy_zone()
    first = come_in(zone, a)
    # (a companion, so that the run goes on)
    come_in(zone, b)
    skip_to(zone, @trees)
    await_power(zone, first, Glade.gift())

    {:ok, _} = Instance.leave(zone, first)
    first = come_in(zone, a)
    await_power(zone, first, Glade.gift())

    # Gone while the others go on to the crossing; back where they fell.
    {:ok, _} = Instance.leave(zone, first)
    skip_to(zone, @cross)
    first = come_in(zone, a, at: {-44.0, -960.0, 190.0})
    {cliff, _} = Chasm.back(script_state(zone, "PowerByProxy"))
    assert eventually(fn -> distance(where(zone, first), cliff) < 1.0 end, 5_000)
    await_power(zone, first, Chasm.gift())
    refute has_power?(zone, first, Glade.gift())
    assert script_errors(zone) == []
  end

  test "a second member who comes late has the open step's power, and may still climb once the first is over" do
    [a, b] = characters(2)
    zone = proxy_zone()
    first = come_in(zone, a, at: place(@far_side))
    skip_to(zone, @follow)

    late = come_in(zone, b)
    refute has_power?(zone, late, Chasm.gift())
    go(zone, late, {17.0, -915.6, 172.0})
    await_power(zone, late, Chasm.gift())
    [pillar | _] = pillars(zone)
    go(zone, late, top(zone, pillar))
    raise_to(zone, late, pillar, hd(pillar.stops))
    go(zone, late, top(zone, pillar))

    # Away from the chasm the bar goes.
    go(zone, late, place(41_310))
    await_no_power(zone, late, Chasm.gift())
    assert distance(where(zone, first), place(@far_side)) < 1.0
    assert script_errors(zone) == []
  end

  test "a death wakes at the start of the open step, wherever the body lies" do
    [id] = characters(1)
    zone = proxy_zone()
    come_in(zone, id)

    wakes = fn objective, died ->
      skip_to(zone, objective)
      done? = &(step(zone, &1).status == :succeeded)

      assert {:ok, %{position: at}, _name} =
               HoloCrypt.instance(%{world_id: @world, position: died}, done?)

      at
    end

    for {objective, at} <- [
          {@meet, place(41_310)},
          {@climb, {17.0, -915.6, 172.0}},
          {@cross, place(@cliff)},
          {@follow, place(@far_side)}
        ],
        died <- [place(41_310), {-44.0, -960.0, 190.0}, place(@far_side)] do
      assert distance(wakes.(objective, died), at) < 3.0, "#{objective}, died at #{inspect(died)}"
    end

    assert script_errors(zone) == []
  end
end
