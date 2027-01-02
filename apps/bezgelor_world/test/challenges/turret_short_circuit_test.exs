defmodule BezgelorWorld.Challenges.TurretShortCircuitTest.Field do
  @moduledoc false
  use BezgelorWorld.Script

  # An EMP Pistol, a Crimson Intrusion Turret and a Fuelfuze Sentry.
  @impl true
  def on_add_to_map(%{type: :player}, _ctx) do
    [
      {:spawn, 22_133, {1.0, 0.0, 0.0}},
      {:spawn, 22_137, {8.0, 0.0, 0.0}},
      {:spawn, 22_273, {0.0, 0.0, 8.0}}
    ]
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.TurretShortCircuitTest.Giver do
  @moduledoc false
  use BezgelorWorld.Script

  # The unit the binding names.
  @impl true
  def on_add_to_map(%{type: :player}, ctx), do: [{:spawn, args(ctx), {1.0, 0.0, 0.0}}]
  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.TurretShortCircuitTest do
  @moduledoc """
  GitHub #3490 (report 3872): Turret Short Circuit (challenge 208, Galeras; its task is LocalizedText 188475). The EMP
  Pistols (Creature2 22133) in the Growling Forest could not be used.

  Client tables: the pistol is shown while 208 is not unlocked (prerequisite 26025) and offered for use to
  an Exile of level 14 on, while 208 is not unlocked (4872), so entering Galeras, which unlocked 208, took
  it away. Its Spell4 29225, cast at one unit within 18 m, sets the
  unit's faction to 171 for 15 s and has a Damage row with a delay of 15 s.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.CreatureFactions

  @challenge 208
  @pistol 22_133
  @emp 29_225
  @turret 22_137
  # A foe that is no turret of this challenge: the Fuelfuze Sentry of Cooking with Fire.
  @other 22_273
  # SpellCastResult SpellPrerequisites
  @prerequisites 0x11
  @galeras 29
  # The Growling Forest (WorldZone 1012 under 1011 and Galeras 29); the pistols lie in 1005 (993, 29).
  @pistol_zone 1005

  @givers %{
    22_133 => 208,
    57_121 => 63,
    34_184 => 522,
    35_384 => 557,
    39_905 => 689,
    58_405 => 1088
  }

  @moduletag timeout: 120_000

  defp join(zone, character \\ []) do
    character =
      Keyword.merge([level: 19, faction_id: 167, world_zone_id: @pistol_zone], character)

    guid =
      enter(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        health: 100_000,
        character: character
      )

    _ = Instance.info(zone)
    guid
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp unlocked?(zone, guid, id \\ @challenge),
    do: id in Challenge.summary(challenges(zone, guid), 0).unlocked

  defp count(zone, guid) do
    case challenges(zone, guid).active[@challenge] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp use_pistol(zone, guid) do
    Instance.activate_unit(zone, guid, placed(zone, @pistol), :cast, 1)
  end

  defp placed(zone, creature_id) do
    assert eventually(fn -> creatures_of(zone, creature_id, {0.0, 0.0, 0.0}) != [] end, 3_000)
    hd(creatures_of(zone, creature_id, {0.0, 0.0, 0.0})).entity.guid
  end

  defp fire(zone, guid, target, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @emp,
      target_id: target,
      client_cast_id: cast_id
    })
  end

  defp shortcuts(packets) do
    for {:server_quest_spell_shortcut, data} <- packets do
      {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_uint32(r)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      {spell, reason, source, add == 1}
    end
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell, result}
    end
  end

  describe "the units that give a challenge" do
    test "are the placed ones whose visibility asks for the challenge not to be unlocked" do
      for {creature, challenge} <- @givers,
          do: assert(Challenge.given_by(creature) == challenge, "creature #{creature}")

      # The Field Medic's Kit (112) is in no captured spawn; a Larallen Lake Current (494) has no activate spell.
      assert Challenge.given_by(18_811) == nil
      assert Challenge.given_by(32_094) == nil
      assert Challenge.given_by(@turret) == nil
    end

    test "keep their challenges from unlocking by area; the others of the area still do" do
      zones = Map.keys(Challenge.area_index())
      {s, _out} = Challenge.zones_entered(%Challenge{}, zones, 0)
      unlocked = Challenge.summary(s, 0).unlocked

      for {_creature, challenge} <- @givers,
          do: refute(challenge in unlocked, "challenge #{challenge}")

      assert 112 in unlocked
      assert 494 in unlocked

      # (nor does one that its starter unlocks: `challenge_starter_test.exs`; nor Dancing with Data, which a map script
      # gives: `Challenge.played_by_script?/1`)
      areas = Challenge.area_index() |> Map.values() |> List.flatten() |> Enum.uniq()
      by_unit = Map.values(@givers) ++ Enum.filter(areas, &Challenge.unlocked_by_starter?/1)
      by_script = Enum.filter(areas, &Challenge.played_by_script?/1)
      refute 536 in unlocked
      assert Enum.sort(unlocked) == Enum.sort(areas -- Enum.uniq(by_unit ++ by_script))
    end

    test "start their challenge where they lie" do
      for {creature, challenge} <- @givers do
        spawns =
          for zone <- Store.get_all_spawn_zones(),
              spawn <- zone.creature_spawns ++ zone.object_spawns,
              spawn.creature_id == creature,
              do: spawn

        designed =
          for {_world, defs} <- BezgelorWorld.DesignedSpawns.all(),
              d <- defs,
              d.creature_id == creature,
              do: d

        # (the pistols' spawns and the troopers' name no area)
        area = %{@pistol => @pistol_zone, 58_405 => 2686}[creature]
        spawns = if area, do: [%{area_id: area}], else: spawns
        assert designed == [] or creature == 58_405
        assert spawns != []

        for spawn <- spawns do
          zones = parents(spawn[:area_id])
          ctx = %{zones: zones}
          {s, _out} = Challenge.given(%Challenge{}, challenge, 0, ctx)
          assert Map.has_key?(s.active, challenge), "#{creature} in #{inspect(zones)}"
        end
      end
    end
  end

  defp parents(nil), do: nil
  defp parents(0), do: []

  defp parents(id) do
    case Store.get(:zones, id) do
      {:ok, zone} -> [id | parents(zone[:parent_zone_id] || 0)]
      _ -> [id]
    end
  end

  test "a pane with no unit in the world does not keep an aimed cast from counting" do
    # Whipthorn Sampler (844): the Mired Whipthorn has no spawn.
    {s, _} = Challenge.activate(%Challenge{}, 844, 0, %{force: true})
    {s, _} = Challenge.event(s, {:cast, Challenge.info(844).target}, 1, %{hit: []})
    assert s.active[844].count == 1
  end

  test "a cast aimed at one unit counts on a unit of the pane only" do
    {s, _} = Challenge.activate(%Challenge{}, @challenge, 0, %{force: true})
    {s, _} = Challenge.event(s, {:cast, @emp}, 1, %{hit: [@other]})
    assert s.active[@challenge].count == 0
    {s, _} = Challenge.event(s, {:cast, @emp}, 2, %{hit: [@turret]})
    assert s.active[@challenge].count == 1
  end

  test "each of the six units, used in its area, starts its challenge" do
    for {creature, challenge} <- @givers do
      zone = start_zone(scripts: [{:map, :all, __MODULE__.Giver, creature}])
      guid = join(zone, level: 50, world_zone_id: Challenge.info(challenge).restriction_zone)
      refute unlocked?(zone, guid, challenge), "creature #{creature}"
      Instance.activate_unit(zone, guid, placed(zone, creature), :cast, 1)

      assert eventually(fn -> Map.has_key?(challenges(zone, guid).active, challenge) end, 6_000),
             "using creature #{creature} did not start challenge #{challenge}"
    end
  end

  describe "the EMP Pistol" do
    setup do
      {:ok, zone: start_zone(scripts: [{:map, :all, __MODULE__.Field, nil}])}
    end

    test "unlocks and starts the challenge and puts its ability on the tracker", %{zone: zone} do
      guid = join(zone)
      refute unlocked?(zone, guid)
      collect_packets(300)

      use_pistol(zone, guid)

      assert eventually(fn -> count(zone, guid) == 0 end, 4_000),
             "using the pistol started nothing"

      assert unlocked?(zone, guid)
      assert shortcuts(collect_packets(500)) == [{@emp, 4, @challenge, true}]
    end

    test "is not offered to a Dominion player or below level 14", %{zone: zone} do
      for character <- [[faction_id: 166], [level: 13]] do
        guid = join(zone, character)
        use_pistol(zone, guid)
        collect_packets(2_500)
        refute unlocked?(zone, guid), inspect(character)
      end
    end

    test "short circuits a turret: it counts, changes sides for 15 s, then breaks", %{zone: zone} do
      guid = join(zone)
      use_pistol(zone, guid)
      assert eventually(fn -> count(zone, guid) == 0 end, 4_000)

      turret = placed(zone, @turret)
      own = factions(zone, turret)
      fire(zone, guid, turret, 7)
      assert eventually(fn -> count(zone, guid) == 1 end, 6_000), "the turret did not count"
      assert factions(zone, turret) == {171, 171}
      assert own != {171, 171}
      assert unit(zone, turret).ai.state != :combat

      # The aura over (here with 15 s still to go), its own side is back; one a quest turned meanwhile stays turned.
      state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      now = System.monotonic_time(:millisecond)
      assert CreatureFactions.tick(state, now) == state
      over = change(state, turret, &Map.put(&1, :auras, %{}))
      assert over |> CreatureFactions.tick(now) |> side(turret) == own
      assert CreatureFactions.tick(over, now).aura_factions == %{}

      quest_side = %{faction1: 218, faction2: 218}

      turned =
        change(
          over,
          turret,
          &Map.merge(&1, %{turned_from: %{}, spawn_def: Map.merge(&1.spawn_def, quest_side)})
        )

      turned = CreatureFactions.tick(turned, now)
      assert side(turned, turret) == {218, 218}
      assert %{turned_from: %{faction1: back}} = turned.zone_creatures.creatures[turret]
      assert back != 171

      collect_packets_for(8_000)
      refute dead?(zone, turret), "the turret broke before its 15 s"
      assert factions(zone, turret) == {171, 171}
      assert eventually(fn -> dead?(zone, turret) end, 10_000), "the turret did not break"
    end

    # This turret's model has no attack, so a hit alone starts no fight; a script's unit fights as its script says.
    test "a turret that fights the player stands down when it changes sides, and goes home when it is over", %{zone: zone} do
      guid = join(zone)
      use_pistol(zone, guid)
      assert eventually(fn -> count(zone, guid) == 0 end, 4_000)

      turret = placed(zone, @turret)
      Instance.update_creature(zone, turret, &Map.put_new(&1, :script_flags, %{}))
      Instance.creature_enter_combat(zone, turret, guid)
      assert eventually(fn -> unit(zone, turret).ai.state == :combat end, 3_000), "no fight began"

      fire(zone, guid, turret, 7)
      # (the zone's reply comes after the change of sides and what follows from it)
      assert eventually(fn -> factions(zone, turret) == {171, 171} end, 6_000)
      assert %{ai: %{state: :idle, threat_table: threat}, leash_position: {_, _, _}} = unit(zone, turret)
      assert threat == %{}

      state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      now = System.monotonic_time(:millisecond)
      hurt = &%{&1 | auras: %{}, entity: %{&1.entity | health: 1}}
      home = (state |> change(turret, hurt) |> CreatureFactions.tick(now)).zone_creatures.creatures[turret]
      assert home.leash_position == nil
      assert home.entity.health == home.entity.max_health
    end

    # The client fires it at its cast group only (TargetGroup 2272, the turret).
    test "is refused on a unit that is no turret", %{zone: zone} do
      guid = join(zone)
      use_pistol(zone, guid)
      assert eventually(fn -> count(zone, guid) == 0 end, 4_000)

      other = placed(zone, @other)
      own = factions(zone, other)
      collect_packets(300)

      for {target, cast_id} <- [{other, 7}, {guid, 8}] do
        fire(zone, guid, target, cast_id)
        results = cast_results(collect_packets_for(1_500))
        assert {cast_id, @emp, @prerequisites} in results, "unit #{target}"
      end

      assert factions(zone, other) == own
      assert count(zone, guid) == 0

      # The refusals cost nothing: the pistol still fires at a turret at once.
      fire(zone, guid, placed(zone, @turret), 9)
      assert eventually(fn -> count(zone, guid) == 1 end, 6_000), "the turret did not count"
    end
  end

  defp unit(zone, guid) do
    {world, instance} = zone
    :sys.get_state(Instance.via_tuple(world, instance)).zone_creatures.creatures[guid]
  end

  defp change(state, guid, fun),
    do: update_in(state.zone_creatures, &BezgelorWorld.Zone.Creatures.update(&1, guid, fun))

  defp side(state, guid),
    do:
      BezgelorProtocol.Packets.World.ServerEntityCreate.creature_factions(
        state.zone_creatures.creatures[guid]
      )

  defp factions(zone, guid),
    do: BezgelorProtocol.Packets.World.ServerEntityCreate.creature_factions(unit(zone, guid))

  defp dead?(zone, guid) do
    case unit(zone, guid) do
      nil -> true
      %{ai: ai} -> BezgelorCore.AI.dead?(ai)
    end
  end

  test "Galeras is the challenge's area" do
    assert Challenge.info(@challenge).restriction_zone == @galeras
    assert Challenge.info(@challenge).tiers == [4, 6, 8]
  end
end
