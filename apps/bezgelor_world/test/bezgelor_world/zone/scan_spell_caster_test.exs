defmodule BezgelorWorld.Zone.ScanSpellCasterTest do
  @moduledoc """
  Who casts the spell a scan sets off (PathScientistCreatureInfo.spell4IdBuff00).

  A Scientist who scanned a Timber Raven in Farside ("BIOLOGY: Timber Raven", mission 2226) was Friendly To All
  (Faction2 219) from then on, and saw every enemy as a friend: "Domesticate Timber Raven" (Spell4 43453) sets the
  faction of its caster with no end, and the zone cast it as the scientist. The live game casts such a spell as the
  scanned unit: in a recording of "ANALYSIS: Repurposed Bots" (1057) the scanned bot is a "Hacked Battlebot" from then
  on, its spell's rows for the caster (docs/design/designed-values.md, "Who casts a scan's spell").

  The spells for the units round their caster are the scanned unit's too. "BOTANY: Farside Fiera Flowers" (2216): the
  flower burns everyone within 3 m from the beam's first moment (recordings: 2216, 1517, 1518, 1048, 777, 782, 779).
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
      # (it takes the raven away, so it waits for the scan's end)
      assert packets |> beam() |> elem(1) < begins(packets, @domesticate)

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
    # (the recording: the beam at 4:02.3, "Hacked Battlebot" from 4:07.3 on)
    begins_with_beam(packets, 30_955)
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

  # -- the spells for the units round their caster ------------------------------------------------------------------

  # The cast that shows a scan, the beam (`Scientist.scan_visual_spell/0`).
  @beam 45_403

  # Where among `packets` a cast of `spell` begins, and where the scan's beam does and ends.
  defp begins(packets, spell), do: Enum.find_index(packets, &(casters([&1], spell) != []))

  defp beam(packets) do
    first = begins(packets, @beam)
    assert first, "no beam"
    {_, <<id::little-32, _::binary>>} = Enum.at(packets, first)
    {first, Enum.find_index(packets, &match?({:server_spell_finish, <<^id::little-32>>}, &1))}
  end

  defp begins_with_beam(packets, spell) do
    {first, last} = beam(packets)
    begun = begins(packets, spell)
    assert begun, "no cast of #{spell}"

    assert first < begun and begun < last,
           "#{spell} begins at #{begun}, the beam lasts from #{first} to #{last}"
  end

  # Another player near by, whose client keeps quiet: `{guid, connection}`.
  defp bystander(zone, place, id, opts) do
    quiet = spawn_link(fn -> Process.sleep(:infinity) end)
    scientist(zone, place, id, [connection: quiet] ++ opts)
  end

  defp beside({x, y, z}, dx, dz \\ 0.0), do: {x + dx, y, z + dz}
  defp health(zone, guid), do: state(zone).entities[guid].health
  defp mission(zone, guid, id), do: info(zone, guid).path.missions[id]
  defp counted?(zone, guid, id), do: (mission(zone, guid, id)[:objective_flags] || 0) > 0
  defp run_of(zone, guid), do: get_in(state(zone).path_hooks.scanbots, [guid, :scan])

  # The scan of `unit` up to its beam.
  defp to_the_beam(zone, guid, unit) do
    Instance.set_target(zone, guid, unit)
    presser = hold_scan(zone, guid)
    assert eventually(fn -> match?(%{beam: {_, _, _}}, run_of(zone, guid)) end, 20_000), "no beam"
    release_scan(presser)
  end

  # Cast `spell` as the creature `unit`, with no scan.
  defp cast_by({world, instance}, unit, spell, more \\ %{}) do
    request = Map.merge(%{spell4_id: spell, target_id: unit, user_initiated: false}, more)

    send(
      GenServer.whereis(Instance.via_tuple(world, instance)),
      {:creature_delayed_cast, unit, request}
    )
  end

  @flower_at {2098.0, -932.5, -1248.0}
  @burst 41_352
  test "a Fiera Flower burns who stands within 3 m, from the beam on, and is no enemy for it (Farside, 2216)" do
    zone = zone_of(@farside)
    guid = scientist(zone, beside(@flower_at, 1.5), 9_144_401, zone_id: 936, god: false)

    dominion =
      bystander(zone, beside(@flower_at, -1.5), 9_144_402,
        zone_id: 936,
        god: false,
        faction: @dominion
      )

    outside = bystander(zone, beside(@flower_at, 0.0, 8.0), 9_144_403, zone_id: 936, god: false)
    flower = unit_near(zone, guid, 39_200, @flower_at, 5.0)
    # (the health of their level, as the zone gives it)
    full = health(zone, guid)
    assert full == health(zone, outside)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, flower)

    for {who, them} <- [{"the scientist", guid}, {"a Dominion beside the flower", dominion}],
        do:
          assert(
            eventually(fn -> health(zone, them) < full end, 3_000),
            "#{who} is not burned"
          )

    assert eventually(fn -> scanned?(zone, guid, flower) end, 10_000)
    packets = packets_so_far(zone, guid)
    begins_with_beam(packets, 41_351)
    assert casters(packets, 41_351) == [flower]
    assert casters(packets, @burst) |> Enum.uniq() == [flower]
    assert health(zone, outside) == full

    # A plant that defends itself is in no fight, and neither is who it burned.
    refute creature(zone, flower).ai.state == :combat
    for them <- [guid, dominion], do: refute(MapSet.member?(state(zone).players_in_combat, them))
  end

  @eggs_at {3609.0, -732.75, -5967.0}
  # (beside the egg the beam begins at once; from 22 m the bot has to fly there first, and the scan ends before the egg goes)
  for {name, metres, held_ms} <- [
        {"gone before the scan's end", 2.0, 2_000},
        {"scanned from afar", 22.0, 0}
      ] do
    test "Medusa Eggs count for their mission, #{name} (Farside, 1585)" do
      zone = zone_of(@farside)
      id = 9_144_410 + unquote(held_ms)
      guid = scientist(zone, beside(@eggs_at, unquote(metres)), id, zone_id: 936)
      eggs = unit_near(zone, guid, 29_030, @eggs_at, 5.0)
      call_scanbot(zone, guid)
      assert mission(zone, guid, 1585)[:objective_flags] in [nil, 0]
      to_the_beam(zone, guid, eggs)
      hold_open(zone, guid, unquote(held_ms))

      if unquote(held_ms) > 0 do
        assert eventually(fn -> creature(zone, eggs)[:despawned] end, 5_000),
               "the eggs are still there"

        assert run_of(zone, guid), "the scan is over already"
      end

      assert eventually(fn -> scanned?(zone, guid, eggs) end, 10_000), "the scan did not end"
      packets = packets_so_far(zone, guid)
      assert counted?(zone, guid, 1585), "the scan does not count for 1585"
      assert casters(packets, 33_645) == [eggs]

      assert eventually(fn -> creature(zone, eggs)[:despawned] end, 5_000),
             "the eggs are still there"
    end
  end

  @vent_at {4064.0, -922.5, -1199.0}
  @pressure 41_478
  # (within 10 m, one unit alone gets it, the nearest: Spell4AoeTargetConstraints 1; the bot hovers up to 4.5 m away)
  test "a Primal Vent's gas is the scientist's, not the nearer scanbot's or Sand Runt's (Farside, 2254)" do
    zone = zone_of(@farside)
    guid = scientist(zone, beside(@vent_at, 9.0), 9_144_450, zone_id: 936)
    vent = unit_near(zone, guid, 39_363, @vent_at, 5.0)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, vent)
    bot = state(zone).path_hooks.scanbots[guid].unit
    assert BezgelorWorld.Interaction.distance(creature(zone, bot).entity.position, @vent_at) < 8.0

    assert eventually(fn -> casting(zone, vent) == [] end, 3_000)

    took =
      for {_, c} <- state(zone).zone_creatures.creatures,
          @pressure in spells_on(c[:auras]),
          do: c.entity.creature_id

    assert took == [], "taken by the creatures #{inspect(took)}"
    assert @pressure in spells_on_player(zone, guid)
  end

  # Let the running scan of `guid` last `ms` longer.
  defp hold_open(_zone, _guid, 0), do: :ok

  defp hold_open({world, instance}, guid, ms) do
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      update_in(state.path_hooks.scanbots[guid].scan.done_at, &(&1 + ms))
    end)
  end

  @egg_at {-752.4224, -916.3212, -3957.056}
  test "a Barkblight Egg hatches with a gas that hurts and slows the scientist beside it (Everstar Grove, 1517)" do
    zone = zone_of(990)
    guid = scientist(zone, beside(@egg_at, 2.0), 9_144_420, zone_id: 1421, level: 4, god: false)
    egg = unit_near(zone, guid, 28_317, @egg_at, 5.0)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, egg)

    # (the gas: a damage of 10 s, of its row 178548, and a Snare)
    gas = fn -> for {_, %{spell4_id: 70_406} = aura} <- info(zone, guid).auras, do: aura end

    assert eventually(fn -> Enum.any?(gas.(), & &1[:periodic]) end, 8_000),
           "no gas on the scientist"

    assert Enum.any?(gas.(), &(&1[:cc_state] == 21))

    # (due 5 s after the beam; it waits up to 5 s more for the gas on the player, as any unit that leaves)
    assert eventually(fn -> creature(zone, egg)[:despawned] end, 12_000), "the egg is still there"
    packets = packets_so_far(zone, guid)
    begins_with_beam(packets, 46_977)
    assert casters(packets, 46_977) == [egg]
  end

  @mauler 61_867
  # (one that stands still: the others walk their rounds)
  @mauler_at {5597.068, -932.5452, -481.9167}
  @strength 39_017
  test "a hostile Mauler's strength is for who stands in its circle, of either side (Whitevale, 777)" do
    zone = zone_of(51)
    guid = scientist(zone, beside(@mauler_at, 10.0), 9_144_431, zone_id: 1100)

    dominion =
      bystander(zone, beside(@mauler_at, -10.0), 9_144_432, zone_id: 1100, faction: @dominion)

    outside = bystander(zone, beside(@mauler_at, 0.0, 24.0), 9_144_433, zone_id: 1100)
    mauler = unit_near(zone, guid, @mauler, @mauler_at, 5.0)
    assert Faction.can_attack?(@exile, creature(zone, mauler).entity.faction)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, mauler)

    for {who, them} <- [{"the scientist", guid}, {"a Dominion in the circle", dominion}],
        do:
          assert(
            eventually(fn -> @strength in spells_on_player(zone, them) end, 5_000),
            "#{who} got nothing"
          )

    refute @strength in spells_on_player(zone, outside)
    refute @strength in spells_on_unit(zone, mauler)
    packets = packets_so_far(zone, guid)
    begins_with_beam(packets, @strength)
    assert casters(packets, @strength) == [mauler]
  end

  test "a hostile beast's spell for allies helps a player in a scan only, not in a fight" do
    zone = zone_of(51)
    guid = scientist(zone, beside(@mauler_at, 10.0), 9_144_434, zone_id: 1100)
    mauler = unit_near(zone, guid, @mauler, @mauler_at, 5.0)
    damage(zone, mauler, guid, 1)
    assert eventually(fn -> creature(zone, mauler).ai.state == :combat end, 5_000)

    cast_by(zone, mauler, @strength)
    await_spell_start(@strength)
    # (a cast of 3 s)
    assert eventually(fn -> casting(zone, mauler) == [] end, 6_000)
    refute @strength in spells_on_player(zone, guid)

    cast_by(zone, mauler, @strength, %{made_for: guid})
    assert eventually(fn -> @strength in spells_on_player(zone, guid) end, 6_000)
  end

  defp casting(zone, unit) do
    caster = state(zone).creature_casters[unit]
    for {_, cast} <- (caster && caster.pending) || %{}, do: cast.spell4.id
  end

  @boulderback 19_874
  @boulderback_at {4691.656, -935.9012, -217.0503}
  @coated 39_023
  test "a spell with no circle reaches the scientist where they stand, once a visit (Whitevale, 779)" do
    zone = zone_of(51)
    guid = scientist(zone, beside(@boulderback_at, 18.0), 9_144_441, zone_id: 1100)
    beast = unit_near(zone, guid, @boulderback, @boulderback_at, 5.0)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, beast)
    assert eventually(fn -> @coated in spells_on_player(zone, guid) end, 2_000)

    # Broken off: the bot is sent away, and called and set on the same unit again.
    Instance.path_mission(zone, guid, :dismiss_scanbot)
    assert eventually(fn -> state(zone).path_hooks.scanbots[guid] == nil end, 5_000)
    refute scanned?(zone, guid, beast)
    assert packets_so_far(zone, guid) |> casters(@coated) == [beast]

    call_scanbot(zone, guid)
    packets = scan(zone, guid, beast)
    beam(packets)
    assert casters(packets, @coated) == []
    assert mission(zone, guid, 779).objective_flags > 0
  end

  test "a mission that somebody else's count ends while it is scanned casts its spell once (Whitevale, 779)" do
    zone = {_, _} = zone_of(51)
    guid = scientist(zone, beside(@boulderback_at, 5.0), 9_144_442, zone_id: 1100)
    beast = unit_near(zone, guid, @boulderback, @boulderback_at, 5.0)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, beast)
    assert {:ok, _} = Instance.path_admin(zone, 9_144_442, {:complete_mission, 779})
    assert mission(zone, guid, 779).completed
    assert eventually(fn -> scanned?(zone, guid, beast) end, 10_000), "the scan did not end"
    assert packets_so_far(zone, guid) |> casters(@coated) == [beast]
  end

  test "a scan whose bot never comes near enough for a beam gives its spell at its end" do
    zone = {world, instance} = zone_of(51)
    guid = scientist(zone, beside(@boulderback_at, 5.0), 9_144_443, zone_id: 1100)
    beast = unit_near(zone, guid, @boulderback, @boulderback_at, 5.0)
    call_scanbot(zone, guid)

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      update_in(state.path_hooks.scanbots[guid].profile, &Map.put(&1, :scanAOERange, 0.001))
    end)

    packets = scan(zone, guid, beast)
    assert begins(packets, @beam) == nil
    assert casters(packets, @coated) == [beast]
    assert eventually(fn -> @coated in spells_on_player(zone, guid) end, 2_000)
  end

  test "a beast killed between the beam and the end of its cast gives nothing, and the scan counts (777)" do
    zone = zone_of(51)
    guid = scientist(zone, beside(@mauler_at, 10.0), 9_144_435, zone_id: 1100)
    mauler = unit_near(zone, guid, @mauler, @mauler_at, 5.0)
    call_scanbot(zone, guid)
    to_the_beam(zone, guid, mauler)
    assert casting(zone, mauler) == [@strength]
    damage(zone, mauler, guid, 10_000_000)
    assert creature(zone, mauler).ai.state == :dead
    assert eventually(fn -> scanned?(zone, guid, mauler) end, 10_000), "the scan did not end"
    # (past the cast's 3 s)
    assert casting(zone, mauler) == []
    refute @strength in spells_on_player(zone, guid)
    assert packets_so_far(zone, guid) |> casters(@strength) == [mauler]
    assert counted?(zone, guid, 777), "the scan does not count for 777"
  end

  # As Spell4Effects and Spell4TargetMechanics give them: for the units round their caster (target type 2), with a circle
  # (or a cone) of their own, and with none.
  @round_the_unit [
    28_006,
    28_032,
    28_762,
    29_862,
    30_902,
    31_075,
    33_645,
    39_017,
    39_021,
    39_865,
    41_124,
    41_478,
    41_514,
    42_194,
    43_021,
    46_977,
    47_336,
    52_527,
    58_420,
    63_565,
    64_930
  ]
  @at_the_scientist [32_106, 32_117, 37_370, 38_042, 38_044, 39_023, 70_868, 80_184]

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

    by = Enum.group_by(spells, &(&1 |> Scientist.buff_cast(:me, :unit) |> Tuple.delete_at(1)))
    assert Enum.sort(by[{:unit, :unit}]) == Enum.sort(@units_own ++ @round_the_unit)
    assert Enum.sort(by[{:unit, :me}]) == @at_the_scientist

    # The unit's own spells for its target only are the scientist's, at the unit; the rest at the scientist.
    for spell <- [31_063, 35_152, 63_671],
        do: assert(Scientist.buff_cast(spell, :me, :unit) == {:me, spell, :unit})

    for spell <- [26_247, 28_027, 70_995],
        do: assert(Scientist.buff_cast(spell, :me, :unit) == {:me, spell, :me})

    assert Scientist.buff_cast(34_686, :me, :unit) == {:me, 34_687, :me}

    # The ones that take their unit away at once begin at the scan's end, not with its beam.
    assert Enum.sort(Enum.filter(spells, &Scientist.takes_unit_away?/1)) == [
             41_451,
             43_021,
             43_453,
             47_044,
             70_524
           ]
  end

  test "no unit gives two scan spells to one player: no two missions of a side with a spell count it" do
    counted =
      for row <- BezgelorData.Store.list(:path_missions),
          row.pathTypeEnum == @scientist,
          spell = Scientist.scan_buff(row),
          creature <- Scientist.targets(row),
          side <-
            if(row.pathMissionFactionEnum == 0, do: [1, 2], else: [row.pathMissionFactionEnum]),
          do: {{creature, side}, {row.id, spell}}

    assert length(counted) > 100

    twice =
      for {unit, l} <- Enum.group_by(counted, &elem(&1, 0), &elem(&1, 1)),
          length(Enum.uniq(l)) > 1,
          do: {unit, l}

    assert twice == []
  end
end
