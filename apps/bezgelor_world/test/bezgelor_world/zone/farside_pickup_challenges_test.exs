defmodule BezgelorWorld.Zone.FarsidePickupChallengesTest do
  @moduledoc """
  Three challenges of Farside that nobody could do: "Full of Life" (948 in the Exiles' hall of the Alpha Complex, 953 in
  the Dominion's) and "Garr Egg Squish" (664, Tanglevine Village).

  In recordings of the live game the first Life Mote (Creature2 45247) a player comes to starts "Full of Life" at 1/10 and
  bursts, with no key pressed, and a player who drops past a Garr Egg (39658) has 664 at 1/10, whose clock starts at
  3:00, and the egg bursts (docs/design/designed-values.md, "The motes and the eggs of Farside's challenges"). Here the motes counted for nothing
  and the challenge was won by walking in; the eggs stood nowhere.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.{Challenge, DesignedSpawns}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Respawn, SpeedPads}

  @moduletag timeout: 300_000

  @farside 1421
  @complex 2040
  @village 2037
  @exile 167
  @dominion 166
  @mote 45_247
  @egg 39_658
  @jump 44_302
  @exile_hall 948
  @dominion_hall 953
  @squish 664
  # The ground mount Equivar.
  @equivar 2823

  describe "the places" do
    test "say what they rest on: seen in a recording, turned from the other hall, or a patch of the client's map" do
      kinds =
        for d <- designed(), into: %{} do
          [kind] =
            for {start, kind} <- kinds(),
                id <- [@exile_hall, @dominion_hall, @squish],
                String.starts_with?(d.label, "challenge #{id}: " <> start),
                do: kind

          {{d.creature_id, d.position}, kind}
        end

      assert Enum.frequencies_by(kinds, fn {{cid, _}, kind} -> {cid, kind} end) == %{
               {@mote, :recording} => 28,
               {@mote, :other_hall} => 25,
               {@egg, :recording} => 19,
               {@egg, :map} => 20
             }
    end

    test "are enough for gold without waiting for one to come back, and one step takes one mote" do
      for {id, creature, gold} <- [
            {@exile_hall, @mote, 25},
            {@dominion_hall, @mote, 25},
            {@squish, @egg, 20}
          ] do
        assert %{tiers: [_, _, ^gold]} = Challenge.info(id)
        places = places(id)

        assert length(places) >= gold,
               "challenge #{id}: #{length(places)} places of #{creature}, gold is #{gold}"
      end

      reach = SpeedPads.radius(@mote)
      motes = places(@exile_hall) ++ places(@dominion_hall)

      for a <- motes,
          b <- motes,
          a != b,
          do: assert(apart(a, b) > 2 * reach, "#{inspect(a)} and #{inspect(b)}")
    end

    test "a mote or an egg that was taken is back after the time of its rank, 45 to 75 s" do
      for d <- defs(), _ <- 1..3 do
        {:ok, creature} = BezgelorData.get_creature(d.creature_id)

        assert Respawn.for_creature(d.respawn_time_ms, creature.difficulty_id, d.creature_id) in 45_000..75_000
      end
    end
  end

  describe "the rules" do
    test "walking into a hall neither starts nor wins Full of Life" do
      for id <- [@exile_hall, @dominion_hall] do
        {s, _} = Challenge.unlock(%Challenge{}, id, 0)
        {s, _} = Challenge.arrived(s, 1_000, %{at(id) | position: {0.0, 0.0, 0.0}})
        {s, out} = Challenge.arrived(s, 2_000, at(id))
        {s, more} = Challenge.tick(s, 2_000, at(id))
        assert {id, out ++ more, s.active} == {id, [], %{}}

        {s, _} = Challenge.activate(s, id, 3_000, at(id))
        {s, _} = Challenge.tick(s, 4_000, at(id))
        assert %{count: 0} = s.active[id], "#{id} was won by standing in its hall"
      end
    end

    # "Hot Feet" (952, 954) is such a pair too.
    test "of two challenges of one name that count one thing, the one whose place is nearer starts, and no other in its stead" do
      for {here, there, unit} <- [
            {948, 953, @mote},
            {953, 948, @mote},
            {952, 954, 45_263},
            {954, 952, 45_263}
          ] do
        {s, _} = Challenge.unlock(%Challenge{}, here, 0)
        {s, _} = Challenge.unlock(s, there, 0)
        what = {:activate, unit, Challenge.creature_groups(unit)}

        {started, _} = Challenge.event(s, what, 1_000, at(here))
        assert Map.keys(started.active) == [here]

        cooling = put_in(s.records[here].cooldown_until, 60_000)
        {none, _} = Challenge.event(cooling, what, 1_000, at(here))
        assert none.active == %{}, "#{there} started in the place of #{here}"
      end
    end

    test "Garr Egg Squish runs 3 minutes, as its clock in the recording, Full of Life 2:30" do
      assert Enum.map([@squish, @exile_hall, @dominion_hall], &Challenge.duration_ms/1) == [
               180_000,
               150_000,
               150_000
             ]
    end
  end

  describe "Full of Life" do
    setup :farside

    for {id, faction, side} <- [{948, 167, "the Exiles'"}, {953, 166, "the Dominion's"}] do
      test "in #{side} hall the first mote starts it at 1, bursts and gives the high jump; the next one counts too",
           %{
             zone: zone
           } do
        id = unquote(id)
        [first, second | _] = places(id)
        guid = join(zone, beside(first), @complex, unquote(faction))
        assert counted(zone, guid, id) == :none

        touch(zone, guid, first)

        assert eventually(fn -> counted(zone, guid, id) == 1 end, 5_000),
               "not started: #{inspect(counted(zone, guid, id))}"

        assert running(zone, guid) == [id]
        assert eventually(fn -> gone?(zone, @mote, first) end, 4_000), "the mote stays"
        assert eventually(fn -> jump(zone, guid) != nil end, 4_000), "no high jump"
        assert jump(zone, guid).remaining_ms in 10_000..15_000
        assert eventually(fn -> jump_height() == 20.0 end, 5_000), "no JumpHeight x8 sent"

        # Its place counts nothing more; the next mote does, and its jump begins anew.
        touch(zone, guid, first)
        left = jump(zone, guid).remaining_ms
        assert counted(zone, guid, id) == 1
        touch(zone, guid, second)

        assert eventually(fn -> counted(zone, guid, id) == 2 end, 5_000),
               "not counted: #{inspect(counted(zone, guid, id))}"

        assert eventually(fn -> jump(zone, guid).remaining_ms > left end, 4_000),
               "the jump was not renewed"
      end
    end

    test "a player who goes from mote to mote has gold, and only then is it over", %{zone: zone} do
      for {id, faction} <- [{@exile_hall, @exile}, {@dominion_hall, @dominion}] do
        [first | _] = motes = Enum.take(places(id), 25)
        guid = join(zone, beside(first), @complex, faction)

        for {mote, n} <- Enum.with_index(motes, 1) do
          touch(zone, guid, mote)

          if n < 25,
            do:
              assert(
                eventually(fn -> counted(zone, guid, id) == n end, 5_000),
                "#{id}: #{n} at #{inspect(mote)}"
              )
        end

        assert eventually(fn -> record(zone, guid, id)[:last_tier] == 3 end, 5_000),
               "no gold: #{inspect(record(zone, guid, id))}"

        assert running(zone, guid) == []
      end
    end

    test "who walks under a low mote takes it, and who passes 6 m beside it does not", %{
      zone: zone
    } do
      # Its unit's place is 4.1 m over the floor, as far from the feet as those of the recording.
      {x, _, z} = low = {2744.2, -735.6, -1085.1}
      assert low in places(@exile_hall)
      floor = -739.7
      guid = join(zone, {x + 6.0, floor, z - 10.0}, @complex, @exile)
      Instance.player_moved(zone, guid, {x + 6.0, floor, z + 10.0}, nil)
      assert counted(zone, guid, @exile_hall) == :none

      Instance.player_moved(zone, guid, {x, floor, z + 10.0}, nil)
      assert counted(zone, guid, @exile_hall) == :none
      Instance.player_moved(zone, guid, {x, floor, z - 10.0}, nil)
      assert eventually(fn -> counted(zone, guid, @exile_hall) == 1 end, 5_000), "not taken"
      assert gone?(zone, @mote, low)
    end

    test "a mote 17 m up is out of reach of a plain jump and within that of the motes' own", %{
      zone: zone
    } do
      # An archive's mote; the floor under it is at -739.7.
      {x, up, z} = high = {2737.0, -722.5, -1084.0}
      assert high in places(@exile_hall)
      floor = -739.7
      guid = join(zone, {x - 9.0, floor, z}, @complex, @exile)

      for height <- [0.0, 2.5] do
        Instance.player_moved(zone, guid, {x - 9.0, floor, z}, nil)
        Instance.player_moved(zone, guid, {x, floor + height, z}, nil)

        assert counted(zone, guid, @exile_hall) == :none,
               "taken #{up - floor - height} m under it"
      end

      refute gone?(zone, @mote, high)
      # How high the client jumps under the spell (17.0 m, measured).
      Instance.player_moved(zone, guid, {x, floor + 17.0, z}, nil)
      assert eventually(fn -> counted(zone, guid, @exile_hall) == 1 end, 5_000)
    end

    test "who can't count a mote takes none: without the challenge, and while it cools down", %{
      zone: zone
    } do
      [first, second | _] = places(@exile_hall)

      # A Dominion player in the Exiles' hall, whose zone is not told yet: no challenge is unlocked.
      guid = join(zone, beside(first), nil, @dominion)
      touch(zone, guid, first)
      touch(zone, guid, first)
      assert running(zone, guid) == []
      refute gone?(zone, @mote, first)
      assert jump(zone, guid) == nil

      # With both sides' unlocked the hall's own starts, and is won with the 25th.
      for id <- [@exile_hall, @dominion_hall],
          do: activity(zone, {:challenge, guid, :unlock, id, 0})

      touch(zone, guid, first)
      assert eventually(fn -> counted(zone, guid, @exile_hall) == 1 end, 5_000)
      activity(zone, {:challenge, guid, :advance, @exile_hall, 24})
      assert %{last_tier: 3, cooldown_until: until} = record(zone, guid, @exile_hall)
      assert is_integer(until)

      touch(zone, guid, second)
      touch(zone, guid, second)
      assert running(zone, guid) == []
      refute gone?(zone, @mote, second)
    end

    test "two players at one mote: the first has it, the other goes on to the next", %{zone: zone} do
      [first, second | _] = places(@exile_hall)
      a = join(zone, beside(first), @complex, @exile)
      b = join(zone, beside(first), @complex, @exile)
      touch(zone, a, first)
      assert eventually(fn -> counted(zone, a, @exile_hall) == 1 end, 5_000)
      touch(zone, b, first)
      assert counted(zone, b, @exile_hall) == :none
      touch(zone, b, second)
      assert eventually(fn -> counted(zone, b, @exile_hall) == 1 end, 5_000)
      assert counted(zone, a, @exile_hall) == 1
    end
  end

  describe "Garr Egg Squish" do
    setup :farside

    test "the first egg under the boots starts it at 1 and breaks, under a rider too; twenty are gold",
         %{zone: zone} do
      [first | rest] = eggs = Enum.take(places(@squish), 20)
      assert length(eggs) == 20, "no eggs in the village"
      guid = join(zone, beside(first), @village, @exile, 10)
      refute Unit.attackable?(Unit.from_creature(unit(zone, @egg, first)))

      # A step beside it breaks nothing.
      {x, y, z} = first
      Instance.player_moved(zone, guid, {x, y, z + 3.0}, nil)
      assert counted(zone, guid, @squish) == :none

      touch(zone, guid, first)
      assert eventually(fn -> is_integer(counted(zone, guid, @squish)) end, 5_000), "not started"
      assert gone?(zone, @egg, first)

      Instance.cast_spell(zone, guid, %{spell4_id: @equivar})
      assert eventually(fn -> riding?(zone, guid) end, 8_000), "not mounted"
      before = counted(zone, guid, @squish)
      left = Enum.reject(rest, &gone?(zone, @egg, &1))
      touch(zone, guid, hd(left))

      assert eventually(fn -> counted(zone, guid, @squish) > before end, 5_000),
             "a rider breaks no egg"

      assert riding?(zone, guid)

      for egg <- eggs, do: touch(zone, guid, egg)

      assert eventually(fn -> record(zone, guid, @squish)[:last_tier] == 3 end, 5_000),
             "no gold: #{inspect(record(zone, guid, @squish))}"

      # It cools down: the eggs that are left stay whole.
      [whole | _] = for egg <- Enum.drop(places(@squish), 20), not gone?(zone, @egg, egg), do: egg
      touch(zone, guid, whole)
      touch(zone, guid, whole)
      assert running(zone, guid) == []
      refute gone?(zone, @egg, whole)
    end

    test "an egg stays whole for a player without the challenge", %{zone: zone} do
      [first | _] = places(@squish)
      guid = join(zone, beside(first), nil, @exile)
      touch(zone, guid, first)
      touch(zone, guid, first)
      assert running(zone, guid) == []
      refute gone?(zone, @egg, first)
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp farside(_context) do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 180_000
      )

    {:ok, zone: zone}
  end

  defp kinds do
    [
      {"a recording of the live game shows", :recording},
      {"turned from the other hall", :other_hall},
      {"on a slime patch of the client's map", :map}
    ]
  end

  defp designed,
    do: for(d <- DesignedSpawns.for_world(@farside), d.creature_id in [@mote, @egg], do: d)

  defp defs do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)
    for d <- defs, d.creature_id in [@mote, @egg], do: d
  end

  # The places of a challenge's units, west to east: the halls lie north and south of each other.
  defp places(@squish), do: Enum.sort(for d <- defs(), d.creature_id == @egg, do: xyz(d.position))

  defp places(hall) do
    {:ok, wl} = BezgelorData.get_world_location(Challenge.info(hall).indicator)

    Enum.sort(
      for d <- defs(),
          d.creature_id == @mote,
          p = xyz(d.position),
          abs(elem(p, 2) - wl.position2) < 400.0,
          do: p
    )
  end

  defp xyz([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}
  defp apart({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)

  # In the middle of a challenge's circle.
  defp at(id) do
    {:ok, wl} = BezgelorData.get_world_location(Challenge.info(id).indicator)

    %{
      zones: [@complex, 936],
      world_id: @farside,
      position: {wl.position0, wl.position1, wl.position2}
    }
  end

  defp join(zone, position, world_zone_id, faction, level \\ 31) do
    id = 74_000 + System.unique_integer([:positive])

    enter(zone, connection(),
      id: id,
      position: position,
      health: 50_000,
      character: [level: level, faction_id: faction, world_zone_id: world_zone_id]
    )
  end

  defp beside({x, y, z}), do: {x, y + 200.0, z}

  # Down onto it from above, where nothing else stands, and up again.
  defp touch(zone, guid, place) do
    for p <- [beside(place), place, beside(place)], do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
  defp running(zone, guid), do: Map.keys(challenges(zone, guid).active)
  defp record(zone, guid, id), do: challenges(zone, guid).records[id]

  defp counted(zone, guid, id) do
    case challenges(zone, guid).active do
      %{^id => %{count: n}} -> n
      _ -> :none
    end
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance), 60_000)

  defp unit(zone, creature_id, place) do
    Enum.find_value(Creatures.list(state(zone).zone_creatures), fn c ->
      if c.entity.creature_id == creature_id and apart(c.spawn_position, place) < 0.1, do: c
    end) || flunk("no unit of #{creature_id} at #{inspect(place)}")
  end

  defp gone?(zone, creature_id, place), do: AI.dead?(unit(zone, creature_id, place).ai)

  defp riding?(zone, guid), do: match?(%{mount: %{}}, state(zone).player_info[guid])

  defp jump(zone, guid),
    do: Enum.find(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == @jump))

  # The last JumpHeight (UnitProperty2 129) sent since the last call.
  defp jump_height do
    for {:server_entity_properties_update, <<_unit::little-32, count, rest::binary>>} <-
          collect_packets(50),
        <<129, _base::32, value::little-float-32>> <- rows(count, rest),
        reduce: nil,
        do: (_ -> value)
  end

  defp rows(0, _rest), do: []
  defp rows(count, <<row::binary-size(9), rest::binary>>), do: [row | rows(count - 1, rest)]
  defp rows(_count, _rest), do: []
end
