defmodule BezgelorWorld.Quest.FarsideQuestDevicesTest do
  @moduledoc """
  Two devices that quests of Farside give the player and no table grants (GitHub #923), in both factions' quests:

    * the holographic life sign detector (Spell4 32680) of "Life Signs Detected" (Exile 6151, Dominion 6455). Recordings
      (BLIwDKDgPAk 21:00 to 31:20, vMWZsFVgT8c 4:24 to 12:25): its button over the quest's steps; a ball of light (28044)
      runs ahead from where the player stands, and leaves a beam of light twice a second (its own spell 40387), for 10 s;
    * the anti-grav grenades (43688, 44246) of "The Anti-Gravity of the Situation" (Exile 8668, Dominion 8729). Recording
      (vepsji3-5TI 0:10 to 8:25): the button over the steps; a throw at a Dragoon bursts at its feet.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.LifeSignsDetected
  alias BezgelorWorld.Test.SpellPacketDecode

  @farside 1421
  @detector 32_680
  @orb 28_044
  @beams 40_387
  @accepted 1
  @achieved 2
  @completed 3

  @exile %{faction: 167, race: 1}
  @dominion %{faction: 166, race: 5}
  # (`area`: the WorldZone the client reports there, the ravine and the grounds of the second quest)
  @detectors [
    Map.merge(@exile, %{quest: 6151, area: 1424}),
    Map.merge(@dominion, %{quest: 6455, area: 1424})
  ]
  @grenades [
    Map.merge(@exile, %{quest: 8668, spell: 43_688, area: 1472}),
    Map.merge(@dominion, %{quest: 8729, spell: 44_246, area: 1472})
  ]
  @devices for(d <- @detectors, do: {d.quest, @detector}) ++
             for(g <- @grenades, do: {g.quest, g.spell})

  # The way's start, at the mouth of Arcanus Base, and its end, at the last marker.
  @start {4075.8, -667.0, -6495.8}
  @finish {4481.7, -598.3, -7182.5}
  # The end of the first step's way: the crates by the dead (BLIwDKDgPAk 23:20).
  @crates {4254.0, -685.2, -6556.0}
  # In Arcanus Base, where the quest is given: 238 m from the way.
  @base {3855.0, -664.6, -6586.0}
  # A Darktide Dragoon of the first grenade step, and the middle of its marker.
  @dragoon 44_024
  @fields {3110.1, -582.7, -6375.3}

  describe "the button" do
    test "is on the quest's own line from the accept to the hand-in, whatever is done" do
      for {quest, spell} <- @devices do
        {:ok, info} = Info.get(quest)
        full = Enum.map(info.objectives, &Info.max_progress/1)
        steps = length(full)
        assert steps in [3, 4]

        logs =
          for(
            n <- 0..(steps - 1),
            do: log(quest, Enum.take(full, n) ++ List.duplicate(0, steps - n))
          ) ++
            [log(quest, full, @achieved)]

        for log <- logs,
            do:
              assert(
                read(Abilities.entry_packets(log)) == [{spell, 1, quest, 1}],
                inspect({quest, log.quests})
              )

        assert Abilities.wanted(log(quest, full, @completed)) == MapSet.new()
        assert Abilities.allowed?(hd(logs), spell)
      end
    end

    test "is told once, before the quest is drawn, and not again at each step" do
      for {quest, spell} <- @devices do
        {:ok, %{objectives: objectives}} = Info.get(quest)
        none = MapSet.new()
        start = Abilities.wanted(log(quest, Enum.map(objectives, fn _ -> 0 end)))

        next =
          Abilities.wanted(
            log(quest, [
              Info.max_progress(hd(objectives)) | Enum.map(tl(objectives), fn _ -> 0 end)
            ])
          )

        # (with the removals, which go out before the quest log's own packets)
        assert {[{:player, _, _} = first], []} = Abilities.split_packets(none, start)
        assert read([first]) == [{spell, 1, quest, 1}]
        assert Abilities.split_packets(start, next) == {[], []}
      end
    end

    test "of the grenades is for the ground of their quest alone" do
      for %{spell: spell, area: area} <- @grenades do
        assert Abilities.fires_in?(spell, area)
        refute Abilities.fires_in?(spell, 1424)
        refute Abilities.fires_in?(spell, nil)
      end
    end
  end

  describe "the way the orb shows" do
    test "is a spline of the client for each step, from the end of the one before to a place in the step's marker" do
      ways = for step <- 0..3, do: LifeSignsDetected.way(step)
      assert metres(hd(hd(ways)), @start) < 5
      assert metres(List.last(List.last(ways)), @finish) < 1

      for way <- ways,
          {a, b} <- Enum.zip(way, tl(way)),
          do: assert(metres(a, b) < 6, inspect({a, b}))

      for {way, next} <- Enum.zip(ways, tl(ways)),
          do: assert(metres(List.last(way), hd(next)) < 6)

      for {way, metres} <- Enum.zip(ways, [242, 311, 551, 561]),
          do: assert_in_delta(length_of(way), metres, 20)

      for %{quest: quest} <- @detectors do
        {:ok, %{objectives: objectives}} = Info.get(quest)

        for {%{locations: [marker | _]}, way} <- Enum.zip(objectives, ways) do
          {:ok, place} = Store.get_world_location(marker)
          centre = {place.position0, place.position1, place.position2}
          assert metres(List.last(way), centre) < place.radius, inspect({quest, marker})
        end
      end
    end

    test "goes to the nearest point of it first, on along it, and waits at its end" do
      {ms, speed} = LifeSignsDetected.run()
      reach = ms / 1000 * speed

      # At the start and half-way through the ravine: it is on the way at once, and ahead.
      for {from, step} <- [
            {@start, 0},
            {{4393.0, -676.1, -6679.0}, 2},
            {{4720.0, -620.5, -6773.0}, 2}
          ] do
        path = LifeSignsDetected.ahead(from, step)
        assert metres(hd(path), from) < 9
        assert_in_delta length_of([from | path]), reach, 8
        assert left(List.last(path), step) < left(from, step) - reach + 20, inspect(from)
        for point <- path, do: assert(beside(point, step) < 1)
      end

      # In the base: straight to the start of the way.
      path = LifeSignsDetected.ahead(@base, 0)
      assert_in_delta length_of([@base | path]), reach, 8
      assert_in_delta metres(List.last(path), @start), metres(@base, @start) - reach, 8

      # 33 m from the first place: to it, and no farther (BLIwDKDgPAk 23:13 to 23:23). With that step done, away from it
      # along the next one at once: the two ways meet there in a sharp bend.
      near = {4276.0, -686.7, -6531.0}
      assert near |> LifeSignsDetected.ahead(0) |> List.last() |> metres(@crates) < 1
      assert metres(near, @crates) < 35
      path = LifeSignsDetected.ahead(near, 1)
      assert Enum.all?(path, &(metres(&1, @crates) > 25)), inspect(path)
      assert_in_delta length_of([near | path]), reach, 8

      # At the end of the last way: to the end.
      assert @finish |> LifeSignsDetected.ahead(3) |> List.last() |> metres(@finish) < 1
    end
  end

  describe "the detector in its zone" do
    setup :farside

    @tag timeout: 120_000
    test "sends an orb ahead from where its user stands, for them alone, and does no step", %{
      zone: zone
    } do
      for side <- @detectors do
        p = join(zone, side, [1, 1, 0, 0], {4393.0, -676.1, -6679.0})
        before = objectives(p)
        other = join(zone, other(side), nil, p.at)
        for q <- [p, other], do: packets(zone, q)

        press(zone, p, @detector)
        assert eventually(fn -> match?([_], orbs(zone, p)) end, 5_000)
        [orb] = orbs(zone, p)
        assert orb.spawn_def.only_for == p.guid
        assert metres(orb.entity.position, p.at) < 30

        # Its own spell, the beams, goes out with it, and lists the orb as its target: they are target visuals, which
        # the client plays on no other unit.
        assert eventually(fn -> beams?(zone, p, orb.entity.guid) end, 3_000)
        sent = packets(zone, other)

        refute orb.entity.guid in for(
                 {:server_entity_create, <<guid::little-32, _::binary>>} <- sent,
                 do: guid
               )

        refute @beams in for({_, spell} <- casts(sent), do: spell)

        # It runs on along the way, ahead of a player who stands, as fast as one who sprints (12 m/s).
        from = left(p.at, 2)

        assert eventually(
                 fn -> Enum.any?(orbs(zone, p), &(left(&1.entity.position, 2) < from - 90)) end,
                 11_000
               )

        {ms, _} = LifeSignsDetected.run()
        assert eventually(fn -> orbs(zone, p) == [] end, ms + 5_000)
        assert objectives(p) == before
      end

      assert script_errors(zone) == []
    end

    test "with the first step done the orb does not go back to its place", %{zone: zone} do
      # (33 m from the crates, where the ways of the two steps meet in a sharp bend)
      p = join(zone, hd(@detectors), [1, 0, 0, 0], {4276.0, -686.7, -6531.0})
      press(zone, p, @detector)
      assert eventually(fn -> match?([_], orbs(zone, p)) end, 5_000)

      seen =
        for _ <- 1..40, orb <- orbs(zone, p) do
          Process.sleep(100)
          orb.entity.position
        end

      assert Enum.filter(seen, &(metres(&1, @crates) < 25)) == []
      assert metres(List.last(seen), p.at) > 30
    end

    test "the orb goes to the place of the player's own step and waits there", %{zone: zone} do
      # 60 m or so before the last place, on the way there, with that step open or the quest finished.
      for {side, n} <- Enum.with_index(@detectors), progress = [1, 1, 1, n] do
        at = 3 |> LifeSignsDetected.way() |> Enum.find(&(metres(&1, @finish) < 60))
        p = join(zone, side, progress, at, if(n == 1, do: @achieved, else: @accepted))
        press(zone, p, @detector)
        there? = fn -> Enum.any?(orbs(zone, p), &(metres(&1.entity.position, @finish) < 1)) end
        assert eventually(there?, 9_000), inspect(orbs(zone, p))
        Process.sleep(1_500)
        assert there?.()
      end
    end

    test "each player's orb is their own, and a use after the cooldown brings another", %{
      zone: zone
    } do
      [side, _] = @detectors
      p = join(zone, side, [1, 1, 0, 0], {4393.0, -676.1, -6679.0})
      friend = join(zone, side, [1, 1, 0, 0], p.at)
      for q <- [p, friend], do: press(zone, q, @detector)
      assert eventually(fn -> match?({[_], [_]}, {orbs(zone, p), orbs(zone, friend)}) end, 5_000)
      [first] = orbs(zone, p)

      # (10 s: a press before that brings none)
      press(zone, p, @detector)
      {ms, _} = LifeSignsDetected.run()
      assert eventually(fn -> orbs(zone, p) == [] and orbs(zone, friend) == [] end, ms + 5_000)

      again = fn ->
        if orbs(zone, p) == [], do: press(zone, p, @detector)
        match?([%{entity: %{guid: guid}}] when guid != first.entity.guid, orbs(zone, p))
      end

      assert eventually(again, 5_000)
      assert orbs(zone, friend) == []
    end

    test "no orb stands in the world before a detector is used", %{zone: zone} do
      # (the recording's way down the ravine shows none but the player's own: BLIwDKDgPAk 22:18)
      assert for(c <- creatures_of(zone, @orb, @start, 100_000.0), do: c.entity.position) == []
      # (and the zone's own creatures are there)
      refute creatures_of(zone, @dragoon, @fields, 400.0) == []
    end

    test "a player without the quest has no detector", %{zone: zone} do
      p = join(zone, hd(@detectors), nil, {4393.0, -676.1, -6679.0})
      packets(zone, p)
      press(zone, p, @detector)
      assert casts(zone, p) == []
      assert orbs(zone, p) == []
    end
  end

  describe "the grenades in their zone" do
    setup :farside

    @tag timeout: 120_000
    test "stun a Dragoon and hit it for 45 % of its health, for both sides", %{zone: zone} do
      for {side, n} <- Enum.with_index(@grenades) do
        target = zone |> creatures_of(@dragoon, @fields, 400.0) |> Enum.at(n)
        %{entity: %{guid: guid, position: {x, y, z}, max_health: full}} = target
        disable_deflection(zone, guid)
        p = join(zone, side, [0, 0, 0], {x + 12.0, y, z})
        packets(zone, p)

        press(zone, p, side.spell, target)
        assert eventually(fn -> stunned?(zone, guid, side.spell) end, 5_000)

        # (Spell4Effects: 0.45 of the target's own health, before its armor; part of it goes into its shield)
        assert [raw] = raw_hits(packets(zone, p), guid)
        assert_in_delta raw / full, 0.45, 0.01
        assert eventually(fn -> Instance.get_creature(zone, guid).entity.health < full end, 3_000)
      end

      assert script_errors(zone) == []
    end

    test "are refused off the ground of their quest, as the detector is (its own cast prerequisite)",
         %{zone: zone} do
      for {side, spell, area} <- [
            {hd(@grenades), 43_688, 1424},
            {hd(@detectors), @detector, 1472}
          ] do
        p = join(zone, %{side | area: area}, [0, 0, 0, 0], {4393.0, -676.1, -6679.0})
        packets(zone, p)
        press(zone, p, spell)
        assert casts(zone, p) == []
        assert orbs(zone, p) == []
      end
    end
  end

  defp farside(_context) do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 923_200 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    %{zone: zone}
  end

  # A player with the quest at `progress`, or without it (nil).
  defp join(zone, side, progress, at, state \\ @accepted) do
    id = 92_300_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    if progress, do: MemoryStore.save_quest(id, entry(side.quest, progress, state))

    {client, connection} = client()

    guid =
      enter(zone, connection,
        id: id,
        position: at,
        health: 100_000_000,
        character: [
          level: 33,
          faction_id: side.faction,
          race: side.race,
          world_zone_id: side.area
        ]
      )

    Map.merge(side, %{id: id, at: at, guid: guid, client: client})
  end

  # A client whose packets are told from those of the other players in the test.
  defp client do
    {test, client} = {self(), make_ref()}
    {client, connection(spawn_link(fn -> relay(test, client) end))}
  end

  defp relay(test, client) do
    receive do
      message -> send(test, {client, message})
    end

    relay(test, client)
  end

  # Everything the player's client has been sent and the test has not read yet, each accepted by the client.
  defp packets(zone, p), do: packets_until(p.client, mark_packets(zone, p.guid))

  defp packets_until(client, marker) do
    receive do
      {^client, {:connection_message, ^marker}} ->
        []

      {^client, {:sent, opcode, data, verdict}} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
        [{opcode, data} | packets_until(client, marker)]
    after
      60_000 -> flunk("the client does not answer")
    end
  end

  defp entry(quest, objectives, state),
    do: %{id: quest, state: state, flags: 2, objectives: objectives, reset: nil}

  defp log(quest, objectives, state \\ @accepted),
    do: QuestLog.new([entry(quest, objectives, state)])

  defp objectives(p), do: get_in(MemoryStore.dump(p.id), [:quests, p.quest, :objectives])
  defp other(side), do: Enum.find(@detectors, &(&1.quest != side.quest))

  # (as the client does: the unit the player has targeted and its position, or none)
  defp press(zone, p, spell, target \\ nil) do
    Instance.cast_objective_ability(zone, p.guid, %{
      spell4_id: spell,
      target_id: if(target, do: target.entity.guid, else: 0),
      ground_position: if(target, do: target.entity.position, else: p.at),
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp orbs(zone, p),
    do:
      zone |> creatures_of(@orb, p.at, 150.0) |> Enum.filter(&(&1.spawn_def[:only_for] == p.guid))

  defp stunned?(zone, guid, spell) do
    unit = Instance.get_creature(zone, guid)
    unit |> Map.get(:auras, %{}) |> Map.values() |> Enum.any?(&(&1.spell4_id == spell))
  end

  # What the player's client is told a unit was hit for, before its armor.
  defp raw_hits(packets, guid) do
    for {:server_spell_go, data} <- packets,
        target <- SpellPacketDecode.go(data).targets,
        target.unit_id == guid,
        %{damage: %{raw: raw}} <- target.effects,
        do: raw
  end

  # (a creature deflects one hit in twenty)
  defp disable_deflection(zone, guid) do
    :ok =
      Instance.update_creature(zone, guid, fn creature ->
        update_in(creature.entity, &Map.put(&1, :properties, %{33 => 0.0, 101 => 0.0}))
      end)
  end

  # The casts the player's client has been told of since the test last looked: `{caster, spell}`.
  defp casts(zone, p), do: zone |> packets(p) |> casts()

  defp casts(packets) do
    for {:server_spell_start, data} <- packets do
      %{caster_id: caster, spell4_id: spell} = SpellPacketDecode.start(data)
      {caster, spell}
    end
  end

  # Has the player's client been told, since the test last looked, that the orb cast its beams on itself?
  defp beams?(zone, p, orb) do
    packets = packets(zone, p)

    casts =
      for {:server_spell_start, data} <- packets,
          %{caster_id: ^orb, spell4_id: @beams} = start <- [SpellPacketDecode.start(data)],
          do: start.server_unique_id

    Enum.any?(packets, fn
      {:server_spell_go, data} ->
        go = SpellPacketDecode.go(data)
        # (TargetInfo flag 0x4: the unit target visuals are played on)
        go.server_unique_id in casts and
          Enum.any?(go.targets, &(&1.unit_id == orb and Bitwise.band(&1.flags, 4) != 0))

      _ ->
        false
    end)
  end

  defp read(packets) do
    for packet <- packets do
      data = packet |> Tuple.to_list() |> List.last()
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_bits(r, 32)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      {spell, reason, source, add}
    end
  end

  # How far beside the way of a step a point is, and how much of it is left from the point of it nearest there (m).
  defp beside(at, step),
    do: step |> LifeSignsDetected.way() |> legs() |> Enum.map(&off(&1, at)) |> Enum.min()

  defp left(at, step) do
    way = LifeSignsDetected.way(step)
    n = way |> Enum.with_index() |> Enum.min_by(fn {point, _} -> metres(point, at) end) |> elem(1)
    way |> Enum.drop(n) |> length_of()
  end

  defp legs(way), do: Enum.zip(way, tl(way))

  defp off({{ax, _, az}, {bx, _, bz}}, {x, _, z}) do
    {dx, dz} = {bx - ax, bz - az}
    t = max(0.0, min(1.0, ((x - ax) * dx + (z - az) * dz) / max(dx * dx + dz * dz, 1.0e-6)))
    :math.sqrt((ax + t * dx - x) ** 2 + (az + t * dz - z) ** 2)
  end

  defp length_of(points),
    do: points |> Enum.zip(tl(points)) |> Enum.sum_by(fn {a, b} -> metres(a, b) end)

  defp metres({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
