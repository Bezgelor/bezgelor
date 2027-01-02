defmodule BezgelorWorld.Quest.PowerByProxyVillageTest do
  @moduledoc """
  "Power by Proxy" (9086, 9089; issue #2436), part 3: the village, its Elder, the three gardens and the celebration, in
  the real world 2967 on the real data. Every step of the event from "Follow Drusera" to "Witness the Darkening Skies" by
  the player's own walking, talking and casting; and a player who runs ahead, falls behind, is gone while building, leaves
  Drusera's circle, dies, logs out, or has a companion.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.PowerByProxyHelpers

  alias BezgelorWorld.HoloCrypt
  alias BezgelorWorld.Scripts.PowerByProxy.{Chasm, Gardens, Village}

  @moduletag timeout: 600_000

  @world 2967
  # The event's objectives.
  @cross 2228
  @follow 2229
  @witness 2225
  @learn 2232
  @shrubs 2230
  @boulders 2280
  @ask 2286
  @learn_building 2231
  @build 2283
  @ask_again 2233
  @meet_carmine 2234
  @rocks 2235
  @meet_teal 2240
  @overgrowth 2281
  @square 2241
  @celebrate 2290
  @dark_skies 2289

  @drusera 53_761
  @drusera_of_the_square 53_784
  @elder 53_764
  @shrub 53_257
  @boulder 53_268
  @leaf_guardian 53_260
  @stone_guardian 53_265
  @rock 53_897
  @swarm 53_369
  @plant 53_914
  @pillar 53_534
  @circle 56_652
  @focal_point 53_880
  @frizlet 53_263
  @steamglider 53_264
  @dawngrazer 53_762
  @jabbit 53_763

  @far_side 45_342
  @centre {-243.09, -878.24, 343.15}
  @drusera_place {-230.65, -878.24, 343.69}
  @elder_place {-237.12, -878.24, 339.04}

  # -- the player's own actions ------------------------------------------------------------------------

  defp state(zone), do: script_state(zone, "PowerByProxy")

  # Come in on the far side of the chasm with the event at `objective`.
  defp village(id, objective, opts \\ []) do
    zone = proxy_zone()
    guid = come_in(zone, id, Keyword.put_new(opts, :at, place(@far_side)))
    skip_to(zone, objective)
    {zone, guid}
  end

  # Create Sentient Life at a shrub or boulder, from 10 m nearer the plateau.
  defp create(zone, guid, creature_id) do
    unit =
      zone
      |> standing(creature_id)
      |> Enum.reject(&MapSet.member?(state(zone).grown, &1.entity.guid))
      |> Enum.min_by(&distance(&1.entity.position, where(zone, guid)))

    {x, y, z} = at = unit.entity.position
    {cx, _, cz} = @centre
    d = distance({x, 0.0, z}, {cx, 0.0, cz})
    go(zone, guid, {x + (cx - x) * 10 / d, y, z + (cz - z) * 10 / d})
    assert press(zone, guid, at) == :cast
    Process.sleep(3_100)
    unit.entity
  end

  # The six walls of a site, true when they stand.
  defp walls(zone, site) do
    props = for row <- Village.sites()[site].pillars, {prop, _} <- row, do: prop

    zone
    |> creatures_of(@pillar, @centre)
    |> Enum.filter(&(&1.spawn_def.active_prop_id in props))
    |> Enum.map(&(Map.get(&1, :door_open) != true))
  end

  # Grow Building at a site's focal point until the building is begun.
  defp begin_building(zone, guid, site) do
    began = fn -> match?(%{by: ^guid}, state(zone).village.sites[site]) end

    # (a cast before the last one is over, or within its cooldown, is refused)
    tried = fn _ ->
      press(zone, guid, Village.sites()[site].focus)
      eventually(began, 1_200)
    end

    assert Enum.any?(1..6, tried), "nothing begun at #{site}"
  end

  defp build(zone, guid, site) do
    begin_building(zone, guid, site)
    built = fn -> MapSet.member?(state(zone).village.built, site) end
    assert eventually(built, 14_000), "the #{site} building did not stand"
  end

  # Propelling Pillar at each group of rocks, from the garden's stone, no sooner than its cooldown allows.
  defp clear_rocks(zone, guid) do
    case standing(zone, @rock) do
      [] ->
        :ok

      [%{entity: %{position: {x, y, z}}} | _] = rocks ->
        group =
          for %{entity: %{position: {rx, _, rz}}} <- rocks,
              abs(rx - x) < 7,
              abs(rz - z) < 7,
              do: {rx, rz}

        n = length(group)

        at =
          {Enum.sum(for {rx, _} <- group, do: rx) / n, y,
           Enum.sum(for {_, rz} <- group, do: rz) / n}

        assert press(zone, guid, at) == :cast
        Process.sleep(5_100)
        clear_rocks(zone, guid)
    end
  end

  # Wind Blast from the garden's stone at the nearest swarm.
  defp clear_swarms(zone, guid, middle) do
    case Enum.sort_by(standing(zone, @swarm), &distance(&1.entity.position, middle)) do
      [] ->
        :ok

      [%{entity: %{position: at}} | _] ->
        go(zone, guid, middle, facing(middle, at))
        assert press(zone, guid) == :cast
        Process.sleep(2_100)
        clear_swarms(zone, guid, middle)
    end
  end

  # Empowering Blaze, and a run from plant to plant.
  defp burn_overgrowth(zone, guid) do
    left =
      Enum.reject(
        standing(zone, @plant),
        &MapSet.member?(state(zone).gardens.clearing, &1.entity.guid)
      )

    case left do
      [] ->
        :ok

      plants ->
        unless Enum.any?([78_212, 58_863], &has_power?(zone, guid, &1)), do: press(zone, guid)
        here = where(zone, guid)
        nearest = Enum.min_by(plants, &distance(&1.entity.position, here))
        go(zone, guid, nearest.entity.position)
        Process.sleep(600)
        burn_overgrowth(zone, guid)
    end
  end

  # A garden: Drusera, its gift, the clearing, and Voluminous Bloom on its stone.
  defp garden(zone, guid, name) do
    g = Gardens.gardens()[name]
    {her_place, _} = g.drusera
    assert_open(zone, [g.meet])
    go(zone, guid, her_place)
    assert_open(zone, [g.clear])
    assert [_] = creatures_of(zone, @drusera, her_place, 3.0)
    assert eventually(fn -> g.line in said(zone) end, 3_000)
    await_power(zone, guid, g.gift)
    assert length(standing(zone, g.weeds)) == g.count
    go(zone, guid, g.middle)

    case name do
      :carmine -> clear_rocks(zone, guid)
      :saffron -> clear_swarms(zone, guid, g.middle)
      :teal -> burn_overgrowth(zone, guid)
    end

    assert_open(zone, [g.bloom], 8_000)
    assert step(zone, g.clear).count == g.count
    await_no_power(zone, guid, g.gift)
    await_power(zone, guid, Gardens.bloom_gift())

    # Beside the stone nothing grows.
    {x, y, z} = g.middle
    go(zone, guid, {x + 12.0, y - 1.0, z})
    assert press(zone, guid) == :cast
    Process.sleep(3_200)
    assert state(zone).gardens.blooming |> MapSet.member?(name) == false

    go(zone, guid, g.middle)
    assert press(zone, guid) == :cast
    assert eventually(fn -> step(zone, g.bloom).status == :succeeded end, 8_000)
    assert length(creatures_of(zone, g.crop, g.middle, 20.0)) == length(g.places)
  end

  # -- the walk ------------------------------------------------------------------------------------------

  for quest <- [9086, 9089] do
    test "quest #{quest}: every step from the chasm to the darkening skies, by the player's own actions" do
      quest = unquote(quest)
      [id] = characters(1)
      {zone, guid} = village(id, @follow, quest: quest)

      # She leads, and is nobody else's Drusera any more.
      assert [_] = standing(zone, @drusera)
      assert creatures_of(zone, 53_461, place(42_103), 20.0) == []
      assert eventually(fn -> 506_079 in said(zone) end, 4_000)
      follow_drusera(zone, guid)

      # Her display: three kinds of villagers and the Elder.
      assert_open(zone, [@witness])
      assert standing(zone, @elder) == []

      for {text, ms} <- [{506_148, 3_000}, {518_895, 10_000}, {508_705, 25_000}],
          do: assert(eventually(fn -> text in said(zone) end, ms))

      for c <- [@frizlet, @steamglider, @dawngrazer], do: assert(length(standing(zone, c)) == 3)
      assert eventually(fn -> 508_708 in said(zone) end, 12_000)
      assert [%{entity: %{position: elder}}] = standing(zone, @elder)
      assert distance(elder, @elder_place) < 0.5
      assert_open(zone, [@learn], 14_000)
      assert [%{entity: %{position: her}}] = standing(zone, @drusera)
      assert distance(her, @drusera_place) < 0.5

      # Guardians: two from shrubs, two from boulders.
      refute has_power?(zone, guid, Village.life_gift())
      talk(zone, guid, @drusera, @drusera_place)
      assert_open(zone, [@shrubs, @boulders])
      await_power(zone, guid, Village.life_gift())
      for c <- [@shrub, @boulder, @shrub, @boulder], do: create(zone, guid, c)
      assert_open(zone, [@ask], 6_000)
      for c <- [@leaf_guardian, @stone_guardian], do: assert(length(standing(zone, c)) == 2)
      for c <- [@shrub, @boulder], do: assert(length(standing(zone, c)) == 2)
      await_no_power(zone, guid, Village.life_gift())
      assert eventually(fn -> 6694 in messages(zone) end, 13_000)

      # They walk up to the plateau.
      assert eventually(
               fn ->
                 guardians = standing(zone, @leaf_guardian) ++ standing(zone, @stone_guardian)
                 Enum.all?(guardians, &(distance(&1.entity.position, @centre) < 18.0))
               end,
               30_000
             )

      # Three buildings, from the middle of the plateau.
      talk(zone, guid, @elder, @elder_place)
      assert_open(zone, [@learn_building])
      assert eventually(fn -> 511_309 in said(zone) end, 2_000)
      assert_open(zone, [@build], 13_000)
      await_power(zone, guid, Village.building_gift())
      assert [_] = standing(zone, @circle)
      assert length(standing(zone, @focal_point)) == 3
      go(zone, guid, @centre)

      for {{site, creature, n}, count} <-
            Enum.with_index(
              [{:south, @dawngrazer, 5}, {:northeast, @jabbit, 2}, {:northwest, @steamglider, 5}],
              1
            ) do
        assert walls(zone, site) == List.duplicate(false, 6)
        begin_building(zone, guid, site)
        # (the circle is not drawn while a player builds)
        assert standing(zone, @circle) == []
        build(zone, guid, site)
        assert walls(zone, site) == List.duplicate(true, 6)
        assert step(zone, @build).count == count
        assert length(standing(zone, @focal_point)) == 3 - count
        assert eventually(fn -> length(standing(zone, creature)) == n end, 8_000)
      end

      assert_open(zone, [@ask_again])
      assert standing(zone, @circle) == []
      assert eventually(fn -> 6695 in messages(zone) end, 3_000)
      talk(zone, guid, @elder, @elder_place)
      assert_open(zone, [@meet_carmine])
      assert eventually(fn -> 511_013 in said(zone) end, 8_000)
      assert eventually(fn -> creatures_of(zone, @drusera, @drusera_place, 3.0) == [] end, 6_000)

      # The gardens.
      garden(zone, guid, :carmine)
      garden(zone, guid, :saffron)
      garden(zone, guid, :teal)

      # Back in the square: the celebration, and what ends it.
      assert_open(zone, [@square])
      assert eventually(fn -> 6697 in messages(zone) end, 4_000)
      talk(zone, guid, @drusera_of_the_square, @drusera_place)
      assert_open(zone, [@celebrate])
      assert length(standing(zone, 59_713) ++ standing(zone, 59_714)) == 6
      assert eventually(fn -> standing(zone, 59_715) != [] end, 3_000)

      for text <- [511_586, 511_600, 511_608],
          do: assert(eventually(fn -> text in said(zone) end, 9_000))

      assert_open(zone, [@dark_skies], 12_000)
      assert eventually(fn -> 511_655 in said(zone) end, 3_000)

      # What comes next opens by itself, and the quest is not done by it.
      assert_open(zone, [2242], 10_000)
      assert event(zone).status == :active
      assert progress(id, quest) == [1, 1, 0]
      assert script_errors(zone) == []
    end
  end

  # -- the road ------------------------------------------------------------------------------------------

  test "Drusera waits for who falls behind, and is in the square before who runs ahead" do
    [a, b] = characters(2)
    {zone, slow} = village(a, @follow, at: place(41_310))
    [start | _] = legs = Village.road()
    at = fn place -> creatures_of(zone, @drusera, place, 2.0) != [] end

    # Nobody near her: she stays.
    assert at.(hd(start))
    collect_packets_for(4_000)
    assert at.(hd(start))

    # One leg with the player, who then stays where they are: she waits at its end.
    go(zone, slow, {-98.0, -874.4, 174.0})
    first_stop = legs |> Enum.at(1) |> List.last()
    assert eventually(fn -> state(zone).village.leg == 1 end, 2_000)
    assert eventually(fn -> at.(first_stop) end, 12_000)
    collect_packets_for(4_000)
    assert state(zone).village.leg == 1

    # Another runs straight to the plateau.
    fast = come_in(zone, b, at: @centre)
    assert_open(zone, [@witness])
    assert eventually(fn -> at.(@drusera_place) end, 2_000)
    assert [_] = standing(zone, @drusera)
    go(zone, fast, {-240.0, -878.24, 350.0})
    assert script_errors(zone) == []
  end

  test "the road and every place of the village lie on its ground, none of them where a player counts as falling" do
    legs = Village.road()
    points = List.flatten(legs)
    for p <- points, do: refute(Chasm.falling?(p))

    # (no step of it is steeper than the stairs)
    for {{_, ay, _} = a, {_, by, _} = b} <- Enum.zip(points, tl(points)) do
      assert abs(ay - by) <= distance(a, b) * 0.75, "#{inspect(a)} to #{inspect(b)}"
    end

    for {_, g} <- Gardens.gardens(), {x, _, z} = at <- g.places do
      {mx, _, mz} = g.middle
      refute Chasm.falling?(at)
      assert distance({x, 0.0, z}, {mx, 0.0, mz}) < g.radius
    end
  end

  # -- the guardians -------------------------------------------------------------------------------------

  test "each kind gives two guardians, a unit is taken once, and shrubs are left over" do
    [a, b] = characters(2)
    {zone, first} = village(a, @shrubs, at: @centre)
    second = come_in(zone, b, at: @centre)
    for g <- [first, second], do: await_power(zone, g, Village.life_gift())
    assert length(standing(zone, @shrub)) == 4
    assert length(standing(zone, @boulder)) == 4

    # Two members at one shrub: one guardian.
    [shrub | _] = standing(zone, @shrub)
    {x, y, z} = at = shrub.entity.position

    for g <- [first, second] do
      go(zone, g, {x + 6.0, y, z})
      assert press(zone, g, at) == :cast
    end

    assert eventually(fn -> step(zone, @shrubs).count == 1 end, 7_000)
    collect_packets_for(2_000)
    assert step(zone, @shrubs).count == 1

    # A second one, and a third cast that makes nothing.
    create(zone, first, @shrub)
    assert eventually(fn -> open(zone) == [@boulders] end, 6_000)
    create(zone, second, @shrub)
    collect_packets_for(2_500)
    assert length(standing(zone, @leaf_guardian)) == 2
    assert length(standing(zone, @shrub)) == 2
    assert step(zone, @boulders).count == 0
    assert script_errors(zone) == []
  end

  # -- the buildings -------------------------------------------------------------------------------------

  test "a building whose player is gone, or leaves the circle, sinks back and can be begun anew" do
    [a, b] = characters(2)
    {zone, first} = village(a, @build, at: @centre)
    second = come_in(zone, b, at: @centre)
    for g <- [first, second], do: await_power(zone, g, Village.building_gift())
    assert walls(zone, :south) == List.duplicate(false, 6)

    # The builder is gone in the middle of it.
    begin_building(zone, first, :south)
    assert eventually(fn -> Enum.any?(walls(zone, :south)) end, 6_000)
    {:ok, _} = Instance.leave(zone, first)
    assert eventually(fn -> walls(zone, :south) == List.duplicate(false, 6) end, 5_000)
    assert state(zone).village.sites == %{}
    assert step(zone, @build).count == 0
    assert eventually(fn -> standing(zone, @circle) != [] end, 2_000)

    # The second leaves the circle in the middle of theirs, and is told.
    begin_building(zone, second, :south)
    assert eventually(fn -> Enum.any?(walls(zone, :south)) end, 6_000)
    go(zone, second, {-243.0, -880.7, 395.0})
    assert eventually(fn -> 6729 in messages(zone) end, 3_000)
    assert walls(zone, :south) == List.duplicate(false, 6)
    assert step(zone, @build).count == 0

    # Back inside, and to the end.
    go(zone, second, @centre)
    Process.sleep(2_000)
    build(zone, second, :south)
    assert step(zone, @build).count == 1
    assert walls(zone, :south) == List.duplicate(true, 6)
    assert walls(zone, :northeast) == List.duplicate(false, 6)
    assert script_errors(zone) == []
  end

  test "two members build at two sites at once" do
    [a, b] = characters(2)
    {zone, first} = village(a, @build, at: @centre)
    second = come_in(zone, b, at: @centre)
    for g <- [first, second], do: await_power(zone, g, Village.building_gift())
    begin_building(zone, first, :south)
    begin_building(zone, second, :northwest)
    assert eventually(fn -> step(zone, @build).count == 2 end, 16_000)
    assert state(zone).village.built == MapSet.new([:south, :northwest])
    assert script_errors(zone) == []
  end

  # -- the gardens -----------------------------------------------------------------------------------------

  test "nothing harms what is to be cleared before its step, and its end gives no experience and no loot" do
    [id] = characters(1)
    {zone, guid} = village(id, @meet_carmine, at: @centre)

    for c <- [@rock, @swarm, @plant], unit = hd(standing(zone, c)) do
      damage(zone, unit.entity.guid, guid, 1_000_000)

      assert %{entity: %{guid: same}} =
               Enum.find(standing(zone, c), &(&1.entity.guid == unit.entity.guid))

      assert same == unit.entity.guid
      assert %{spawn_def: %{experience: false}, script_flags: %{no_loot: true}} = unit
    end

    # Rocks that end otherwise count as well, and no more than there are.
    skip_to(zone, @rocks)
    rocks = standing(zone, @rock)
    assert length(rocks) == 12

    harmable = fn ->
      damage(zone, hd(rocks).entity.guid, guid, 1_000_000)
      length(standing(zone, @rock)) < 12
    end

    assert eventually(harmable, 3_000)
    for r <- tl(rocks), do: damage(zone, r.entity.guid, guid, 1_000_000)
    assert_open(zone, [2236], 5_000)
    assert step(zone, @rocks).count == 12
    assert script_errors(zone) == []
  end

  test "the overgrowth burns round the player in flames only" do
    [a, b] = characters(2)
    {zone, first} = village(a, @overgrowth, at: @centre)
    {x, y, z} = Gardens.gardens()[:teal].middle
    second = come_in(zone, b, at: {x - 11.0, y - 1.0, z})
    for g <- [first, second], do: await_power(zone, g, 59_227)
    go(zone, first, {x + 11.0, y - 1.0, z})
    assert press(zone, first) == :cast

    assert eventually(fn -> step(zone, @overgrowth).count > 0 end, 6_000),
           "nothing burnt: #{inspect({where(zone, first), Enum.map(Instance.spell_state(zone, first).auras, & &1.spell4_id), state(zone).gardens})}"

    collect_packets_for(2_500)
    count = step(zone, @overgrowth).count
    assert count == 30 - length(standing(zone, @plant))

    # Those near the other, who has not cast, stand.
    near =
      for u <- standing(zone, @plant),
          distance(u.entity.position, where(zone, second)) < 5.0,
          do: u

    assert near != []
    assert script_errors(zone) == []
  end

  # -- dying, leaving, coming back, trailing behind ----------------------------------------------------------

  test "a death wakes in the square, or at the nearest garden the group has met Drusera in" do
    [id] = characters(1)
    zone = proxy_zone()
    come_in(zone, id)

    wakes = fn died ->
      done? = &(step(zone, &1).status == :succeeded)

      assert {:ok, %{position: at}, _name} =
               HoloCrypt.instance(%{world_id: @world, position: died}, done?)

      at
    end

    square = {-243.0, -878.24, 350.0}
    carmine = Gardens.gardens()[:carmine].middle
    saffron = Gardens.gardens()[:saffron].middle
    teal = Gardens.gardens()[:teal].middle

    skip_to(zone, @follow)

    for died <- [@centre, carmine, place(41_310)],
        do: assert(distance(wakes.(died), place(@far_side)) < 3.0)

    skip_to(zone, @witness)

    for died <- [@centre, carmine, teal, place(@far_side)],
        do: assert(distance(wakes.(died), square) < 1.0)

    skip_to(zone, @rocks)
    assert distance(wakes.(carmine), {-169.0, -881.25, 372.0}) < 1.0
    assert distance(wakes.(saffron), square) < 1.0

    skip_to(zone, @overgrowth)
    assert distance(wakes.(teal), {-246.0, -880.5, 270.0}) < 1.0
    assert distance(wakes.(saffron), {-311.0, -879.69, 369.0}) < 1.0
    assert distance(wakes.(@centre), square) < 1.0
    assert script_errors(zone) == []
  end

  test "who falls off the land round the village is put back in the square, and on the road at the far side" do
    [id] = characters(1)
    {zone, guid} = village(id, @follow)
    abyss = {-95.0, -960.0, 415.0}
    go(zone, guid, abyss)
    assert eventually(fn -> distance(where(zone, guid), place(@far_side)) < 1.0 end, 3_000)
    skip_to(zone, @witness)
    go(zone, guid, abyss)

    assert eventually(
             fn -> distance(where(zone, guid), {-243.0, -878.24, 350.0}) < 1.0 end,
             3_000
           )

    assert script_errors(zone) == []
  end

  test "a relog, and a return into a later step, find the power, the Elder and Drusera there" do
    [a, b] = characters(2)
    {zone, first} = village(a, @shrubs, at: @centre)
    # (a companion, so that the run goes on)
    come_in(zone, b, at: @centre)
    await_power(zone, first, Village.life_gift())

    {:ok, _} = Instance.leave(zone, first)
    first = come_in(zone, a, at: @centre)
    await_power(zone, first, Village.life_gift())

    # Gone while the other goes on to the second garden.
    {:ok, _} = Instance.leave(zone, first)
    skip_to(zone, 2238)
    first = come_in(zone, a, at: @centre)
    await_power(zone, first, 58_895)
    refute has_power?(zone, first, Village.life_gift())
    {her_place, _} = Gardens.gardens()[:saffron].drusera
    assert eventually(fn -> creatures_of(zone, @drusera, her_place, 3.0) != [] end, 4_000)
    assert [_] = standing(zone, @elder)

    # Everybody out in the middle of the last garden, and in again: the event is where it was.
    skip_to(zone, @overgrowth)
    for id <- [a, b], do: {:ok, _} = Instance.leave(zone, player_guid(id))
    first = come_in(zone, a, at: @centre)
    assert_open(zone, [@overgrowth])
    await_power(zone, first, 59_227)
    assert script_errors(zone) == []
  end

  test "a member who is still at the chasm has its power, while the first has the village's" do
    [a, b] = characters(2)
    {zone, first} = village(a, @build, at: @centre)
    late = come_in(zone, b, at: {17.0, -915.6, 172.0})
    await_power(zone, first, Village.building_gift())
    await_power(zone, late, Chasm.gift())
    refute has_power?(zone, late, Village.building_gift())
    go(zone, late, @centre)
    await_power(zone, late, Village.building_gift())
    await_no_power(zone, late, Chasm.gift())
    assert step(zone, @cross).status == :succeeded
    assert script_errors(zone) == []
  end

  test "near a garden she waits in, a player meets her; the Teal Garden is met from its other side as well" do
    [id] = characters(1)
    {zone, guid} = village(id, @meet_teal, at: @centre)
    collect_packets_for(2_000)
    assert_open(zone, [@meet_teal])
    {x, y, z} = Gardens.gardens()[:teal].middle
    go(zone, guid, {x, y - 1.0, z - 18.0})
    assert_open(zone, [@overgrowth])
    {her_place, _} = Gardens.gardens()[:teal].drusera
    assert eventually(fn -> creatures_of(zone, @drusera, her_place, 3.0) != [] end, 4_000)
    assert script_errors(zone) == []
  end
end
