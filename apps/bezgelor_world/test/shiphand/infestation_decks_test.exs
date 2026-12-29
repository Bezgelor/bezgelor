defmodule BezgelorWorld.Shiphand.InfestationDecksTest do
  @moduledoc """
  A Lumbering Parasite of Infestation's Cargo Bay that fights a player on another deck takes the stairs, down and home
  again: hit from the bay's floor, the one on the walkway came straight down through the walkway and hung over the bay
  (a player's recording, and the client). So does the cargo patrol, which also walks up and down them: between its two
  ends it went up to 3.9 m under the walkway's floor and 2.9 m over the foot of the stairs (the client).

  The floors are the client's collision, read with tools/terrain/extract_floors.py; the numbers stand here so that the
  test needs no client files.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorCore.AI
  alias BezgelorWorld.Scripts.{Infestation, InfestationMedicine, InfestationShip}
  alias BezgelorWorld.Zone.CreatureCombat

  @parasite 22_669
  @player 10
  @walkway -497.25
  @landing -510.25
  @bay -512.9
  # It is a big one: beside its target it still stands some 8 m from it, centre to centre.
  @beside 9.0

  # The floors under a point: the walkway's deck round its opening over the bay, two flights of stairs (half a metre down
  # for each metre west), the landing at their foot and the ramp from there down to the bay.
  defp floors({x, _, z}) do
    flight? = (z >= 106 and z <= 121) or (z >= 157 and z <= 172)

    cond do
      z < 86 -> [dock(z), medical_bay(x, z)]
      x >= -62 -> [dock(z), behind_the_door(x, z)]
      x <= -113 -> [@landing]
      flight? and x <= -87 -> [@walkway - 0.5 * (-87 - x)]
      flight? or x >= -76 -> [@walkway, @bay]
      x >= -102 -> [@bay]
      x >= -112 -> [-510.12 - (x + 112) * 0.276]
      true -> [-510.2]
    end
  end

  # The dock, and north of it five metres of stairs down to the Blue Sparrow, whose deck lies over the Medical Bay.
  defp dock(z), do: @walkway - min(max((98 - z) * 0.54, 0.0), 2.8)

  # East of the bay's door: a hall two steps down, and a corridor that falls to the Medical Bay in the north.
  defp behind_the_door(x, z) do
    cond do
      z < 118 -> max(-515.45 - (118 - z) * 0.275, -522.65)
      x >= -37 -> -515.45
      x >= -45 -> -514.15 - (x + 45) * 0.1625
      x >= -57 -> -514.15
      true -> @bay - (x + 62) * 0.25
    end
  end

  # The Medical Bay: a slope runs across its corner down to its lower half, and a ledge parts the two north of that.
  defp medical_bay(x, z) do
    cond do
      z > 53 and x > -51 -> -522.65
      z > 53 or x < -54 -> -525.6
      true -> -522.65 + min(max((x + z - 6.5) * 0.236, -2.95), 0.0)
    end
  end

  defp off_floor({_, y, _} = at), do: at |> floors() |> Enum.map(&abs(&1 - y)) |> Enum.min()

  # The parasites as the script puts them there: the walkway's, the one on the stairs, the bay's.
  @cargo_bay [{-65.16, -497.23, 113.12}, {-106.51, -507.24, 116.61}, {-84.36, -512.91, 139.16}]
  # The Medical Bay's, the dock's, the Blue Sparrow's.
  @elsewhere [{-34.29, -522.66, 74.92}, {0.35, -497.18, 113.74}, {-7.62, -500.0, 84.35}]

  defp parasites(places \\ @cargo_bay) do
    zone = parasite_zone()

    for at <- places do
      [c] = creatures_of(zone, @parasite, at, 3.0)
      # (what its encounter sets at every reset, so from its second fight on)
      Map.put(c, :leash_range, 40.0)
    end
  end

  defp parasite_zone do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Infestation, nil},
          {:map, :all, InfestationShip, nil},
          {:public_event, [95], Infestation.Event, nil},
          {:spell, [29_487], InfestationMedicine, nil}
        ]
      )

    enter_sturdy(zone, connection(), position: wl(49_654), id: 7_731)
    trigger(zone, "InfestationShip", :on_timer, [:parasites, nil])
    assert eventually(fn -> count_of(zone, @parasite) == 6 end, 3_000)
    trigger(zone, "InfestationShip", :on_timer, [:parasites_walk, nil])
    zone
  end

  defp player(position),
    do: %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 50,
      connection: nil,
      unseen: MapSet.new(),
      world_id: 1232
    }

  # The cargo patrol's three, on their way: two Scuttling Shredders and a Lashing Horror.
  defp cargo_patrol do
    zone =
      start_zone(scripts: [{:map, :all, Infestation, nil}, {:map, :all, InfestationShip, nil}])

    enter_sturdy(zone, connection(), position: wl(49_654), id: 7_732)

    walking = fn ->
      for id <- [36_505, 36_506],
          c <- creatures_of(zone, id, {-70.8, -497.24, 166.03}, 4.0),
          c.ai.state == :patrol,
          do: c
    end

    assert eventually(fn -> length(walking.()) == 3 end, 3_000)
    walking.()
  end

  # The seven that stand on the landing, from the mission's own data: four Scuttling Shredders, and two with a Lashing Horror.
  defp landing_groups(difficulty) do
    zone =
      start_zone(
        world_id: 1232,
        instance_id: 892_000 + System.unique_integer([:positive]),
        instance: %{kind: :expedition, owner: {:solo, 1}, difficulty: difficulty},
        scripts: [{:map, :all, Infestation, nil}, {:map, :all, InfestationShip, nil}]
      )

    [shredder, horror] = if difficulty == 1, do: [69_020, 69_021], else: [36_505, 36_506]

    groups =
      creatures_of(zone, shredder, {-126.5, -510.21, 137.88}, 3.0) ++
        creatures_of(zone, shredder, {-132.34, -510.26, 106.77}, 3.0) ++
        creatures_of(zone, horror, {-132.34, -510.26, 106.77}, 3.0)

    assert length(groups) == 7
    groups
  end

  # A Lashing Horror and a Scuttling Shredder of the three that come out of a shiphand healed at `at`.
  defp out_of_shiphand(zone, at) do
    trigger(zone, "InfestationShip", :on_timer, [{:burst, 0}, %{at: at}])
    near = fn id -> creatures_of(zone, id, at, 3.0) end
    assert eventually(fn -> near.(36_506) != [] and near.(36_505) != [] end, 3_000)
    [hd(near.(36_506)), hd(near.(36_505))]
  end

  # The Lashing Horror out of the Cargo Dock's vent, which opens for a player who passes it.
  defp dock_horror(zone, player) do
    trigger(zone, "InfestationShip", :on_public_event_objective, [95, 228, :succeeded, 3])
    move(zone, player, {-4.0, -497.25, 130.0})
    vent = {-9.07, -497.34, 131.9}
    assert eventually(fn -> creatures_of(zone, 36_506, vent, 8.0) != [] end, 5_000)
    hd(creatures_of(zone, 36_506, vent, 8.0))
  end

  # The nine beside the Blue Sparrow's vents, which come in when the vents open.
  defp vent_groups do
    zone =
      start_zone(scripts: [{:map, :all, Infestation, nil}, {:map, :all, InfestationShip, nil}])

    enter_sturdy(zone, connection(), position: wl(49_654), id: 7_735)
    trigger(zone, "InfestationShip", :on_public_event_objective, [95, 228, :active, 0])

    nine = fn ->
      for at <- [{-5.17, -498.87, 30.57}, {10.58, -498.92, 67.77}, {-11.09, -498.92, 78.27}],
          id <- [36_505, 36_506],
          c <- creatures_of(zone, id, at, 3.0),
          do: c
    end

    assert eventually(fn -> length(nine.()) == 9 end, 3_000)
    nine.()
  end

  # It stands at `from`, in no fight yet.
  defp fresh(c, from) do
    entity = %{c.entity | position: from}
    ai = AI.new(from, wander_enabled: false)
    c |> Map.delete(:move) |> Map.merge(%{ai: ai, entity: entity, spawn_position: from})
  end

  # Where a patrol is on the leg it is on, every 100 ms.
  defp leg(ai) do
    for ms <- 0..ai.movement_duration//100,
        do: AI.current_position(ai, ai.movement_start_time + min(ms, ai.movement_duration - 1))
  end

  # A creature hit at `from` by a player who stands at `at`, for `seconds`; every 50 ms where it is.
  defp fight(c, from, at, seconds) do
    c = %{c | entity: %{c.entity | position: from}}
    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat(from)
    run(c, fn _ -> %{@player => player(at)} end, 1_000_000, seconds)
  end

  defp run(c, players, start, seconds) do
    Enum.map_reduce(0..(seconds * 20), c, fn n, c ->
      now = start + n * 50
      c = if rem(n, 5) == 0, do: c |> CreatureCombat.tick(players.(n), now) |> elem(0), else: c
      {CreatureCombat.current_position(c, now), c}
    end)
  end

  defp assert_on_the_floor(positions, what) do
    {off, at} = positions |> Enum.map(&{off_floor(&1), &1}) |> Enum.max()
    assert off <= 0.6, "#{what}: #{Float.round(off, 1)} m off every floor at #{inspect(at)}"
  end

  # Between the Blue Sparrow and the dock it is on the stairs or in their gate, four metres wide, and it goes into the
  # cockpit by the door, not through the wall beside.
  defp assert_by_the_doors(positions, what) do
    for {x, y, z} = at <- positions, y > -505, (z > 93.5 and z < 103) or (z > 19 and z < 22.5) do
      assert abs(x) < 2.5, "#{what}: at #{inspect(at)} it is in the wall"
    end
  end

  defp away({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "hit from the bay's floor, the walkway's parasite comes down the stairs to the player" do
    [walkway | _] = parasites()

    for from <- [
          {-65.3, -497.23, 115.0},
          {-66.8, -497.22, 140.0},
          {-67.8, -497.2, 154.5},
          {-68.5, -497.2, 165.3}
        ],
        at <- [{-82.0, -512.9, 140.5}, {-95.0, -512.8, 127.0}] do
      {positions, c} = fight(walkway, from, at, 25)
      assert_on_the_floor(positions, "from #{inspect(from)} to #{inspect(at)}")

      assert away(List.last(positions), at) < @beside,
             "it stands #{inspect(List.last(positions))}, the player at #{inspect(at)}"

      assert c.ai.state == :combat
    end
  end

  test "it goes home the same way when the player has gone" do
    [walkway | _] = parasites()
    {from, at} = {{-67.8, -497.2, 154.5}, {-82.0, -512.9, 140.5}}
    {_, c} = fight(walkway, from, at, 25)
    assert away(CreatureCombat.current_position(c, 1_025_000), at) < @beside

    {positions, c} = run(c, fn _ -> %{} end, 1_100_000, 25)
    assert_on_the_floor(positions, "going home")
    assert away(List.last(positions), from) < 0.1
    assert c.ai.state == :idle
  end

  test "a player who leaves the bay by its door is followed through it, and one on the dock through its gate" do
    [walkway, _, bay] = parasites()

    # (the door and the gate are six metres wide)
    for {c, from, at, x} <- [
          {bay, {-84.36, -512.91, 139.16}, {-33.0, -515.45, 139.0}, -73.0},
          {bay, {-84.0, -512.9, 150.0}, {-40.0, -515.0, 137.0}, -73.0},
          {bay, {-70.0, -512.9, 139.0}, {-34.0, -522.0, 94.0}, -45.0},
          {walkway, {-65.3, -497.23, 115.0}, {-25.0, -497.25, 130.0}, -55.0}
        ] do
      what = "from #{inspect(from)} to #{inspect(at)}"
      {positions, _} = fight(c, from, at, 25)
      assert_on_the_floor(positions, what)

      assert away(List.last(positions), at) < @beside,
             "#{what}: it stands #{inspect(List.last(positions))}"

      {_, _, z} = Enum.find(positions, fn {px, _, _} -> px >= x end)
      assert z > 135.5 and z < 142.5, "#{what}: at #{x} it is at #{z}, in the wall"
    end
  end

  test "the parasites on the stairs and in the bay take the stairs up to a player on the walkway" do
    [_, stairs, bay] = parasites()
    at = {-70.0, -497.25, 140.0}

    for {c, from} <- [{stairs, {-106.51, -507.0, 116.61}}, {bay, {-84.36, -512.91, 139.16}}] do
      {positions, _} = fight(c, from, at, 25)
      assert_on_the_floor(positions, "from #{inspect(from)}")

      assert away(List.last(positions), at) < @beside,
             "it stands #{inspect(List.last(positions))}"
    end
  end

  test "a player who is on the other flight of stairs is reached over the floors, not over the opening between them" do
    [walkway | _] = parasites()
    from = {-67.8, -497.2, 154.5}

    c = %{
      walkway
      | ai: AI.new(from, wander_enabled: false),
        entity: %{walkway.entity | position: from}
    }

    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat(from)
    # (at the south flight's middle for ten seconds, then at the north one's)
    at = fn n -> if n < 200, do: {-100.0, -503.75, 164.5}, else: {-94.0, -500.75, 116.0} end

    {positions, _} = run(c, fn n -> %{@player => player(at.(n))} end, 1_000_000, 35)
    assert_on_the_floor(positions, "from flight to flight")
    assert away(Enum.at(positions, 199), at.(0)) < @beside
    assert away(List.last(positions), at.(700)) < @beside
  end

  test "the way to a player who stands still is planned once" do
    [walkway | _] = parasites()
    {from, at} = {{-67.8, -497.2, 154.5}, {-82.0, -512.9, 140.5}}

    c = %{
      walkway
      | ai: AI.new(from, wander_enabled: false),
        entity: %{walkway.entity | position: from}
    }

    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat(from)

    {moves, _} =
      Enum.map_reduce(0..40, c, fn n, c ->
        {c, _} = CreatureCombat.tick(c, %{@player => player(at)}, 1_000_000 + n * 250)
        {Map.get(c, :move), c}
      end)

    assert [%{points: [_, _, _ | _]}] = moves |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end

  test "the cargo patrol walks down the stairs to the landing and up again" do
    for c <- cargo_patrol() do
      positions = leg(c.ai)
      assert_on_the_floor(positions, "the patrol's #{c.entity.creature_id}")

      assert Enum.any?(positions, fn {x, y, _} -> x < -123.0 and y < -510.0 end),
             "it never gets to the landing"

      assert away(List.last(positions), hd(positions)) < 1.0
    end
  end

  test "hit from another deck, one of the patrol takes the stairs to the player, home, and on along its way" do
    [c | _] = cargo_patrol()
    walkway = {-72.0, -497.24, 165.0}
    stairs = {-100.0, -503.75, 164.0}
    landing = {-120.0, -510.25, 163.5}

    for {from, at} <- [
          {walkway, {-92.0, -512.9, 142.0}},
          {walkway, {-120.0, -510.25, 135.0}},
          {stairs, {-92.0, -512.9, 142.0}},
          {landing, {-66.0, -497.25, 150.0}},
          {landing, {-94.0, -500.75, 118.0}}
        ] do
      what = "from #{inspect(from)} to #{inspect(at)}"
      {positions, fighting} = fight(Map.put(c, :leash_range, 40.0), from, at, 25)
      assert_on_the_floor(positions, what)

      assert away(List.last(positions), at) < @beside,
             "#{what}: it stands #{inspect(List.last(positions))}"

      {positions, home} = run(fighting, fn _ -> %{} end, 1_100_000, 25)
      assert_on_the_floor(positions, "home, #{what}")
      assert away(List.last(positions), from) < 0.1

      {:start_patrol, ai} = AI.tick(home.ai, %{position: home.entity.position})
      assert_on_the_floor(leg(ai), "on along its way, #{what}")
    end
  end

  test "the groups on the landing take the floors to a player on another deck, and home" do
    # (on the two flights of stairs, in the bay, and gone up the stairs to the walkway)
    players = [
      {-100.0, -503.75, 164.0},
      {-104.0, -505.75, 118.4},
      {-98.0, -512.9, 150.0},
      {-70.0, -497.25, 140.0}
    ]

    for difficulty <- [0, 1], c <- landing_groups(difficulty), at <- players do
      from = c.entity.position
      what = "#{c.entity.creature_id} from #{inspect(from)} to #{inspect(at)}"
      {positions, fighting} = fight(c, from, at, 25)
      assert_on_the_floor(positions, what)

      # (it gives up 40 m from its place)
      if away(from, at) <= 35.0 do
        assert away(List.last(positions), at) < @beside,
               "#{what}: it stands #{inspect(List.last(positions))}"
      end

      {positions, home} = run(fighting, fn _ -> %{} end, 1_100_000, 25)
      assert_on_the_floor(positions, "home, #{what}")
      assert away(List.last(positions), from) < 0.1
      assert home.ai.state == :idle
    end
  end

  test "what comes out of a healed shiphand or the dock's vent runs over the floors, and home" do
    zone =
      start_zone(scripts: [{:map, :all, Infestation, nil}, {:map, :all, InfestationShip, nil}])

    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_733)

    # (the five shiphands' places, on their floors)
    shiphands = %{
      corridor: {-33.0, -515.45, 139.0},
      bay: {-100.0, -512.9, 147.0},
      hall: {-53.0, -514.15, 142.0},
      walkway: {-71.0, -497.25, 114.0},
      dock: {3.0, -497.25, 111.0}
    }

    players = %{
      sparrow: {0.0, -500.05, 75.0},
      dock: {4.0, -497.25, 125.0},
      walkway: {-67.0, -497.25, 140.0},
      bay: {-93.0, -512.9, 132.0},
      corridor: {-33.0, -515.45, 125.0},
      medbay: {-34.0, -522.1, 94.0}
    }

    fights =
      for {place, from} <- shiphands, c <- out_of_shiphand(zone, from), do: {place, from, c}

    vent = {:vent, {-9.07, -497.25, 131.9}, dock_horror(zone, player)}

    # (who is reached on another deck: the horror of the vent gives up at 40 m, the others at 60 m)
    reached = [
      corridor: :bay,
      corridor: :medbay,
      bay: :walkway,
      hall: :bay,
      hall: :medbay,
      walkway: :bay,
      walkway: :corridor,
      dock: :sparrow
    ]

    for {place, from, c} <- [vent | fights], {deck, at} <- players do
      what = "#{c.entity.creature_id} from the #{place} to a player: #{deck}"
      {positions, fighting} = fight(fresh(c, from), from, at, 25)
      assert_on_the_floor(positions, what)

      if {place, deck} in reached do
        assert away(List.last(positions), at) < @beside,
               "#{what}: it stands #{inspect(List.last(positions))}"
      end

      {positions, _} = run(fighting, fn _ -> %{} end, 1_100_000, 25)
      assert_on_the_floor(positions, "home, #{what}")
      assert away(List.last(positions), from) < 0.1
    end
  end

  test "the parasites of the Medical Bay, the dock and the Blue Sparrow run over the floors, and home" do
    [medical_bay, dock, sparrow] = parasites(@elsewhere)

    players = %{
      sparrow: {8.0, -500.05, 78.0},
      cockpit: {0.0, -499.88, 12.0},
      dock: {8.0, -497.25, 108.0},
      corridor: {-33.0, -515.45, 125.0},
      medbay: {-20.0, -522.65, 60.0},
      medbay_low: {-54.0, -525.6, 47.0},
      medbay_west: {-58.0, -525.6, 62.0}
    }

    fights = [
      {dock, {0.35, -497.25, 113.74}, [:sparrow, :dock]},
      {dock, {-0.64, -500.05, 88.87}, [:sparrow, :dock]},
      {sparrow, {9.47, -500.05, 83.53}, [:sparrow, :dock]},
      {medical_bay, {-34.29, -522.65, 74.92}, [:medbay, :medbay_low, :medbay_west]}
    ]

    for {c, from, reached} <- fights, {deck, at} <- players do
      chase_and_home(c, from, at, "from #{inspect(from)} to a player: #{deck}", deck in reached)
    end
  end

  test "the dock's parasite walks down the stairs to the Blue Sparrow and up again" do
    zone = parasite_zone()
    [_, at, _] = @elsewhere

    walking = fn ->
      for c <- creatures_of(zone, @parasite, at, 3.0), c.ai.state == :patrol, do: c
    end

    assert eventually(fn -> walking.() != [] end, 3_000)

    [c] = walking.()
    positions = leg(c.ai)
    assert_on_the_floor(positions, "the patrol")
    assert_by_the_doors(positions, "the patrol")
    assert Enum.any?(positions, fn {_, y, z} -> y < -499.9 and z < 90 end), "it never gets down"
  end

  test "the groups beside the Blue Sparrow's vents run over the floors, and home" do
    for c <- vent_groups(),
        {x, _, z} = c.entity.position,
        # (they come in on the vent's rim, a metre up; from the deck here, so that all of the way is held to the floor)
        from = {x, -500.05, z},
        {deck, at, reach} <- [
          {:dock, {8.0, -497.25, 108.0}, 40.0},
          {:dock, {-4.0, -497.25, 106.0}, 40.0},
          {:cockpit, {0.0, -499.88, 12.0}, 40.0},
          {:sparrow, {0.0, -500.05, 55.0}, 45.0},
          {:medbay, {-20.0, -522.65, 60.0}, 0.0}
        ] do
      what = "#{c.entity.creature_id} from #{inspect(from)} to a player: #{deck}"
      chase_and_home(c, from, at, what, away(from, at) < reach - 3.0)
    end
  end

  # A fight with a player who stands at `at`, whom it reaches if it is to, and the way home.
  defp chase_and_home(c, from, at, what, reached?) do
    {positions, fighting} = fight(fresh(c, from), from, at, 25)
    assert_on_the_floor(positions, what)
    assert_by_the_doors(positions, what)

    if reached? do
      assert away(List.last(positions), at) < @beside,
             "#{what}: it stands #{inspect(List.last(positions))}"
    end

    {positions, _} = run(fighting, fn _ -> %{} end, 1_100_000, 25)
    assert_on_the_floor(positions, "home, #{what}")
    assert_by_the_doors(positions, "home, #{what}")
    assert away(List.last(positions), from) < 0.1, "home, #{what}"
  end

  test "a player on its own deck is chased in the straight line" do
    [walkway | _] = parasites()
    {positions, c} = fight(walkway, {-66.8, -497.2, 160.0}, {-66.0, -497.2, 125.0}, 10)
    assert Enum.all?(positions, fn {x, _, _} -> x > -67.0 end)
    refute Map.has_key?(Map.get(c, :move) || %{}, :points)
  end
end
