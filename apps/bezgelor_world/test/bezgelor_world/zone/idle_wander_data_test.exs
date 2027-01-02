defmodule BezgelorWorld.Zone.IdleWanderDataTest do
  @moduledoc """
  The creatures that wander while idle and their walks (`idle_wander.json`, `tools/idle_wander`, #1291): nobody a
  player talks to, a guard, soldier or miner only by our choice, nobody held or in a staged fight, nothing scripted or in an instance,
  and only walks that stay in the creature's circle, lead home and keep clear of who stands there; those of creatures
  that start fights keep away from the people players come to.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{IdleWander, Names, Store}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{DesignedSpawns, Faction, HoloCrypt}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest.{ObjectiveRules, PrimalLifeEnergy}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Creatures, CreatureWander, Hazards, PassThrough, Sparring}

  @moduletag timeout: 300_000
  # The starting zones: small enough to load whole.
  @small [426, 870, 990, 1387]
  # The least distance of a creature that starts fights from the people players come to (designed-values.md).
  @service 15.0
  # Units nearer to each other than this share a place; a unit so much higher is on another floor.
  @apart 0.6
  @storey 3.0
  # Who guards, by name: it paces at its post, whatever its rank.
  @watch ~r/\b(guards?|guardsman|soldiers?|troopers?|security\w*)\b/i
  # Plain creatures for a group, picked by hand (`GROUPS` in tools/idle_wander/choose.py).
  @groups [
    "Corrupted Keeper",
    "Corrupted Thought-Blaster",
    "Dreadsiege Keeper",
    "Dreadsiege Tormentor",
    "Fetid Glider",
    "Gusthollow Butcher",
    "Gusthollow Rustler",
    "Mawborn Crawler",
    "Plushpeak Blademaster",
    "Plushpeak Sentinel",
    "Plushpeak Skymaiden",
    "Plushpeak Striker",
    "Plushpeak Windwarden"
  ]
  # Creature2DisplayInfo of units nobody sees.
  @invisible 21_780
  # Who is held, kept or hurt, by its name or its row's description.
  @held ~r/\b(corpse|captured|captive|prisoner|companion|broken|tamed|caged|chained|leashed|disabled|sleeping|dead|wounded|kneeling|praying|corralled|stolen|trained|vignettes?|cower)\b/i

  defp units,
    do: for({world, units} <- IdleWander.all(), {key, entry} <- units, do: {world, key, entry})

  defp ids, do: units() |> Enum.map(fn {_world, {id, _, _, _}, _entry} -> id end) |> Enum.uniq()

  # The station a new character may start at: an instance too.
  @station 3460

  test "thousands of creatures walk, in the open world and the starting station only" do
    assert length(units()) > 6_000

    for world <- Map.keys(IdleWander.all()),
        do: assert(world == @station or not Rules.instanced?(world), "world #{world}")
  end

  # What walks by our choice: how often it is home, and whether it paces at a post.
  @ours %{
    "our choice: animal" => {0.12, false},
    "our choice: part" => {0.12, false},
    "our choice: post" => {0.5, true},
    "our choice: critter" => {0.12, false},
    "our choice: flyer" => {0.12, false},
    "our choice: named" => {0.5, false},
    "our choice: close" => {0.12, false},
    "our choice: restless" => {0.12, false}
  }

  test "who walks by our choice is a plain creature or a guard" do
    ours = for {_world, {id, _, _, _}, entry} <- units(), entry.evidence == :ours, do: {id, entry}
    assert ours |> Enum.map(fn {_id, entry} -> entry.kind end) |> Enum.uniq() |> length() ==
             map_size(@ours)

    for {id, entry} <- ours do
      assert {entry.home, entry.post} == @ours[entry.kind], "#{id}: #{entry.kind}"

      assert {:ok, row} = Store.get_creature_full(id)
      difficulty = row[:creature2DifficultyId]
      name = Names.text(row[:localizedTextIdName]) || ""

      assert difficulty in 0..5 or name =~ @watch or name in @groups,
             "#{id} #{name}: difficulty #{inspect(difficulty)}"

      # The client marks a group's boss with "[BAM]" in its row.
      refute row.description =~ "[BAM]", "#{id}: #{row.description}"
    end
  end

  # The Everstar Flitterfly: its script catches it where it is, not where it was captured.
  @flitterfly 28_977
  # The Suspicious Bush, for the same reason (`BezgelorWorld.Scripts.SuspiciousBushes`): it walks in retail recordings, with the
  # animation of its own.
  @bush 31_054

  test "the small animals players catch move, and only the flitterflies fly" do
    count = units() |> Enum.frequencies_by(fn {_world, {id, _, _, _}, _entry} -> id end)
    # Outbreak Squirg, Lively Jabbit, Jacked Jabbit, Celestial Vind.
    for id <- [@flitterfly, 24_066, 65_448, 46_459, 43_264],
        do: assert(Map.get(count, id, 0) > 0, "#{id}")

    for {_world, {id, _, _, _}, entry} <- units(),
        do: assert(entry.fly == (id == @flitterfly), "#{id}")

    # Those who wait for help stay: frozen, singed, hypnotized.
    for id <- [19_950, 22_764, 30_654, 30_664, 30_666, 33_885, 31_562],
        do: refute(Map.has_key?(count, id), "#{id}")
  end

  # Hypnotized, caught in a cyclone, famished, a pack's food, plants and props: they have a speed by their look and stand.
  @look_stands [31_561, 31_562, 30_808, 59_261, 27_490, 27_491, 45_344, 52_367, 30_057]

  test "only the Suspicious Bushes are hardly ever at rest" do
    bushes = for {51, {@bush, _, _, _}, entry} <- units(), do: entry
    assert length(bushes) == 19
    assert Enum.all?(bushes, &(&1.radius == 5.0 and &1.speed == 3.0))
    for {_world, {id, _, _, _}, entry} <- units(), do: assert(entry.restless == (id == @bush), "#{id}")
  end

  test "every walker has a speed, by its model or, where its row names none, by its look" do
    for {_world, {id, _, _, _}, entry} <- units(), not entry.fly, uniq: true do
      {:ok, %{model_info_id: model}} = Store.get(:creatures, id)

      if model > 0 do
        assert {entry.speed, Store.get_model_walk_speed(model) > 0} == {nil, true}, "#{id}"
      else
        assert is_float(entry.speed), "#{id}"
      end
    end

    walk = MapSet.new(ids())
    for id <- @look_stands, do: refute(id in walk, "#{id}")

    # The file names a speed only for creatures that walk.
    file = Application.app_dir(:bezgelor_data, "priv/data/idle_wander.json")
    %{"speeds" => speeds} = file |> File.read!() |> Jason.decode!()
    assert map_size(speeds) > 0

    for {id, speed} <- speeds do
      assert String.to_integer(id) in walk, id
      assert speed >= 1.0 and speed <= 4.0, "#{id}: #{speed}"
    end
  end

  test "none gives or takes a quest, sells, is a hazard or is a script's" do
    scripted = Registry.ids(:creature)

    for id <- ids() do
      {:ok, row} = Store.get_creature_full(id)

      for i <- 0..24, kind <- ["questIdGiven", "questIdReceive"] do
        column = :"#{kind}#{String.pad_leading(Integer.to_string(i), 2, "0")}"
        assert (row[column] || 0) == 0, "#{id} #{column}"
      end

      assert (row[:prerequisiteIdVisibility] || 0) == 0, "#{id} is a quest scene's"
      refute Vendor.offered?(id), "#{id} is a vendor"
      refute id not in [@flitterfly, @bush] and MapSet.member?(scripted, id), "#{id} is a script's"
      refute Map.has_key?(Hazards.all(), id), "#{id} is a hazard"
      assert BezgelorData.RestCycles.get(id) == nil, "#{id} has a rest cycle"
    end
  end

  test "a guard, a soldier or a miner walks by our choice only, and a guard paces round a post" do
    for {_world, {id, _, _, _}, entry} <- units(),
        {:ok, %{localizedTextIdName: text}} <- [Store.get_creature_full(id)],
        name = Names.text(text) || "" do
      if name =~ ~r/\b(Guard|Soldier|Trooper|Sentry|Miner|Lookout)\b/,
        do: assert(entry.evidence == :ours, "#{id} #{name}")

      if entry.post, do: assert(entry.radius == 5.5, "#{id} #{name}")
      # (one off duty strolls)
      if entry.evidence == :ours and name =~ @watch and not (name =~ ~r/^Off-Duty /),
        do: assert(entry.post, "#{id} #{name}")
    end
  end

  test "no two guards at one place leave it both" do
    posts =
      for {world, {_id, x, y, z}, %{post: true}} <- units(),
          do: {{world, floor(x / 8), floor(z / 8)}, {x, y, z}}

    at = Enum.group_by(posts, &elem(&1, 0), &elem(&1, 1))

    for {{world, i, j}, one} <- posts, di <- -1..1, dj <- -1..1 do
      for other <- Map.get(at, {world, i + di, j + dj}, []), other != one do
        # (in space: one on a tower and one at its foot are two places)
        assert distance(one, other) > 7.0, "world #{world}: #{inspect(one)} and #{inspect(other)}"
      end
    end
  end

  test "nobody walks who plays an animation of its own there, by our choice" do
    for {_world, {id, _, _, _}, %{evidence: :ours}} <- units(),
        id != @bush,
        {:ok, row} <- [Store.get_creature_full(id)],
        i <- 0..4,
        do: assert((row[:"modelSequenceIdAnimationPriority0#{i}"] || 0) == 0, "#{id}")
  end

  test "none is held, kept or hurt" do
    for id <- ids(), do: refute(held?(id), "#{id}")

    # Loyal Companion, Captured Rockside Digger, two broken probes.
    for id <- [71_167, 51_736, 37_648, 37_649], do: refute(id in ids(), "#{id}")
  end

  defp held?(id) do
    case Store.get_creature_full(id) do
      {:ok, row} ->
        text = "#{Names.text(row[:localizedTextIdName])} #{row[:description]}"
        String.replace(text, "_", " ") =~ @held

      _ ->
        false
    end
  end

  test "none is a unit whose quest step is done by coming near: the zone knows only its spawn place" do
    for id <- ids() do
      assert PassThrough.touch_trigger(id) == nil, "#{id}"
      assert ObjectiveRules.stand_in_step(id) == nil, "#{id}"
      refute ObjectiveRules.pass_through_unit?(id), "#{id}"
      refute ObjectiveRules.approach_unit?(id), "#{id}"
      refute ObjectiveRules.touch_collectable?(id), "#{id}"
      refute PrimalLifeEnergy.anomaly?(id), "#{id}"
    end
  end

  @pressed [:spell4IdActivate00, :spell4IdActivate01, :spell4IdActivate02, :spell4IdActivate03] ++
             [:localizedTextIdActivateSpellText, :gossipSetId]

  # Chosen for themselves, not as animals: these may walk away from somebody who only has a line to say.
  @chosen ["our choice: part", "our choice: post", "our choice: named", "our choice: close"]

  test "nobody walks away from a corpse, a captive or something players use that it faces" do
    facing =
      for {world, units} <- IdleWander.all() do
        things =
          for spawn <- captured(world),
              spawn[:display_info] != @invisible,
              id = spawn.creature_id,
              held?(id) or pressed?(id),
              {_, x, y, z} = key = key(spawn),
              do: {key, {x, y, z}, not held?(id) and only_speaks?(id)}

        grid = Enum.group_by(things, fn {_key, at, _speaks} -> cell(at, 3) end)

        for spawn <- captured(world),
            (spawn[:entity_type] || 0) == 0,
            {_, x, y, z} = key = key(spawn),
            {thing, at, speaks} <- around(grid, {x, y, z}, 3),
            thing != key and distance({x, y, z}, at) <= 3.0 and faces?(spawn, {x, y, z}, at),
            not (speaks and match?(%{^key => %{kind: kind}} when kind in @chosen, units)) do
          refute Map.has_key?(units, key), "world #{world}: #{inspect(key)} at #{inspect(thing)}"
        end
      end

    # The check had something to look at.
    assert facing |> Enum.concat() |> length() > 100
  end

  defp pressed?(id) do
    case Store.get_creature_full(id) do
      {:ok, row} -> Enum.any?(@pressed, &((row[&1] || 0) != 0))
      _ -> false
    end
  end

  defp only_speaks?(id) do
    {:ok, row} = Store.get_creature_full(id)
    Enum.filter(@pressed, &((row[&1] || 0) != 0)) == [:gossipSetId]
  end

  test "no fighter of a staged fight walks" do
    staged =
      for {world, units} <- IdleWander.all() do
        fighters =
          for spawn <- captured(world),
              fighter = Sparring.spawn_fighter(spawn, key(spawn)),
              do: fighter

        pairs = Sparring.pairs(fighters)

        for {key, partner} <- pairs do
          refute Map.has_key?(units, key),
                 "world #{world}: #{inspect(key)} faces #{inspect(partner)}"
        end

        map_size(pairs)
      end

    assert Enum.sum(staged) > 50
  end

  test "nobody of a ring round an enemy walks, and nobody captured beside a quest giver" do
    for {world, units} <- IdleWander.all() do
      creatures =
        for spawn <- captured(world),
            (spawn[:entity_type] || 0) == 0,
            {_, x, y, z} = key = key(spawn),
            do: {key, {x, y, z}, spawn}

      grid = Enum.group_by(creatures, fn {_key, at, _spawn} -> cell(at, 5) end)

      for {{id, _, _, _} = key, at, spawn} <- creatures do
        near =
          for {other, there, unit} <- around(grid, at, 5),
              other != key,
              distance(at, there) <= 5.0,
              do: {other, there, unit}

        if quest?(id) do
          for {other, _, _} <- near,
              do:
                refute(
                  Map.has_key?(units, other),
                  "world #{world}: #{inspect(other)} beside #{id}"
                )
        end

        # Four or more of one creature that face it, an enemy (the Rioting Deadrock Inmates round a Prison Guard).
        near
        |> Enum.filter(fn {_, there, unit} ->
          spawn[:display_info] != @invisible and unit[:faction1] != spawn[:faction1] and
            faces?(unit, there, at)
        end)
        |> Enum.group_by(fn {{other, _, _, _}, _, _} -> other end)
        |> Enum.each(fn {other, ring} ->
          if length(ring) >= 4 do
            for {one, _, _} <- ring,
                do:
                  refute(
                    Map.has_key?(units, one),
                    "world #{world}: #{inspect(one)} of a ring of #{other}"
                  )
          end
        end)
      end
    end

    # The Scarhide Farstrikers at the four spits of quest 5609 (Roasting Chua).
    refute Enum.any?(units(), fn {_, {id, x, _, z}, _} ->
             id == 24_216 and :math.sqrt((x + 7341.6) ** 2 + (z + 892.1) ** 2) < 5.0
           end)
  end

  defp quest?(id) do
    case Store.get_creature_full(id) do
      {:ok, row} -> (row[:questIdGiven00] || 0) != 0 or (row[:questIdReceive00] || 0) != 0
      _ -> false
    end
  end

  # A unit faces atan2(dx, dz) = yaw + 180 degrees: is that within 30 degrees of `at`?
  defp faces?(%{rotation: [yaw | _]}, {x, _, z}, {ax, _, az}) do
    off = :math.atan2(ax - x, az - z) - yaw - :math.pi()
    :math.cos(off) >= :math.cos(:math.pi() / 6)
  end

  test "who starts fights keeps 15 m from the people players come to, or as far as it was captured" do
    for {world, units} <- IdleWander.all() do
      # (The designed units too: they change between releases, and the walks are not made again for them.)
      people =
        for spawn <- captured(world) ++ DesignedSpawns.for_world(world),
            serves?(spawn),
            {_, x, y, z} <- [key(spawn)],
            do: {x, y, z}

      assert people != []
      grid = Enum.group_by(people, &cell(&1, 30))

      factions =
        Map.new(DesignedSpawns.for_world(world) ++ captured(world), &{key(&1), &1[:faction1]})

      for {{id, x, y, z} = key, entry} <- units,
          hostile?(id, factions[key]),
          person <- around(grid, {x, y, z}, 30) do
        least = min(@service, distance(person, {x, y, z}))

        for point <- points(entry, {x, y, z}) do
          assert distance(person, point) > least - 0.15,
                 "world #{world}: #{inspect(key)} comes #{distance(person, point)} m near to #{inspect(person)}"
        end
      end
    end
  end

  test "no walk leads through a creature that stands, and no place is two walkers'" do
    for {world, units} <- IdleWander.all() do
      standing =
        for spawn <- captured(world),
            key = key(spawn),
            not Map.has_key?(units, key),
            spawn[:display_info] != @invisible,
            spawn[:patrol_path_id] in [nil, 0],
            # (a unit captured on a spline moves)
            spawn[:spline_config] == nil,
            {_, x, y, z} = key,
            do: {x, y, z}

      grid = Enum.group_by(standing, &cell(&1, 15))

      for {{_, x, y, z} = key, entry} <- units,
          home = {x, y, z},
          {ux, uy, uz} = unit <- around(grid, home, 15),
          least = min(@apart, flat(unit, home)),
          {px, py, pz} <- points(entry, home),
          abs(py - uy) < @storey do
        assert flat({px, py, pz}, {ux, uy, uz}) > least - 0.1,
               "world #{world}: #{inspect(key)} walks through the unit at #{inspect(unit)}"
      end

      places =
        for {{_, x, y, z} = key, entry} <- units,
            i <- 0..div(tuple_size(entry.places), 3),
            do: {key, CreatureWander.place(entry, {x, y, z}, i)}

      grid = Enum.group_by(places, fn {_key, place} -> cell(place, 2) end)

      for {key, place} <- places, {other, taken} <- around(grid, place, 2), other != key do
        assert distance(place, taken) > @apart - 0.02,
               "world #{world}: #{inspect(key)} and #{inspect(other)} at #{inspect(place)}"
      end
    end
  end

  # Every captured unit of a world, and the objects, where they stand in it (`designed_spawn_moves.json`).
  defp captured(world) do
    {:ok, zone} = Store.get_creature_spawns(world)
    DesignedSpawns.apply_moves(zone.creature_spawns ++ (zone[:object_spawns] || []), world)
  end

  defp key(%{creature_id: id, position: [x, y, z]}), do: {id, x / 1, y / 1, z / 1}

  # Who players come to: a quest, wares, a taxi, a bind point, a station, a trainer, a mailbox, a Holo-Crypt.
  @services [:gossipSetId, :taxiNodeId, :bindPointId, :instancePortalId, :tradeSkillIdStation] ++
              [:tradeSkillIdTrainer, :trainerClassIdMask, :questIdGiven00, :questIdReceive00]
  defp serves?(%{creature_id: id} = spawn) do
    spawn[:entity_type] in [12, 14, 19] or id in HoloCrypt.creature_ids() or Vendor.offered?(id) or
      case Store.get_creature_full(id) do
        {:ok, row} -> Enum.any?(@services, &((row[&1] || 0) != 0))
        _ -> false
      end
  end

  defp hostile?(id, faction) do
    {:ok, row} = Store.get_creature_full(id)
    own = if faction in [nil, 0], do: row[:factionId], else: faction
    Enum.any?([166, 167], &(Faction.disposition(own, &1) == :hostile))
  end

  # A leg's points, a quarter of a metre apart.
  defp points(entry, home) do
    for {from, to, bends} <- entry.legs,
        between =
          for(
            [x, y, z] <- bends |> Tuple.to_list() |> Enum.chunk_every(3),
            {hx, hy, hz} = home,
            do: {hx + x / 100, hy + y / 100, hz + z / 100}
          ),
        ends = &CreatureWander.place(entry, home, &1),
        [a, b] <- Enum.chunk_every([ends.(from)] ++ between ++ [ends.(to)], 2, 1, :discard),
        n = max(1, ceil(distance(a, b) * 4)),
        i <- 0..n,
        do: between(a, b, i / n)
  end

  defp between({ax, ay, az}, {bx, by, bz}, t),
    do: {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp cell({x, _y, z}, size), do: {floor(x / size), floor(z / size)}

  # What the grid holds in a point's cell and the eight round it.
  defp around(grid, point, size) do
    {cx, cz} = cell(point, size)
    for dx <- -1..1, dz <- -1..1, thing <- Map.get(grid, {cx + dx, cz + dz}, []), do: thing
  end

  test "every place is in the circle, on a leg from home, and no leg is steeper than it climbs" do
    for {world, key, entry} <- units() do
      name = "world #{world} #{inspect(key)}"
      count = div(tuple_size(entry.places), 3)
      home = {0.0, 0.0, 0.0}
      place = &CreatureWander.place(entry, home, &1)
      assert count > 0, name
      assert entry.radius <= 12, name

      # One that hovers goes through the air, no steeper than 45 degrees, and comes down from its height besides.
      hovers? = ServerEntityCreate.creature_mode(%{}, elem(key, 0)) == 2

      for i <- 1..count do
        {x, y, z} = place.(i)
        assert :math.sqrt(x * x + z * z) <= entry.radius + 0.02, name
        # (one that flies comes down from its height besides)
        assert y <= if(entry.fly, do: 8.5, else: 4.01), name
        assert y >= if(entry.fly or hovers?, do: -30.0, else: -4.01), name

        assert Enum.any?(entry.legs, &match?({0, ^i, _}, &1)),
               "#{name}: no way home from place #{i}"

        assert CreatureWander.way(%{entry | home: 1.0}, home, place.(i), fn -> 0.0 end)
               |> List.last() == home,
               name
      end

      for {from, to, bends} <- entry.legs, not entry.fly do
        between =
          for [x, y, z] <- bends |> Tuple.to_list() |> Enum.chunk_every(3),
              do: {x / 100, y / 100, z / 100}

        line = [place.(from)] ++ between ++ [place.(to)]

        for [{ax, ay, az}, {bx, by, bz}] <- Enum.chunk_every(line, 2, 1, :discard) do
          run = :math.sqrt((bx - ax) ** 2 + (bz - az) ** 2)
          # A 40 degree slope, or one step of half a metre (and the rounding).
          steep = if hovers?, do: 1.2, else: 0.95
          assert abs(by - ay) <= run * steep + 0.6, "#{name}: leg #{from}-#{to}"
        end
      end
    end
  end

  test "who was placed by hand walks only when it is there to be fought and its entry doesn't say how it stands" do
    placed =
      for {world, units} <- IdleWander.all(),
          known = MapSet.new(captured(world), &key/1),
          by_place = Map.new(DesignedSpawns.for_world(world), &{key(&1), &1}),
          {key, _entry} <- units,
          key not in known do
        spawn = Map.fetch!(by_place, key)
        assert spawn.entity_type == 0
        assert {spawn.wander, spawn.patrol_path_id} == {false, nil}, inspect(key)
        for own <- [:keep_height, :mode, :switch], do: refute(spawn[own], inspect(key))
        refute Enum.any?(spawn.stat_overrides, &(&1.stat_id == 12)), inspect(key)
        key
      end

    assert length(placed) > 50
  end

  test "each entry is a creature of the zone, and a walker there" do
    for world <- [@station | @small] do
      {_count, cs} = Creatures.load_spawns(Creatures.new(world))
      walkers = Enum.filter(Creatures.list(cs), &Map.has_key?(&1, :wander))
      # (Some captured twice on one spot are spawned once.)
      entries = map_size(Map.fetch!(IdleWander.all(), world))
      assert length(walkers) > 0.95 * entries, "world #{world}: #{length(walkers)} of #{entries}"

      for c <- walkers do
        refute c.ai.patrol_enabled
        refute c.ai.wander_enabled
        assert c.ai.wander_speed > 0
        if c.wander.post, do: assert(c.ai.wander_speed <= CreatureWander.post_speed())
        # (2: hover, in which the client leaves it in the air)
        if c.wander.fly, do: assert(ServerEntityCreate.movement_mode(c) == 2)
      end
    end
  end
end
