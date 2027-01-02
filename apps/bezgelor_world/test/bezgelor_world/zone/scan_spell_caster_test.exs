defmodule BezgelorWorld.Zone.ScanSpellCasterTest do
  @moduledoc """
  Who casts the spell a scan sets off (PathScientistCreatureInfo.spell4IdBuff00).

  A Scientist who scanned a Timber Raven in Farside ("BIOLOGY: Timber Raven", mission 2226) was Friendly To All
  (Faction2 219) from then on, and saw every enemy as a friend: "Domesticate Timber Raven" (Spell4 43453) sets the
  faction of its caster with no end, and the zone cast it as the scientist. The live game casts such a spell as the
  scanned unit: in a recording of "ANALYSIS: Repurposed Bots" (1057) the scanned bot is a "Hacked Battlebot" from then
  on, its spell's rows for the caster (docs/design/designed-values.md, "Who casts a scan's spell").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureViewers, Faction, GodMode}
  alias BezgelorWorld.Path.{MemoryStore, Scientist}
  alias BezgelorWorld.Zone.PlayerAuras

  @moduletag :path_missions
  @moduletag timeout: 180_000

  setup_all do
    # Build the same scan index as the server's startup task.
    BezgelorWorld.Quest.ScanSteps.all()
    :ok
  end

  @scientist 2
  @exile 167
  @dominion 166
  @friendly_to_all 219

  @farside 1421
  @raven 38_112
  @raven_at {1965.0, -924.0, -1774.0}
  @domesticate 43_453

  defp zone_of(world),
    do:
      start_zone(
        world_id: world,
        instance_id: 846_000 + System.unique_integer([:positive]),
        scripts: nil
      )

  defp scientist(zone, place, id, opts) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    connection = Keyword.get_lazy(opts, :connection, &connection/0)

    guid =
      enter(zone, connection,
        id: id,
        position: place,
        health: 100_000,
        character: [
          active_path: @scientist,
          world_zone_id: Keyword.fetch!(opts, :zone_id),
          faction_id: Keyword.get(opts, :faction, @exile),
          level: Keyword.get(opts, :level, 33)
        ]
      )

    # (What else lives there would cut a scan short.)
    if Keyword.get(opts, :god, true) do
      GodMode.set(guid, true)
      on_exit(fn -> GodMode.set(guid, false) end)
    end

    guid
  end

  # The nearest unit of `creature`, which the client of `guid` has from now on.
  defp unit_near(zone, guid, creature, place, range \\ 40.0) do
    found =
      eventually(fn -> zone |> creatures_of(creature, place, range) |> List.first() end, 10_000)

    assert found, "no #{creature} near #{inspect(place)}"
    CreatureViewers.add(found.entity.guid, info(zone, guid).connection)
    found.entity.guid
  end

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))

  defp info(zone, guid), do: state(zone).player_info[guid]
  defp creature(zone, guid), do: state(zone).zone_creatures.creatures[guid]

  defp spells_on(auras), do: for({_, aura} <- auras || %{}, uniq: true, do: aura.spell4_id)
  defp spells_on_player(zone, guid), do: zone |> info(guid) |> Map.get(:auras) |> spells_on()
  defp spells_on_unit(zone, guid), do: zone |> creature(guid) |> Map.get(:auras) |> spells_on()

  # Every unit scanned by `guid`, as the zone keeps it.
  defp scanned?(zone, guid, unit), do: unit in Map.get(state(zone).path_hooks.scanned, guid, [])

  defp call_scanbot(zone, guid) do
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    await_packet(:server_path_scientist_scanbot_state, 30_000)
  end

  # Scan `unit` to the end; answers the packets the scientist got meanwhile.
  defp scan(zone, guid, unit) do
    Instance.set_target(zone, guid, unit)
    presser = hold_scan(zone, guid)
    assert eventually(fn -> scanned?(zone, guid, unit) end, 40_000), "the scan did not end"
    release_scan(presser)
    packets_so_far(zone, guid)
  end

  # The casters of `spell` among `packets` (ServerSpellStart: cast id u32, spell, root and parent of 18 bits, caster).
  defp casters(packets, spell) do
    for {:server_spell_start, data} <- packets,
        {:ok, [_cast, ^spell, _root, _parent, caster]} <- [read(data, [32, 18, 18, 18, 32])],
        do: caster
  end

  defp read(data, sizes) do
    {values, _} =
      Enum.map_reduce(sizes, PacketReader.new(data), fn bits, r ->
        {:ok, v, r} = PacketReader.read_bits(r, bits)
        {v, r}
      end)

    {:ok, values}
  end

  defp come_back({world, instance} = zone, unit) do
    send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, unit})
    creature(zone, unit)
  end

  # (170 and 171 are the two sides, 233 one of the forest's own factions)
  for {side, faction, enemy} <- [{"an Exile", @exile, 170}, {"a Dominion", @dominion, 171}] do
    test "#{side} who scans a Timber Raven keeps the own faction, and the raven leaves" do
      zone = zone_of(@farside)
      id = 9_144_350 + unquote(faction)
      guid = scientist(zone, @raven_at, id, faction: unquote(faction), zone_id: 936)
      raven = unit_near(zone, guid, @raven, @raven_at)
      own = creature(zone, raven)
      call_scanbot(zone, guid)
      packets = scan(zone, guid, raven)

      # The scientist: its enemies are still its enemies, no other faction is told to its client, no aura.
      seen_as = PlayerAuras.faction(info(zone, guid)) || unquote(faction)

      assert {unquote(enemy), :hostile} ==
               {unquote(enemy), Faction.client_disposition(seen_as, unquote(enemy))}

      assert Faction.client_disposition(seen_as, 233) == :neutral
      told = for {:server_entity_faction, <<unit::little-32, _::bits>>} <- packets, do: unit
      refute guid in told
      refute @domesticate in spells_on_player(zone, guid)
      assert casters(packets, @domesticate) == [raven]

      # The raven: gone (DespawnUnit, 250 ms), and back in its next life as it was, to be hunted by anyone.
      assert eventually(fn -> creature(zone, raven)[:despawned] end, 2_000),
             "the raven is still there"

      back = come_back(zone, raven)
      refute back[:despawned]
      assert spells_on_unit(zone, raven) == []
      assert back.entity.faction == own.entity.faction

      assert Map.take(back.spawn_def, [:faction1, :faction2]) ==
               Map.take(own.spawn_def, [:faction1, :faction2])

      damage(zone, raven, guid, 10_000_000)
      assert eventually(fn -> creature(zone, raven).ai.state == :dead end, 5_000)
      refute creature(zone, raven)[:despawned]
    end
  end

  test "a raven two scientists scan counts for both, and one in a fight leaves it" do
    zone = zone_of(@farside)
    first = scientist(zone, @raven_at, 9_144_361, zone_id: 936)
    call_scanbot(zone, first)
    quiet = spawn_link(fn -> Process.sleep(:infinity) end)
    second = scientist(zone, @raven_at, 9_144_362, zone_id: 936, connection: quiet)
    Instance.path_mission(zone, second, {:request_scanbot, 1})
    raven = unit_near(zone, first, @raven, @raven_at)
    damage(zone, raven, first, 1)
    assert eventually(fn -> creature(zone, raven).ai.state == :combat end, 5_000)
    for guid <- [first, second], do: Instance.set_target(zone, guid, raven)
    assert eventually(fn -> Enum.all?([first, second], &ready?(zone, &1)) end, 30_000)

    pressers = for guid <- [first, second], do: hold_scan(zone, guid)
    assert eventually(fn -> Enum.all?([first, second], &scanned?(zone, &1, raven)) end, 40_000)
    Enum.each(pressers, &release_scan/1)

    for guid <- [first, second] do
      refute @domesticate in spells_on_player(zone, guid)
      assert PlayerAuras.faction(info(zone, guid)) == nil
    end

    assert eventually(fn -> creature(zone, raven)[:despawned] end, 2_000)
    back = come_back(zone, raven)
    assert back.ai.state != :combat
    assert back.entity.health == back.entity.max_health
    assert spells_on_unit(zone, raven) == []
  end

  test "a raven that dies while it is scanned casts nothing, and is itself in its next life" do
    zone = zone_of(@farside)
    guid = scientist(zone, @raven_at, 9_144_363, zone_id: 936)
    raven = unit_near(zone, guid, @raven, @raven_at)
    call_scanbot(zone, guid)
    Instance.set_target(zone, guid, raven)
    presser = hold_scan(zone, guid)

    assert eventually(fn -> state(zone).path_hooks.scanbots[guid].scan end, 20_000),
           "no scan began"

    release_scan(presser)
    damage(zone, raven, guid, 10_000_000)
    assert creature(zone, raven).ai.state == :dead
    assert eventually(fn -> scanned?(zone, guid, raven) end, 10_000), "the scan did not end"

    assert casters(packets_so_far(zone, guid), @domesticate) == []
    refute @domesticate in spells_on_player(zone, guid)
    come_back(zone, raven)
    assert spells_on_unit(zone, raven) == []
  end

  defp ready?(zone, guid), do: match?(%{}, state(zone).path_hooks.scanbots[guid])

  test "a hacked battlebot fights for the Dominion, not the scientist (Crimson Isle, 1057)" do
    at = {-7474.522, -953.8856, -1135.639}
    zone = zone_of(870)
    guid = scientist(zone, at, 9_144_371, faction: @dominion, level: 5, zone_id: 622)
    bot = unit_near(zone, guid, 38_162, at, 5.0)
    assert creature(zone, bot).spawn_def[:faction2] == @friendly_to_all
    call_scanbot(zone, guid)
    packets = scan(zone, guid, bot)

    assert casters(packets, 30_955) == [bot]
    # (a cast of 5 s)
    assert eventually(fn -> spells_on_unit(zone, bot) == [30_955] end, 8_000)
    assert %{faction1: 170, faction2: 170} = creature(zone, bot).spawn_def
    assert PlayerAuras.faction(info(zone, guid)) == nil
    refute 30_955 in spells_on_player(zone, guid)
  end

  test "the bot hack disorients the bot, not the scientist (Malgrave, 1937)" do
    at = {1557.097, -1019.601, 4009.79}
    zone = zone_of(1061)
    guid = scientist(zone, at, 9_144_372, level: 35, zone_id: 377)
    bot = unit_near(zone, guid, 34_732, at, 10.0)
    call_scanbot(zone, guid)
    packets = scan(zone, guid, bot)

    assert casters(packets, 42_566) == [bot]
    # (its Proxy row casts the hack, 42563, in one scan of ten: dataBits03 0.1)
    assert casters(packets, 42_563) -- [bot] == []
    refute 42_563 in spells_on_player(zone, guid)
  end

  test "an Eldan construct loses its shield, the scientist keeps the own (Malgrave, 1950)" do
    at = {2803.983, -1007.249, 4402.751}
    zone = zone_of(1061)
    guid = scientist(zone, at, 9_144_373, level: 35, zone_id: 377)
    construct = unit_near(zone, guid, 34_739, at, 10.0)
    call_scanbot(zone, guid)
    packets = scan(zone, guid, construct)

    assert casters(packets, 40_607) == [construct]
    refute 40_607 in spells_on_player(zone, guid)
  end

  test "a loftite crystal still breaks, by its own spell's row for the target (Algoroc, 218)" do
    at = {3771.566, -1016.036, -4575.585}
    zone = zone_of(51)
    guid = scientist(zone, at, 9_144_374, level: 8, zone_id: 13)
    crystal = unit_near(zone, guid, 13_369, at, 5.0)
    call_scanbot(zone, guid)
    packets = scan(zone, guid, crystal)

    assert casters(packets, 47_044) == [crystal]
    refute 47_044 in spells_on_player(zone, guid)

    assert eventually(fn -> creature(zone, crystal)[:despawned] end, 2_000),
           "the crystal is still there"
  end

  test "a dead Buzzbing's pheromones are the Buzzbing's (Galeras, 707)" do
    at = {6437.955, -926.6171, -2486.508}
    zone = zone_of(51)
    guid = scientist(zone, at, 9_144_375, level: 20, zone_id: 29)
    buzzbing = unit_near(zone, guid, 17_086, at, 5.0)
    call_scanbot(zone, guid)
    packets = scan(zone, guid, buzzbing)

    assert casters(packets, 28_779) == [buzzbing]
    refute 28_779 in spells_on_player(zone, guid)
  end

  test "a lore target's own spell is the scientist's: the Eldan Statue infuses who scans it (Northern Wilds)" do
    at = {4579.226, -669.0076, -5776.649}
    zone = zone_of(426)
    guid = scientist(zone, at, 9_144_376, level: 8, zone_id: 597)
    statue = unit_near(zone, guid, 37_219, at, 5.0)
    call_scanbot(zone, guid)
    Instance.set_target(zone, guid, statue)
    presser = hold_scan(zone, guid)

    # "Eldan Infusion", aimed at its own caster and with a row for it, as the raven's (`Path.LoreScans`). (The statue can
    # be scanned again: the zone does not keep it as scanned.)
    start = await_spell_start(49_501, 40_000)
    release_scan(presser)
    assert casters([{:server_spell_start, start}], 49_501) == [guid]
  end

  # The scan spells the scanned unit casts, as Spell4Effects and Spell4TargetMechanics give them: aimed at
  # themselves (target type 0), with a row for the caster.
  @units_own [
               27_890,
               28_779,
               30_556,
               30_955,
               40_607,
               41_351,
               41_451,
               42_377,
               42_566,
               42_582,
               42_756,
               42_785
             ] ++
               [
                 43_242,
                 43_453,
                 46_114,
                 46_115,
                 46_156,
                 46_169,
                 46_254,
                 46_336,
                 47_008,
                 47_044,
                 47_232,
                 47_307
               ] ++
               [
                 47_882,
                 48_043,
                 48_471,
                 49_878,
                 54_312,
                 54_346,
                 56_842,
                 63_681,
                 70_524,
                 71_844,
                 74_837
               ]

  test "every scan mission's spell: who casts it, and at whom" do
    spells =
      for row <- BezgelorData.Store.list(:path_missions),
          row.pathTypeEnum == @scientist,
          spell = Scientist.scan_buff(row),
          uniq: true,
          do: spell

    assert Enum.sort(
             for s <- spells, {:unit, _, _} <- [Scientist.buff_cast(s, :me, :unit)], do: s
           ) == @units_own

    # The unit's own spells for its target only are the scientist's, at the unit; the rest at the scientist.
    for spell <- [31_063, 35_152, 63_671],
        do: assert(Scientist.buff_cast(spell, :me, :unit) == {:me, spell, :unit})

    for spell <- [26_247, 28_762, 46_977],
        do: assert(Scientist.buff_cast(spell, :me, :unit) == {:me, spell, :me})

    assert Scientist.buff_cast(34_686, :me, :unit) == {:me, 34_687, :me}
  end
end
