defmodule BezgelorWorld.Script.DatascapeTest.Pair do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx), do: [{:spawn, creature_id, position, tag: creature_id, level: 50, faction: 691}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.DatascapeTest do
  @moduledoc """
  The Datascape (world 1333): the data (every boss, miniboss, unit and trash kit
  labelled and bound; Level 1 facts: entrances, the weekly lockout of bosses and
  minibosses, event 157) and the encounter scripts in a real raid instance with
  the client oracle on every packet (`BezgelorWorld.ScriptCase`). Long timers are
  fired through `fire/5` (the hook the timer would call); spells, targets and
  thresholds are the JSON's and the modules'.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Context, Encounter, Registry}
  alias BezgelorWorld.Scripts.Datascape, as: Raid
  alias BezgelorWorld.Spell.{Caster, TelegraphRows, Unit}
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat}

  alias BezgelorWorld.Scripts.Datascape.{
    Avatus,
    ElementalGuardian,
    Gloomclaw,
    LimboInfomatrix,
    MaelstromAuthority,
    SystemDaemons,
    VolatilityLattice
  }

  @world 1333
  @sturdy 100_000_000
  @kick 38_017

  @null 30_495
  @binary 30_496
  @maelstrom 30_497
  @gloomclaw 30_498
  @avatus 30_505
  @wdb 48_213
  @keeper 48_041

  @null_at {133.2, -225.9, -140.0}
  @binary_at {133.2, -225.9, -209.0}
  @maelstrom_at {7367.54, -250.0, -13_011.72}
  @gloomclaw_at {4311.71, -569.47, -16_753.93}
  @limbo_at {-9805.4, -462.0, -16_409.1}
  @lattice_at {16_801.0, -357.0, -17_825.0}
  @avatus_at {618.0, -196.0, -174.0}

  defp doc, do: Instances.for_world(@world)
  defp labelled?(provenance), do: provenance in ~w(derived reference guess)

  defp assert_near({ax, ay, az}, {bx, by, bz}),
    do: assert(abs(ax - bx) < 0.001 and abs(ay - by) < 0.001 and abs(az - bz) < 0.001, "#{inspect({ax, ay, az})} is not #{inspect({bx, by, bz})}")

  # -- the data --------------------------------------------------------------------------------

  describe "the data" do
    test "seven boss rooms, three pairs, thirteen minibosses, the units and every trash kit have a labelled script bound to their creature" do
      ids = Enum.map(doc()["encounters"], & &1["id"])
      assert Enum.take(ids, 9) == ~w(system_daemons maelstrom_authority gloomclaw volatility_lattice avatus limbo_infomatrix pair_alpha pair_beta pair_delta)
      assert length(ids) == 22

      for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} provenance"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""

        for id <- Map.values(e["creature_id"]) do
          assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} (#{e["id"]}) bound once"
          assert module == Encounter or String.starts_with?(inspect(module), "BezgelorWorld.Scripts.Datascape")
        end

        for p <- e["script"]["encounter"]["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        phase_ids = Enum.map(e["script"]["encounter"]["phases"], & &1["id"])

        for a <- e["script"]["encounter"]["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} #{a["name"]}"
          for ph <- a["phases"] || [], do: assert(ph in phase_ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end

      # Limbo and the pairs have no creature of their own to save them: the map script does
      for id <- ~w(limbo_infomatrix pair_alpha pair_beta pair_delta) do
        e = Enum.find(doc()["encounters"], &(&1["id"] == id))
        refute Map.has_key?(e, "creature_id"), id
        assert is_binary(e["saved_by"])
      end
    end

    test "every spell a script casts exists in the client data" do
      spells =
        for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"], a <- e["script"]["encounter"]["abilities"], a["spell4_id"], do: a["spell4_id"]

      module_spells = [
        43_377, 43_370, 43_011, 43_012, 43_339, 43_002, 43_583, 43_889, 43_478, 43_477, 70_430,
        45_503, 45_104, 44_525, 65_240,
        46_355, 46_356, 72_996, 46_408, 46_364,
        44_171, 44_281, 45_362,
        69_485, 47_012, 47_023, 46_870, 47_161,
        78_363, 78_370, 78_371, 46_307,
        46_047, 46_066, 45_779
      ]

      for id <- Enum.uniq(spells ++ module_spells), do: assert({:ok, _} = BezgelorData.Store.get(:spells, id), "Spell4 #{id}")
    end

    test "the creatures the scripts spawn exist" do
      for id <- [43_024, 43_036, 43_504, 43_081, 45_451, 45_452, 45_453, 48_058, 48_096, 48_283, 44_566, 45_620, 44_569, 44_568, 44_563, 48_439, 48_771, 48_483,
                 30_499, 30_500, 30_501, 30_502, 30_503, 30_504, 48_977, 47_771, 32_378, 46_267, 32_272, 46_268, 46_266, 65_631, 65_632, 65_316, 59_189] do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "Creature2 #{id}"
      end
    end

    test "Level 1: entrance portal in Western Grimvault, start, exit portal, a weekly raid lockout that any boss or miniboss kill saves" do
      assert {:ok, %{direction: :enter, world_id: @world}} = BezgelorWorld.Instances.portal(59_189)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(65_316)
      assert %{position: {x, y, z}, world_location_id: 19_279} = Instances.start(doc())
      assert_in_delta x, 0.0, 0.1
      assert_in_delta y, 32.1, 0.1
      assert_in_delta z, 0.0, 0.1
      assert %{world_id: 1061} = Instances.open_world_entrance(doc())
      assert Instances.lockout_period(doc()) == :weekly
      assert Instances.max_players(doc()) == 20

      saves = Instances.encounter_creatures(doc())
      # System Daemons (both), Maelstrom, Gloomclaw, the Lattice's Avatus, Avatus, and the minibosses
      for id <- [@null, @binary, @maelstrom, @gloomclaw, @wdb, @avatus, 31_667, 31_885, 48_168, 48_171, 31_677, 31_674, 48_295, 48_916, 48_917, 48_177, 49_985, 48_065, 48_374] do
        assert Map.has_key?(saves, id), "#{id} saves the lockout"
      end

      assert saves[@binary] == "system_daemons"
      # the guardians and the Keepers are saved by the map script (the room, the pair)
      for id <- [30_499, 30_500, 30_501, 30_502, @keeper], do: refute(Map.has_key?(saves, id), "#{id}")

      for id <- [@null, @maelstrom, @gloomclaw, @avatus], do: assert(%{tier: :raid_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 50), "creature #{id}")
    end

    # 45222 and 45119 are only the hits of the cannons' Shock Bola and Energized Shrapnel: by themselves they have no warning.
    test "no script of the raid casts the cannons' two hits by themselves; the cannon keeps its other two attacks" do
      scripted = Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"]
      spells = fn e -> for a <- e["script"]["encounter"]["abilities"], do: a["spell4_id"] end
      for hit <- [45_222, 45_119], do: refute(Enum.any?(scripted, &(hit in spells.(&1))), "#{hit}")
      assert spells.(Enum.find(doc()["units"], &(&1["id"] == "lateral_shot_cannon"))) == [45_113, 45_265]
    end

    test "event 157: the raid's order (Daemons, the three pairs, the datacores, Avatus), bonus objectives and credit" do
      d = Definitions.get(157)
      assert d.scope == :instance
      assert d.sequence == [[385], [395, 396, 397], [398], [399]]
      assert 390 in d.bonus and 2503 in d.bonus and 2583 in d.bonus and 2506 in d.bonus
      assert %{kill: [@avatus]} = d.credit[399]
      assert %{kill: [@null]} = d.credit[385]
    end

    # The hit of the Incineration Beam (71467) comes from a cast of 6.5 s (71436) that is not built: alone it has no warning.
    # Conflagration's fire (47664) comes from 47663 in circles drawn before (72275): alone it has no warning either.
    test "no script of the raid casts the hit of the Incineration Beam or Conflagration's fire by itself; the Warmongers keep their other two" do
      scripted = Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"]
      spells = fn e -> for a <- e["script"]["encounter"]["abilities"], do: a["spell4_id"] end
      for hit <- [71_467, 47_664], do: refute(Enum.any?(scripted, &(hit in spells.(&1))), "#{hit}")

      for id <- ~w(warmonger_agratha warmonger_chuna warmonger_talarii) do
        assert spells.(Enum.find(doc()["encounters"], &(&1["id"] == id))) == [71_369, 47_667], id
      end
    end

    test "the tuning holds for both keys of the raid's one difficulty; health is the original game's" do
      for e <- Enum.filter(doc()["encounters"], & &1["script"]) do
        t = e["script"]["encounter"]["tuning"]
        assert t["normal"] == t["veteran"], e["id"]
        assert is_integer(t["normal"]["health"]), e["id"]
      end

      avatus = Enum.find(doc()["encounters"], &(&1["id"] == "avatus"))
      # Jabbithole (archived): 72,000,016 at level 50 (the corrected formula gives 72,000,014)
      assert avatus["script"]["encounter"]["tuning"]["normal"]["health"] == 72_000_016

      for {id, health} <- [{"gloomclaw", 21_000_014}, {"maelstrom_authority", 28_350_000}] do
        boss = Enum.find(doc()["encounters"], &(&1["id"] == id))
        assert boss["script"]["encounter"]["tuning"]["normal"]["health"] == health, id
      end
    end
  end

  # -- pure rules -----------------------------------------------------------------------------------

  describe "the pure rules" do
    test "the weekly roster is a permutation of Air, Fire and Logic over the three vortices, the same for a week and varying between weeks" do
      weeks = for w <- 0..40, do: Raid.roster(w)

      for r <- weeks do
        assert %{alpha: {:earth, a}, beta: {:water, b}, delta: {:life, d}} = r
        assert Enum.sort([a, b, d]) == [:air, :fire, :logic]
      end

      assert Raid.roster(7) == Raid.roster(7)
      assert length(Enum.uniq(weeks)) >= 4, "every permutation shows up over a few weeks"
      assert Raid.vortex_of(Raid.roster(7), :earth) == :alpha
      assert Raid.guardian_of(30_503) == :fire
    end

    test "Avatus incoming: the pairs' enrage times (reference) and the default" do
      assert ElementalGuardian.avatus_incoming(:earth, :air) == 280
      assert ElementalGuardian.avatus_incoming(:air, :earth) == 280
      assert ElementalGuardian.avatus_incoming(:life, :air) == 500
      assert ElementalGuardian.avatus_incoming(:water, :air) == 480
    end

    test "System Daemons' pillar sets: N1 and S1 are RaidCore's, 3 then 4 a side" do
      {north, south} = SystemDaemons.pillar_positions(3)
      assert hd(north) == {133.2, -225.9, -207.7}
      assert hd(south) == {133.2, -225.9, -141.0}
      assert length(north) == 3 and length(south) == 3
      {n4, s4} = SystemDaemons.pillar_positions(4)
      assert length(n4) + length(s4) == 8
    end

    test "the Maelstrom's platforms, the Gloomclaw's sections, the Limbo's dehydration and the Lattice's cubes" do
      assert MaelstromAuthority.platform({100.0, -250.0, 50.0}, 2) == {300.0, -250.0, 50.0}
      assert MaelstromAuthority.next_weather(:air, &hd/1) == :ice
      refute MaelstromAuthority.next_weather(:ice) == :ice
      # The sections are the client's WorldLocation2 24136-24141 (4214, then 4212 down to 4209); the last
      # one is the corridor's end, not 105 m past it.
      anchor = {4311.714355, -569.46875, -16753.925781}
      assert Gloomclaw.section(anchor, 0) == anchor
      assert_near(Gloomclaw.section(anchor, 1), {4310.5, -569.40863, -16650.84375})
      assert_near(Gloomclaw.section(anchor, 2), {4310.5, -567.817261, -16811.261719})
      assert_near(Gloomclaw.section(anchor, 5), {4310.5, -567.828918, -17069.050781})
      assert_near(Gloomclaw.section({0.0, 0.0, 0.0}, 1), {-1.214355, 0.06012, 103.082031})
      assert length(Gloomclaw.wave_units(1)) == 3 and length(Gloomclaw.wave_units(4)) == 5
      assert LimboInfomatrix.dehydration_points(100, 2) == 70
      assert LimboInfomatrix.dehydration_points(10, 5) == 0
      assert LimboInfomatrix.dehydration_points(900, 0) == 640
      assert length(VolatilityLattice.cubes({0.0, 0.0, 0.0})) == 12
      assert Avatus.grid_spell(1) == nil and Avatus.grid_spell(3) == 46_066
      assert Enum.map(Avatus.rooms(1), &elem(&1, 0)) == [:yellow, :green]
    end
  end

  describe "Avatus's attacks" do
    test "each leaves a place on the floor around him where it hits nobody" do
      encounter = Enum.find(doc()["encounters"], &(&1["creature_id"]["normal"] == @avatus))["script"]["encounter"]
      spells = for(a <- encounter["abilities"], do: a["spell4_id"]) ++ for main <- 1..3, id = Avatus.grid_spell(main), do: id
      assert 44_785 in spells and 46_047 in spells

      for id <- Enum.uniq(spells) do
        assert Enum.any?(floor_around(), &(not takes?(id, &1))), "#{id} hits every place within 60 m"
      end
    end

    # The beam's fire (45892) turns with him for 12 s after a mark of 4 s (45897). Neither is cast until the turning is built.
    test "no Obliteration Beam; the rest of his attacks stay" do
      encounter = Enum.find(doc()["encounters"], &(&1["creature_id"]["normal"] == @avatus))["script"]["encounter"]
      spells = for a <- encounter["abilities"], do: a["spell4_id"]
      refute Enum.any?([45_892, 45_897], &(&1 in spells))
      assert Enum.all?([44_785, 45_051, 44_545], &(&1 in spells))
    end

    # The spell that was cast for the Gun Grid: what the test above is there to find.
    test "the Explorer Phase Laser Grid (45321) leaves none" do
      assert Enum.all?(floor_around(), &takes?(45_321, &1))
    end

    # The four stand around Avatus while the raid fights him, and cast by the rotation, not by a script.
    test "none of the rooms' bosses beside him casts one that leaves no place, but the yellow one's blind" do
      everywhere =
        for boss <- [46_267, 32_272, 46_268, 46_266],
            id <- rotation(boss),
            Enum.all?(floor_around(), &takes?(id, &1)),
            do: {boss, id}

      # 45832, the client's "Positional Blind", reaches the whole room: a light hit nobody can leave. The blind itself is
      # for who looks at the boss: turning away avoids it.
      assert everywhere == [{46_267, 45_832}]
      assert Enum.sort(rotation(46_267)) == [45_832, 46_238]
    end

    defp rotation(boss) do
      for a <- CreatureAbilityRotation.for_creature(boss, CreatureCombat.auto_attacks(boss)),
          do: a.spell4_id
    end

    defp floor_around, do: for(r <- 4..60//4, a <- 0..350//10, t = a * :math.pi() / 180, do: {r * :math.cos(t), 0.0, r * :math.sin(t)})

    # Whether Avatus's spell, cast at a tank 4 m before him, hits a player who stands at `at`.
    defp takes?(spell4_id, at) do
      {:ok, spell4} = BezgelorData.Store.get(:spells, spell4_id)
      tank = {4.0, 0.0, 0.0}
      yaw = BezgelorCore.Telegraph.angle_to({0.0, 0.0, 0.0}, tank)
      unit = %{type: :creature, guid: 1, position: {0.0, 0.0, 0.0}, rotation: {yaw, 0.0, 0.0}, hit_radius: Unit.hit_radius(@avatus)}
      spell4 |> Caster.telegraphs(unit, tank) |> TelegraphRows.hit_areas() |> Enum.any?(&BezgelorCore.Telegraph.inside?(&1, at, 1.0))
    end
  end

  # -- the raid instance ---------------------------------------------------------------------------

  defp raid_zone(opts \\ []) do
    overrides = Keyword.get(opts, :specs, %{})

    scripts =
      for b <- Registry.all(), b.type in [:creature, :map], b.type == :creature or b.id == @world do
        {b.type, [b.id], b.module, Map.get(overrides, b.id, b.args)}
      end

    zone =
      start_zone(
        world_id: @world,
        instance_id: 710_000 + System.unique_integer([:positive]),
        instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: Keyword.get(opts, :defeated, [])},
        scripts: scripts
      )

    assert eventually(fn -> public_events(zone)[157] end, 5_000), "event 157 did not start: #{inspect(script_errors(zone), limit: 4)}"
    zone
  end

  defp join(zone, position, id \\ 7_701) do
    guid = enter(zone, connection(), position: position, id: id, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  # One who cannot deflect, where a test waits for one hit (`ScriptCase.enter/3`, `luck: false`).
  defp luckless(zone, guid) do
    :ok = Instance.update_entity(zone, guid, &Map.put(&1, :properties, %{33 => 0.0, 101 => 0.0}))
    guid
  end

  defp unit(zone, creature_id, at, range \\ 30.0) do
    eventually(
      fn ->
        case creatures_of(zone, creature_id, at, range) |> Enum.filter(&(&1.ai.state != :dead)) do
          [c | _] -> c.entity.guid
          _ -> nil
        end
      end,
      3_000
    )
  end

  defp script_id(zone, module, owner) do
    Enum.find_value(script_list(zone), &if(&1.module == module and &1.owner == owner, do: &1.id))
  end

  defp sstate(zone, module, owner) do
    {:ok, s} = Instance.scripts(zone, {:state, script_id(zone, module, owner)})
    s
  end

  defp surge_zone do
    zone = raid_zone()
    {ax, ay, az} = @null_at
    tank = join(zone, {ax, ay, az + 6.0})
    null = unit(zone, @null, @null_at)
    binary = unit(zone, @binary, @binary_at)
    # (The rotation's own surges, Disconnects and the rest stay out of the way: this casts the surge by hand.)
    hold_daemons(zone, [null, binary])
    {:ok, :damaged, _} = damage(zone, null, tank, 10)
    assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)
    {zone, tank, null}
  end

  defp fire(zone, module, owner, hook, args), do: Instance.scripts(zone, {:trigger, script_id(zone, module, owner), hook, args})

  defp map_state(zone), do: sstate(zone, Raid, nil)

  # The tests fire the Daemons' timers by hand: the real rotation timers (a second or more: the
  # first Power Surge at 20 s, the Synchronization every 2 s, the Disconnect, the Black ICs, the
  # pillars' stacks and lasers) are held so they cannot run in between on a slow machine. The
  # short sequencing steps (flags set 300 ms after a spawn) keep running.
  defp hold_daemons(zone, owners) do
    for owner <- owners, do: hold_timers(zone, script_id(zone, SystemDaemons, owner))
  end

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp pct_of(zone, guid) do
    e = Instance.get_creature(zone, guid).entity
    e.health * 100 / e.max_health
  end

  defp alive?(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health > 0
  end

  defp status_of(zone, objective) do
    case public_events(zone)[157] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  # (with or without options)
  defp casts(zone), do: for({_, action} <- actions(zone), elem(action, 0) == :cast, do: elem(action, 2))

  # Every packet was one the client accepts: until none came for 0.1 s, or for 5 s where a fight never falls silent.
  defp drain_packets(until \\ System.monotonic_time(:millisecond) + 5_000) do
    receive do
      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        drain_packets(until)

      {:connection_message, _} ->
        drain_packets(until)
    after
      if(System.monotonic_time(:millisecond) < until, do: 100, else: 0) -> :ok
    end
  end

  describe "the raid instance" do
    test "spawns the bosses (tuned), the guardians of the week's roster, the probes and trash; Avatus sealed" do
      zone = raid_zone()
      null = unit(zone, @null, @null_at)
      assert Instance.get_creature(zone, null).entity.max_health == est_health(@null)
      assert unit(zone, @binary, @binary_at), "the Binary Daemon"
      assert unit(zone, @maelstrom, @maelstrom_at)
      assert unit(zone, @gloomclaw, @gloomclaw_at)
      assert Instance.get_creature(zone, unit(zone, @gloomclaw, @gloomclaw_at)).entity.max_health == 21_000_014
      assert length(creatures_of(zone, @keeper, @limbo_at, 60.0)) == 3, "three Keepers of Sands"
      assert unit(zone, @wdb, @lattice_at)

      av = unit(zone, @avatus, @avatus_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, av), :script_flags, %{})[:invulnerable] end, 3_000), "Avatus sealed"

      roster = map_state(zone).roster

      for {v, {fixed, floating}} <- roster, g <- [fixed, floating] do
        {x, y, z} = vortex(v)
        assert unit(zone, ElementalGuardian.id_of(g), {x, y, z}, 30.0), "#{g} in #{v}"
      end

      # The Oculus probes P2-Z, TX-67 and ED-1 at the anchors of the objectives that name them (648-650).
      for {probe, at} <- [{31_667, {619.0, -205.0, -508.0}}, {61_818, {952.0, -205.0, -174.0}}, {61_819, {619.0, -205.0, 159.0}}],
          do: assert(creatures_of(zone, probe, at, 10.0) != [], "probe #{probe}")

      assert creatures_of(zone, 31_669, {60.0, -227.0, -100.0}, 10.0) != [], "an Anti-Viral Core Protector pack"
      assert script_errors(zone) == []
    end
  end

  describe "Abstract Augmentation Algorithm" do
    # Amplification (61203) heals its target to full. Retail's boss casts it on a Quantum Processing Unit, which our room
    # does not have yet; on itself it undid the raid's work (docs/raids/datascape.md, "Minibosses and wings").
    test "a full round of its abilities gives it no health back: it does not amplify itself" do
      zone = raid_zone()
      {x, y, z} = at = {-22_271.9, 877.8, -16_321.7}
      player = join(zone, {x, y, z + 6.0})
      boss = unit(zone, 49_985, at)
      assert boss, "the Abstract Augmentation Algorithm stands in the Escher room"
      hold_timers(zone, script_id(zone, Encounter, boss))
      {:ok, :damaged, _} = damage(zone, boss, player, 10)
      assert eventually(fn -> sstate(zone, Encounter, boss).phase == 1 end, 2_000)
      health_pct(zone, boss, player, 20)
      assert pct_of(zone, boss) <= 20.0

      abilities = Enum.find(doc()["encounters"], &(&1["id"] == "abstract_augmentation_algorithm"))["script"]["encounter"]["abilities"]
      assert abilities != []

      # (one at a time: the timer of an ability that finds it busy asks again by itself)
      for {a, index} <- Enum.with_index(abilities) do
        fire(zone, Encounter, boss, :on_timer, [{:ability, index}, nil])
        assert eventually(fn -> a["spell4_id"] in casts(zone) end, 15_000), "#{a["name"]} was not cast"
      end

      refute eventually(fn -> pct_of(zone, boss) > 20.0 end, 4_000), "it went from 20 % to #{pct_of(zone, boss)} % of its health"
      refute 61_203 in casts(zone), "it amplified itself"
      assert script_errors(zone) == []
    end
  end

  describe "System Daemons" do
    test "the Null Daemon pulls the Binary in; Power Surge completed raises the Firewall (the challenge is lost), interrupted gives Overload; Disconnect sends the top threat down and back" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      tank = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      binary = unit(zone, @binary, @binary_at)
      hold_daemons(zone, [null, binary])
      {:ok, :damaged, _} = damage(zone, null, tank, 10)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)
      assert_action(zone, {:fixate, :self, ^tank, _})

      fire(zone, SystemDaemons, null, :on_timer, [:surge, nil])
      assert 43_011 in casts(zone)
      assert sstate(zone, SystemDaemons, null).surge
      # Not completed by the cast's first phase (Power Surge is a Multiphase spell): only the end of the cast completes it.
      Process.sleep(200)
      assert sstate(zone, SystemDaemons, null).surge
      assert sstate(zone, SystemDaemons, null).firewall == 0
      fire(zone, SystemDaemons, null, :on_cast_completed, [43_011, []])
      assert sstate(zone, SystemDaemons, null).firewall == 10
      assert eventually(fn -> status_of(zone, 2503) == :failed end, 2_000), "Avatus's Wi-Fi Password is 1234 is lost"

      fire(zone, SystemDaemons, null, :on_timer, [:surge, nil])
      fire(zone, SystemDaemons, null, :on_interrupted, [[43_011]])
      assert_action(zone, {:apply_aura, ^tank, 43_012})
      refute sstate(zone, SystemDaemons, null).surge

      fire(zone, SystemDaemons, null, :on_timer, [:disconnect, nil])
      assert 43_377 in casts(zone)
      fire(zone, SystemDaemons, null, :on_timer, [:disconnect_exec, nil])
      assert sstate(zone, SystemDaemons, null).downstairs == tank

      assert eventually(fn ->
               {:ok, %{position: {px, _, pz}}} = Instance.get_entity(zone, tank)
               abs(px - 87.0) < 1.0 and abs(pz - 211.0) < 1.0
             end, 3_000), "sent down to the lower generator room"

      fire(zone, SystemDaemons, null, :on_timer, [:wave1, nil])
      assert eventually(fn -> creatures_of(zone, 43_024, {87.0, -336.0, 211.0}, 30.0) != [] end, 3_000), "the generator room's adds"

      fire(zone, SystemDaemons, null, :on_timer, [:return, nil])
      assert sstate(zone, SystemDaemons, null).downstairs == nil
      assert 43_370 in casts(zone), "Memory Wipe"

      assert eventually(fn ->
               {:ok, %{position: {_, _, pz}}} = Instance.get_entity(zone, tank)
               pz < 0.0
             end, 3_000), "back with the Daemons"

      fire(zone, SystemDaemons, null, :on_timer, [:wipe, nil])
      assert_action(zone, {:threat_reset, :self})
      drain_packets()
    end

    # Power Surge (43011) is a Multiphase spell: seven phases 0.5 s apart, the first at 0 ms. Its first
    # hit comes the moment the cast starts, so "completed" is the end of the cast, not that hit (#287).
    test "Power Surge completes only when its cast ends, not at its first phase" do
      {zone, tank, null} = surge_zone()

      fire(zone, SystemDaemons, null, :on_timer, [:surge, nil])
      assert eventually(fn -> Instance.get_creature(zone, null).interrupt_armor == 0 end, 1_000), "the window is open"

      # More than two phases in, with the bar still running.
      Process.sleep(1_200)
      assert sstate(zone, SystemDaemons, null).surge, "still casting"
      assert sstate(zone, SystemDaemons, null).firewall == 0
      assert Instance.get_creature(zone, null).interrupt_armor == 0

      # The last phase runs at 3.0 s: completed.
      assert eventually(fn -> sstate(zone, SystemDaemons, null).firewall == 10 end, 4_000)
      refute sstate(zone, SystemDaemons, null).surge
      assert eventually(fn -> Instance.get_creature(zone, null).interrupt_armor == -1 end, 1_000)
      assert eventually(fn -> status_of(zone, 2503) == :failed end, 2_000), "Avatus's Wi-Fi Password is 1234 is lost"
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^tank, 43_012}}, &1)), "no Overload"
    end

    test "a Kick during the cast window interrupts Power Surge: Overload for the top threat, and the Firewall does not rise" do
      {zone, tank, null} = surge_zone()

      fire(zone, SystemDaemons, null, :on_timer, [:surge, nil])
      assert eventually(fn -> Instance.get_creature(zone, null).interrupt_armor == 0 end, 1_000)
      {bx, by, bz} = Instance.get_creature(zone, null).entity.position
      # The tank two metres from it, facing it (yaw 0 looks along `ahead/3`).
      {dx, _, dz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.0)
      Instance.player_moved(zone, tank, {bx - dx, by, bz - dz}, {0.0, 0.0, 0.0})
      Process.sleep(1_000)
      assert sstate(zone, SystemDaemons, null).surge, "the first phase did not complete it"

      cast(zone, tank, @kick, null)
      assert_action(zone, {:apply_aura, ^tank, 43_012})
      refute sstate(zone, SystemDaemons, null).surge

      # Past the end of the 3.0 s bar: nothing completes.
      Process.sleep(3_000)
      assert sstate(zone, SystemDaemons, null).firewall == 0
      assert status_of(zone, 2503) != :failed
      drain_packets()
    end

    test "the Black IC reaching the Firewall, the Synchronization of Daemons standing too close, and System Restore" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      tank = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      binary = unit(zone, @binary, @binary_at)
      hold_daemons(zone, [null, binary])
      {:ok, :damaged, _} = damage(zone, null, tank, 10)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)

      fire(zone, SystemDaemons, null, :on_timer, [:black_ic, nil])
      assert eventually(fn -> creatures_of(zone, 43_024, {133.2, -225.9, -215.0}, 15.0) != [] end, 3_000), "a Black IC"
      fire(zone, SystemDaemons, null, :on_timer, [{:ic_check, {:ic, 1}}, nil])
      assert sstate(zone, SystemDaemons, null).firewall == 3

      # System Restore: the Binary Daemon far below the Null: healed to 4 % under it
      health_pct(zone, binary, tank, 80)
      fire(zone, SystemDaemons, null, :on_timer, [:sync, nil])
      assert 43_002 in casts(zone)
      assert eventually(fn -> pct_of(zone, binary) > 90.0 end, 2_000)

      # Synchronization: they stand 66.7 m apart; bring the Binary to 40 m
      :ok = Instance.update_creature(zone, binary, &put_in(&1.entity.position, {133.2, -225.9, -180.0}))
      before = Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)
      fire(zone, SystemDaemons, null, :on_timer, [:sync, nil])
      assert 43_339 in casts(zone), "Synchronized"
      assert eventually(fn -> (Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)) < before end, 2_000), "the raid takes the damage"
      drain_packets()
    end

    # The spell has a Heal row of its own (1 % of the caster's maximum health a second, for 20 s). On top of the
    # script's heal it takes the healed Daemon past the other, and the two raise each other to full health.
    test "System Restore heals once, to 4 % below the other Daemon, and neither climbs after it" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      tank = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      binary = unit(zone, @binary, @binary_at)
      hold_daemons(zone, [null, binary])
      {:ok, :damaged, _} = damage(zone, null, tank, 10)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)
      health_pct(zone, null, tank, 90)
      health_pct(zone, binary, tank, 80)

      fire(zone, SystemDaemons, null, :on_timer, [:sync, nil])
      assert eventually(fn -> pct_of(zone, binary) > 85.0 end, 2_000)

      # Eight seconds of the channel, the health compared every 2 s as in the fight.
      for _ <- 1..4 do
        Process.sleep(2_000)
        fire(zone, SystemDaemons, null, :on_timer, [:sync, nil])
      end

      assert_in_delta pct_of(zone, binary), 86.0, 0.5
      assert_in_delta pct_of(zone, null), 90.0, 0.5
      assert Enum.count(casts(zone), &(&1 == 43_002)) == 1, "one System Restore"
      assert_action(zone, {:cast, ^binary, 43_002, ^binary, [visual_only: true]})
      drain_packets()
    end

    test "70 %: the enhancement sequence (three pillars a side, the Daemons can't be hurt); a pillar's death is a Meltdown; the last one ends it; the kill saves and opens the way to the Oculus" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      tank = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      binary = unit(zone, @binary, @binary_at)
      hold_daemons(zone, [null, binary])
      {:ok, :damaged, _} = damage(zone, null, tank, 10)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)

      health_pct(zone, null, tank, 69)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).in_pillars end, 2_000)
      assert eventually(fn -> length(creatures_of(zone, 43_504, {133.2, -225.9, -175.0}, 80.0)) == 6 end, 3_000), "three pillars a side"
      assert eventually(fn -> sstate(zone, SystemDaemons, binary).in_pillars end, 2_000)
      assert {:error, :invulnerable} = damage(zone, null, tank, 10)

      fire(zone, SystemDaemons, null, :on_timer, [:enhance, nil])
      assert sstate(zone, SystemDaemons, null).stacks == 1
      fire(zone, SystemDaemons, null, :on_timer, [:laser, nil])
      assert 43_889 in casts(zone)

      pillars = creatures_of(zone, 43_504, {133.2, -225.9, -175.0}, 80.0) |> Enum.map(& &1.entity.guid)
      assert eventually(fn -> Instance.get_creature(zone, hd(pillars)).entity.max_health == 725_000 end, 3_000)

      for {p, k} <- Enum.with_index(pillars) do
        {:ok, :killed, _} = damage(zone, p, tank, 2_000_000)

        if k < 5 do
          assert eventually(fn -> map_size(sstate(zone, SystemDaemons, null).pillars) == k + 1 end, 3_000), "pillar #{k + 1}"
        end
      end

      assert eventually(fn -> not sstate(zone, SystemDaemons, null).in_pillars end, 3_000), "the sequence ends with the last pillar"
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 2 end, 3_000)
      assert 43_478 in casts(zone), "Upload"
      assert {:ok, :damaged, _} = damage(zone, null, tank, 10)

      # The kill: both die together; the map opens the way (a teleporter to the Oculus and the console)
      {:ok, :killed, _} = damage(zone, null, tank, Instance.get_creature(zone, null).entity.health + 1)
      assert eventually(fn -> Instance.get_creature(zone, binary).ai.state == :dead end, 3_000), "the Binary Daemon dies with it"
      assert eventually(fn -> status_of(zone, 385) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 2579) == :succeeded end, 3_000), "Immortal: System Daemons"
      assert eventually(fn -> creatures_of(zone, 65_631, {133.2, -225.9, -110.0}, 5.0) != [] end, 3_000), "teleporter"
      assert eventually(fn -> creatures_of(zone, 65_632, Raid.console_at(), 5.0) != [] end, 3_000), "console in the Oculus"
      drain_packets()
    end

    test "Firewall Power at 100 is the soft enrage: the raid dies" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      tank = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      binary = unit(zone, @binary, @binary_at)
      hold_daemons(zone, [null, binary])
      {:ok, :damaged, _} = damage(zone, null, tank, 10)
      assert eventually(fn -> sstate(zone, SystemDaemons, null).phase == 1 end, 2_000)

      for _ <- 1..10 do
        fire(zone, SystemDaemons, null, :on_timer, [:surge, nil])
        fire(zone, SystemDaemons, null, :on_cast_completed, [43_011, []])
      end

      assert sstate(zone, SystemDaemons, null).firewall == 100
      assert 70_430 in casts(zone)
      assert eventually(fn -> not alive?(zone, tank) end, 2_000)
      drain_packets()
    end
  end

  describe "the map script" do
    test "a Teleporter takes a player to the Oculus; the console sends them on, a destination at a time, and puts a way back there" do
      zone = raid_zone(defeated: ["system_daemons"])
      assert eventually(fn -> status_of(zone, 385) == :succeeded end, 3_000), "a saved instance has the Daemons' objective done"
      assert eventually(fn -> creatures_of(zone, 65_632, Raid.console_at(), 5.0) != [] end, 3_000), "console from the start"
      assert creatures_of(zone, @null, @null_at, 30.0) == [], "the Daemons are not spawned again"

      player = join(zone, {133.2, -225.9, -112.0})
      Instance.player_moved(zone, player, {133.2, -225.9, -110.0}, {0.0, 0.0, 0.0})
      {ox, _, oz} = Raid.oculus_arrival()

      assert eventually(fn ->
               {:ok, %{position: {px, _, pz}}} = Instance.get_entity(zone, player)
               abs(px - ox) < 8.0 and abs(pz - oz) < 8.0
             end, 3_000), "the Teleporter leads to the Oculus"

      view = %{guid: player, name: "Scripted"}
      console = %{creature_id: 65_632}
      [{:earth, _, {ex, _, ez}, :daemons} | _] = Raid.destinations()
      fire(zone, Raid, nil, :on_activate, [view, console, :interact])

      assert eventually(fn ->
               {:ok, %{position: {px, _, pz}}} = Instance.get_entity(zone, player)
               abs(px - ex) < 1.0 and abs(pz - ez) < 1.0
             end, 3_000), "the first destination: the Earthen Biomes"

      assert eventually(fn -> creatures_of(zone, 65_631, {ex + 6.0, -793.7, ez + 6.0}, 5.0) != [] end, 3_000), "a Teleporter back"
      fire(zone, Raid, nil, :on_activate, [view, console, :interact])
      assert map_state(zone).console[player] == 1
      assert Enum.all?(Raid.destinations(), fn {k, _, _, unlock} -> (k in [:alpha, :beta, :delta]) == (unlock == :branch) end)
      drain_packets()
    end

    test "an Oculus probe's death advances the objective that names it: TX-67 (61818) is 649, ED-1 (61819) is 650" do
      zone = raid_zone()

      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 61_818, guid: 1, position: {0.0, 0.0, 0.0}}, nil])
      assert eventually(fn -> status_of(zone, 649) == :succeeded end, 3_000), "TX-67's objective"
      refute status_of(zone, 648) == :succeeded
      refute status_of(zone, 650) == :succeeded

      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 61_819, guid: 2, position: {0.0, 0.0, 0.0}}, nil])
      assert eventually(fn -> status_of(zone, 650) == :succeeded end, 3_000), "ED-1's objective"
      refute status_of(zone, 648) == :succeeded
      drain_packets()
    end

    test "a death while a boss is engaged loses its Immortal challenge" do
      zone = raid_zone()
      {ax, ay, az} = @null_at
      player = join(zone, {ax, ay, az + 6.0})
      null = unit(zone, @null, @null_at)
      {:ok, :damaged, _} = damage(zone, null, player, 10)
      assert eventually(fn -> "system_daemons" in map_state(zone).engaged end, 2_000)

      fire(zone, Raid, nil, :on_unit_death, [%{type: :player, name: "Victim", guid: 1}, nil])
      assert eventually(fn -> status_of(zone, 2579) == :failed end, 3_000), "Immortal lost"
      assert map_state(zone).deaths == 1
      drain_packets()
    end
  end

  describe "Maelstrom Authority" do
    test "Shatter moves the boss and the raid to the next platform; the weather turns (never the same twice), a station casts Accelerate Weather and an interrupt stops it; Typhoon knocks players off" do
      zone = raid_zone()
      {ax, ay, az} = @maelstrom_at
      tank = join(zone, {ax + 3.0, ay, az})
      far = join(zone, {ax + 3000.0, ay, az}, 7_702)
      boss = unit(zone, @maelstrom, @maelstrom_at)
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).phase == 1 end, 2_000)

      fire(zone, MaelstromAuthority, boss, :on_timer, [:shatter, nil])
      assert 45_503 in casts(zone)
      fire(zone, MaelstromAuthority, boss, :on_timer, [:shattered, nil])
      assert sstate(zone, MaelstromAuthority, boss).platform == 1

      assert eventually(fn ->
               {:ok, %{position: {px, _, _}}} = Instance.get_entity(zone, tank)
               abs(px - (ax + 100.0)) < 12.0
             end, 3_000), "the raid is on the next platform"

      {:ok, %{position: {fx, _, _}}} = Instance.get_entity(zone, far)
      assert fx > ax + 2000.0, "someone far from the platform is left where they are"

      fire(zone, MaelstromAuthority, boss, :on_timer, [:weather, nil])
      first = sstate(zone, MaelstromAuthority, boss).weather
      assert first in [:air, :ice, :lightning]
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).phase == Atom.to_string(first) end, 2_000), "the phase is the weather"
      fire(zone, MaelstromAuthority, boss, :on_timer, [:weather, nil])
      refute sstate(zone, MaelstromAuthority, boss).weather == first, "never the same twice"

      assert sstate(zone, MaelstromAuthority, boss).cycles == 2

      fire(zone, MaelstromAuthority, boss, :on_timer, [:station, nil])
      weather = sstate(zone, MaelstromAuthority, boss).weather
      id = %{air: 45_451, ice: 45_453, lightning: 45_452}[weather]
      station = unit(zone, id, {ax + 100.0, ay, az}, 60.0) || unit(zone, id, @maelstrom_at, 60.0)
      assert station, "the #{weather} station"
      sid = Enum.find_value(script_list(zone), &if(&1.owner == station, do: &1.id))
      Instance.scripts(zone, {:trigger, sid, :on_timer, [:accelerate, nil]})
      Instance.scripts(zone, {:trigger, sid, :on_interrupted, [[65_240]]})
      Instance.scripts(zone, {:trigger, sid, :on_timer, [:accelerated, nil]})
      assert sstate(zone, MaelstromAuthority, boss).accelerated == 0, "an interrupted cast does not accelerate"

      Instance.scripts(zone, {:trigger, sid, :on_timer, [:accelerate, nil]})
      Instance.scripts(zone, {:trigger, sid, :on_timer, [:accelerated, nil]})
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).accelerated == 1 end, 2_000)
      assert eventually(fn -> status_of(zone, 2504) == :failed end, 2_000), "75, Sunny, Blue Skies is lost"
      drain_packets()
    end

    test "the eighth Shatter takes the last platform and drops the raid; the kill holds the challenges that were not lost" do
      zone = raid_zone()
      {ax, ay, az} = @maelstrom_at
      tank = join(zone, {ax + 3.0, ay, az})
      boss = unit(zone, @maelstrom, @maelstrom_at)
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).phase == 1 end, 2_000)

      for _ <- 1..7, do: fire(zone, MaelstromAuthority, boss, :on_timer, [:shattered, nil])
      assert sstate(zone, MaelstromAuthority, boss).platform == 7
      assert alive?(zone, tank)
      fire(zone, MaelstromAuthority, boss, :on_timer, [:shattered, nil])
      assert eventually(fn -> not alive?(zone, tank) end, 2_000), "no platform left"
    end
  end

  describe "Maelstrom Authority, Air" do
    test "Typhoon comes at 30, 60 and 90 % of an Air cycle and knocks players off the platform" do
      zone = raid_zone()
      {ax, ay, az} = @maelstrom_at
      tank = join(zone, {ax + 3.0, ay, az})
      boss = unit(zone, @maelstrom, @maelstrom_at)
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).phase == 1 end, 2_000)

      Enum.find(1..40, fn _ ->
        fire(zone, MaelstromAuthority, boss, :on_timer, [:weather, nil])
        sstate(zone, MaelstromAuthority, boss).weather == :air
      end)

      assert sstate(zone, MaelstromAuthority, boss).weather == :air
      before = Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)
      for _ <- 1..5, do: fire(zone, MaelstromAuthority, boss, :on_timer, [:meter, nil])
      assert sstate(zone, MaelstromAuthority, boss).marks == []
      fire(zone, MaelstromAuthority, boss, :on_timer, [:meter, nil])
      assert sstate(zone, MaelstromAuthority, boss).marks == [30]
      assert 44_525 in casts(zone)
      assert eventually(fn -> (Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)) < before end, 2_000), "knocked off: fall damage"
      drain_packets()
    end
  end

  describe "Limbo Infomatrix" do
    test "Desiccate completes and kills, or is interrupted; a wave of two antlions; the worm swallows five and the wall frees them; the last Keeper clears the room" do
      zone = raid_zone()
      {cx, cy, cz} = @limbo_at
      tank = join(zone, {cx + 2.0, cy, cz})
      keepers = creatures_of(zone, @keeper, @limbo_at, 60.0) |> Enum.map(& &1.entity.guid) |> Enum.sort()
      assert length(keepers) == 3
      [k1 | _] = keepers
      {:ok, :damaged, _} = damage(zone, k1, tank, 10)
      assert eventually(fn -> sstate(zone, LimboInfomatrix, k1).phase == 1 end, 2_000)
      assert_action(zone, {:fixate, :self, ^tank, _})

      # the lowest Keeper runs the room
      fire(zone, LimboInfomatrix, k1, :on_timer, [:exhaust, nil])
      assert 46_355 in casts(zone)
      fire(zone, LimboInfomatrix, k1, :on_timer, [:desiccate, nil])
      assert 46_356 in casts(zone)
      fire(zone, LimboInfomatrix, k1, :on_interrupted, [[46_356]])
      refute sstate(zone, LimboInfomatrix, k1).desiccating
      fire(zone, LimboInfomatrix, k1, :on_timer, [:desiccate, nil])
      fire(zone, LimboInfomatrix, k1, :on_timer, [:desiccated, nil])
      assert eventually(fn -> not alive?(zone, tank) end, 2_000), "Desiccate completed: the group wipe"

      zone = raid_zone()
      tank = join(zone, {cx + 2.0, cy, cz})
      other = join(zone, {cx + 4.0, cy, cz}, 7_702)
      k1 = creatures_of(zone, @keeper, @limbo_at, 60.0) |> Enum.map(& &1.entity.guid) |> Enum.min()
      {:ok, :damaged, _} = damage(zone, k1, tank, 10)
      assert eventually(fn -> sstate(zone, LimboInfomatrix, k1).phase == 1 end, 2_000)

      fire(zone, LimboInfomatrix, k1, :on_timer, [:wave, nil])
      assert eventually(fn -> length(creatures_of(zone, 48_058, @limbo_at, 80.0)) == 2 end, 3_000), "two antlions"
      [antlion | _] = creatures_of(zone, 48_058, @limbo_at, 80.0)
      {:ok, :killed, _} = damage(zone, antlion.entity.guid, tank, antlion.entity.health + 1)
      assert eventually(fn -> sstate(zone, LimboInfomatrix, k1).kills == 1 end, 3_000), "the antlion is counted"

      fire(zone, LimboInfomatrix, k1, :on_timer, [:erupt, nil])
      assert sstate(zone, LimboInfomatrix, k1).swallowed |> length() == 2
      assert eventually(fn -> creatures_of(zone, 48_283, @limbo_at, 80.0) != [] end, 3_000), "the Intestinal Wall"
      assert eventually(fn -> {:ok, %{position: {_, py, _}}} = Instance.get_entity(zone, tank); py < cy - 30.0 end, 3_000), "in the stomach"
      [wall | _] = creatures_of(zone, 48_283, @limbo_at, 80.0)
      assert eventually(fn -> Instance.get_creature(zone, wall.entity.guid).entity.max_health == 630_000 end, 3_000)
      {:ok, :killed, _} = damage(zone, wall.entity.guid, tank, 2_000_000)
      assert eventually(fn -> sstate(zone, LimboInfomatrix, k1).swallowed == [] end, 3_000), "freed"
      assert eventually(fn -> {:ok, %{position: {_, py, _}}} = Instance.get_entity(zone, other); py > cy - 5.0 end, 3_000)

      assert LimboInfomatrix.dehydration_points(60, 1) == 45

      # the Keepers fall one by one; the last clears the room
      all = creatures_of(zone, @keeper, @limbo_at, 60.0) |> Enum.map(& &1.entity.guid)

      for g <- all do
        {:ok, :killed, _} = damage(zone, g, tank, Instance.get_creature(zone, g).entity.health + 1)
      end

      assert eventually(fn -> status_of(zone, 392) == :succeeded end, 3_000), "objective 392"
      assert_action(zone, {:log, :info, "[Raid] limbo_infomatrix saved to the lockout"})
      assert eventually(fn -> status_of(zone, 2589) == :succeeded end, 3_000), "Immortal: Limbo Infomatrix"
      assert eventually(fn -> creatures_of(zone, 65_631, @limbo_at, 30.0) != [] end, 3_000), "the way out"
      drain_packets()
    end
  end

  # GitHub #1039: what these two do to a player has no caster, so the plane is asked when they pick.
  describe "a player in Void Slip's Void" do
    test "the Giant Sandworm swallows the others" do
      zone = raid_zone()
      {cx, cy, cz} = @limbo_at
      tank = join(zone, {cx + 2.0, cy, cz})
      other = join(zone, {cx + 4.0, cy, cz}, 7_702)

      k1 =
        creatures_of(zone, @keeper, @limbo_at, 60.0) |> Enum.map(& &1.entity.guid) |> Enum.min()

      {:ok, :damaged, _} = damage(zone, k1, tank, 10)
      assert eventually(fn -> sstate(zone, LimboInfomatrix, k1).phase == 1 end, 2_000)

      in_the_void? = slip_into_void(zone, other)
      fire(zone, LimboInfomatrix, k1, :on_timer, [:erupt, nil])
      assert sstate(zone, LimboInfomatrix, k1).swallowed == [tank]
      assert in_the_void?.()
      drain_packets()
    end

    test "Typhoon knocks off the others" do
      zone = raid_zone()
      {ax, ay, az} = @maelstrom_at
      tank = join(zone, {ax + 3.0, ay, az})
      other = join(zone, {ax + 5.0, ay, az}, 7_702)
      boss = unit(zone, @maelstrom, @maelstrom_at)
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, MaelstromAuthority, boss).phase == 1 end, 2_000)

      Enum.find(1..40, fn _ ->
        fire(zone, MaelstromAuthority, boss, :on_timer, [:weather, nil])
        sstate(zone, MaelstromAuthority, boss).weather == :air
      end)

      in_the_void? = slip_into_void(zone, other)
      for _ <- 1..5, do: fire(zone, MaelstromAuthority, boss, :on_timer, [:meter, nil])
      health = fn guid -> Instance.get_entity(zone, guid) |> elem(1) |> Map.get(:health) end
      {before, safe} = {health.(tank), health.(other)}
      fire(zone, MaelstromAuthority, boss, :on_timer, [:meter, nil])
      assert sstate(zone, MaelstromAuthority, boss).marks == [30]
      assert eventually(fn -> health.(tank) < before end, 1_000)
      assert health.(other) >= safe
      assert in_the_void?.()
      drain_packets()
    end
  end

  describe "Gloomclaw" do
    test "each shield threshold burrows him for an add wave; the wave dead, he comes up at the next section with the essences repaired; Rupture completed hurts the raid and loses Defy Corruption" do
      zone = raid_zone()
      {ax, ay, az} = @gloomclaw_at
      tank = join(zone, {ax + 4.0, ay, az})
      boss = unit(zone, @gloomclaw, @gloomclaw_at)
      assert Instance.get_creature(zone, boss).entity.max_health == 21_000_014
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, Gloomclaw, boss).phase == "p1" end, 2_000)

      health_pct(zone, boss, tank, 84)
      assert eventually(fn -> sstate(zone, Gloomclaw, boss).burrowed end, 2_000), "burrowed at 85 %"
      assert 44_281 in casts(zone)
      assert eventually(fn -> length(creatures_of(zone, 44_566, @gloomclaw_at, 40.0)) == 4 end, 3_000), "four Strain Parasites"
      assert eventually(fn -> Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:error, :invulnerable} = damage(zone, boss, tank, 10)

      for c <- creatures_of(zone, 44_566, @gloomclaw_at, 40.0) ++ creatures_of(zone, 45_620, @gloomclaw_at, 40.0) ++ creatures_of(zone, 44_569, @gloomclaw_at, 40.0) do
        {:ok, :killed, _} = damage(zone, c.entity.guid, tank, c.entity.health + 1)
      end

      fire(zone, Gloomclaw, boss, :on_timer, [:wave_check, nil])
      s = sstate(zone, Gloomclaw, boss)
      refute s.burrowed
      assert s.section == 1 and s.essence == 20
      assert eventually(fn -> sstate(zone, Gloomclaw, boss).phase == "p2" end, 2_000), "back in the phase"
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:ok, :damaged, _} = damage(zone, boss, tank, 10)

      # the clock fills while he is up
      fire(zone, Gloomclaw, boss, :on_timer, [:clock, nil])
      assert sstate(zone, Gloomclaw, boss).corruption > 2.0

      hp = fn -> Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health) end
      before = hp.()
      fire(zone, Gloomclaw, boss, :on_cast_completed, [44_171, []])
      assert hp.() < before, "Rupture hurt the raid"
      assert eventually(fn -> status_of(zone, 2505) == :failed end, 2_000), "Defy Corruption is lost"
      assert sstate(zone, Gloomclaw, boss).corruption > 20.0
      fire(zone, Gloomclaw, boss, :on_interrupted, [[44_171]])
      assert_action(zone, {:set_interrupt_armor, :self, 8})
      drain_packets()
    end

    # Rupture (44171) is a normal 4 s cast; the hook for "the bar ran out" is on_cast_completed.
    test "Rupture hurts the raid only when its 4 s cast ends; a Kick through the (emptied) armor stops it" do
      for interrupt? <- [false, true] do
        zone = raid_zone()
        {ax, ay, az} = @gloomclaw_at
        tank = join(zone, {ax + 4.0, ay, az})
        boss = unit(zone, @gloomclaw, @gloomclaw_at)
        {:ok, :damaged, _} = damage(zone, boss, tank, 10)
        assert eventually(fn -> sstate(zone, Gloomclaw, boss).phase == "p1" end, 2_000)

        fire(zone, Gloomclaw, boss, :on_timer, [{:ability, 0}, nil])
        assert 44_171 in casts(zone)
        Process.sleep(1_500)
        assert sstate(zone, Gloomclaw, boss).ruptures == 0, "the bar is still running"

        if interrupt? do
          :ok = Instance.update_creature(zone, boss, &Map.put(&1, :interrupt_armor, 0))
          {bx, by, bz} = Instance.get_creature(zone, boss).entity.position
          {dx, _, dz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.0)
          Instance.player_moved(zone, tank, {bx - dx, by, bz - dz}, {0.0, 0.0, 0.0})
          Process.sleep(200)
          cast(zone, tank, @kick, boss)
          assert_action(zone, {:set_interrupt_armor, :self, 8})
          Process.sleep(3_000)
          assert sstate(zone, Gloomclaw, boss).ruptures == 0
          assert status_of(zone, 2505) != :failed
        else
          assert eventually(fn -> sstate(zone, Gloomclaw, boss).ruptures == 1 end, 4_000)
          assert eventually(fn -> status_of(zone, 2505) == :failed end, 2_000)
        end

        drain_packets()
      end
    end

    test "the corruption clock at 100 % ends the raid" do
      zone = raid_zone()
      {ax, ay, az} = @gloomclaw_at
      tank = join(zone, {ax + 4.0, ay, az})
      boss = unit(zone, @gloomclaw, @gloomclaw_at)
      {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      assert eventually(fn -> sstate(zone, Gloomclaw, boss).phase == "p1" end, 2_000)
      for _ <- 1..40, do: fire(zone, Gloomclaw, boss, :on_timer, [:clock, nil])
      assert eventually(fn -> not alive?(zone, tank) end, 2_000)
    end
  end

  describe "Volatility Lattice" do
    test "Exit Power climbs; Null and Void needs four breakers; a Data Devourer that eats a cube loses Malware Byter; Format C:\\ then Obliterate, which spares who is at a wall or behind him; 100 is the escape" do
      zone = raid_zone()
      {cx, cy, cz} = @lattice_at
      tank = join(zone, {cx + 10.0, cy, cz})
      hider = join(zone, {cx + 14.0 * :math.cos(0.5), cy, cz + 14.0 * :math.sin(0.5)}, 7_702)
      avatus = unit(zone, @wdb, @lattice_at)
      assert eventually(fn -> sstate(zone, VolatilityLattice, avatus).phase == 1 end, 8_000), "the room engages when a player is near"

      fire(zone, VolatilityLattice, avatus, :on_timer, [:power, nil])
      assert sstate(zone, VolatilityLattice, avatus).power == 1

      # Null and Void
      fire(zone, VolatilityLattice, avatus, :on_timer, [:void, nil])
      assert 69_485 in casts(zone)
      assert eventually(fn -> length(creatures_of(zone, 48_439, @lattice_at, 40.0)) == 4 end, 3_000), "four Circuit Breakers"

      for b <- creatures_of(zone, 48_439, @lattice_at, 40.0) do
        {:ok, :killed, _} = damage(zone, b.entity.guid, tank, 10_000_000)
      end

      assert eventually(fn -> sstate(zone, VolatilityLattice, avatus).power == 5 and not sstate(zone, VolatilityLattice, avatus).voiding end, 3_000), "+4 Exit Power"

      # a Data Devourer eats a cube
      fire(zone, VolatilityLattice, avatus, :on_timer, [:devourer, nil])
      assert eventually(fn -> length(creatures_of(zone, 48_771, @lattice_at, 80.0)) == 1 end, 3_000), "a Data Devourer"
      cube = Enum.at(VolatilityLattice.cubes(@lattice_at), 6)
      fire(zone, VolatilityLattice, avatus, :on_timer, [{:devoured, {:devourer, 1}, cube}, nil])
      assert eventually(fn -> status_of(zone, 2522) == :failed end, 3_000), "Malware Byter is lost"
      assert sstate(zone, VolatilityLattice, avatus).blocks_lost == 1

      # Format C:\, Obliterate: the hider stands at a wall, the tank behind Avatus, outside the field
      fire(zone, VolatilityLattice, avatus, :on_timer, [:format, nil])
      assert 47_023 in casts(zone)
      assert eventually(fn -> length(creatures_of(zone, 48_483, @lattice_at, 40.0)) == 3 end, 3_000), "three Logic Walls"
      walls = creatures_of(zone, 48_483, @lattice_at, 40.0)
      %{entity: %{position: wp}} = hd(walls)
      {yaw, _, _} = Instance.get_creature(zone, avatus).entity.rotation
      :ok = Instance.update_entity(zone, tank, &%{&1 | position: {cx + 40.0 * :math.sin(yaw), cy, cz + 40.0 * :math.cos(yaw)}})
      :ok = Instance.update_entity(zone, hider, &%{&1 | position: wp})
      before_tank = Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)
      before_hider = Instance.get_entity(zone, hider) |> elem(1) |> Map.get(:health)
      fire(zone, VolatilityLattice, avatus, :on_timer, [:obliterate, nil])
      assert 46_870 in casts(zone)
      fire(zone, VolatilityLattice, avatus, :on_timer, [:obliterated, nil])
      assert eventually(fn -> creatures_of(zone, 48_483, @lattice_at, 40.0) == [] end, 3_000), "the walls go"
      assert (Instance.get_entity(zone, tank) |> elem(1) |> Map.get(:health)) == before_tank, "the player behind him is not hurt"
      assert (Instance.get_entity(zone, hider) |> elem(1) |> Map.get(:health)) == before_hider, "the player at a wall is not"

      # the escape: Exit Power 100 removes Avatus (WDB), which saves the encounter and succeeds 394
      for _ <- 1..95, do: fire(zone, VolatilityLattice, avatus, :on_timer, [:power, nil])
      assert eventually(fn -> Instance.get_creature(zone, avatus).ai.state == :dead end, 3_000), "Avatus (WDB) is removed"
      assert eventually(fn -> status_of(zone, 394) == :succeeded end, 3_000), "objective 394"
      assert eventually(fn -> status_of(zone, 2588) == :succeeded end, 3_000), "Immortal: Volatility Lattice"
      drain_packets()
    end
  end

  describe "Volatility Lattice's intermission" do
    @tag timeout: 120_000
    test "Format C:\\ takes who stays in its square and nobody outside it; Obliterate kills who stands in its field, and spares who hides at a wall he looks at and who is behind him" do
      zone = raid_zone()
      {cx, cy, cz} = @lattice_at
      stays = join(zone, {cx + 10.0, cy, cz})
      avatus = unit(zone, @wdb, @lattice_at)
      assert eventually(fn -> sstate(zone, VolatilityLattice, avatus).phase == 1 end, 8_000), "the room engages when a player is near"
      leaves = join(zone, {cx + 38.0, cy, cz}, 7_730)
      lost = fn guid -> @sturdy - elem(Instance.get_entity(zone, guid), 1).health end

      fire(zone, VolatilityLattice, avatus, :on_timer, [:format, nil])
      assert 47_023 in casts(zone)
      assert eventually(fn -> lost.(stays) > 100_000 end, 18_000), "who stays is struck"
      assert lost.(leaves) < 100_000, "who has left the square is not"

      assert eventually(fn -> 46_870 in casts(zone) end, 5_000), "Obliterate"
      # one player goes to the wall he looks at, one stands in the open before him, one behind him
      {yaw, _, _} = Instance.get_creature(zone, avatus).entity.rotation
      {ax, az} = {-:math.sin(yaw), -:math.cos(yaw)}
      walls = for w <- creatures_of(zone, 48_483, @lattice_at, 40.0), do: w.entity.position
      wall = {wx, _, wz} = Enum.max_by(walls, fn {x, _, z} -> (x - cx) * ax + (z - cz) * az end)
      assert (wx - cx) * ax + (wz - cz) * az > 5.0
      Instance.player_moved(zone, leaves, wall, {0.0, 0.0, 0.0})
      open = join(zone, {cx + ax * 30.0, cy, cz + az * 30.0}, 7_731)
      behind = join(zone, {cx - ax * 40.0, cy, cz - az * 40.0}, 7_732)
      hidden_before = lost.(leaves)

      assert eventually(fn -> creatures_of(zone, 48_483, @lattice_at, 40.0) == [] end, 8_000), "the walls go"
      Process.sleep(2_000)
      assert not alive?(zone, open), "who stands in the open before him is dead"
      assert lost.(behind) < 0.01 * @sturdy, "who is behind him is not hurt"
      assert lost.(leaves) - hidden_before < 0.01 * @sturdy, "who is at a wall is not"
      refute sstate(zone, VolatilityLattice, avatus).hiding
      drain_packets()
    end
  end

  defp guardian(zone, key, vortex) do
    unit(zone, ElementalGuardian.id_of(key), vortex(vortex), 40.0)
  end

  # The effect rows ServerSpellGo listed for `guid` among `packets`.
  defp rows_of(packets, guid) do
    for {:server_spell_go, data} <- packets, t <- BezgelorWorld.Test.SpellPacketDecode.go(data).targets, t.unit_id == guid, e <- t.effects, do: e.spell4_effect_id
  end

  # `boss` casts ability `n` of `module`: the heading of the red as the client was told it, the seconds at which who stands
  # `metres` off at each of `degrees` round it was hit, his heading meanwhile, and the rows sent for him.
  defp still_cast(zone, module, boss, n, spell, metres, degrees, ms) do
    {bx, by, bz} = Instance.get_creature(zone, boss).entity.position
    players = for {d, i} <- Enum.with_index(degrees), do: {d, join(zone, {bx + 3.0, by, bz + i}, 7_800 + i)}
    watcher = players |> hd() |> elem(1)
    # (a client is told of a creature's casts once it has the creature)
    {world, instance} = zone
    connections = (Instance.via_tuple(world, instance) |> GenServer.whereis() |> :sys.get_state()).player_info
    for {_, guid} <- players, do: BezgelorWorld.CreatureViewers.add(boss, connections[guid].connection)
    packets_so_far(zone, watcher)
    fire(zone, module, boss, :on_timer, [{:ability, n}, nil])
    red = fn packets -> for {:server_spell_start, data} <- packets, s = BezgelorWorld.Test.SpellPacketDecode.start(data), s.caster_id == boss and s.spell4_id == spell, do: s.yaw end
    first = eventually(fn -> with [_ | _] = p <- packets_so_far(zone, watcher), [_ | _] <- red.(p), do: p, else: (_ -> nil) end, 3_000)
    assert first, "#{spell} was not cast: #{inspect(casts(zone))}, #{inspect(script_errors(zone), limit: 3)}"
    [yaw | _] = red.(first)
    t0 = System.monotonic_time(:millisecond)

    for {d, guid} <- players do
      a = yaw + d * :math.pi() / 180
      Instance.player_moved(zone, guid, {bx - :math.sin(a) * metres, by, bz - :math.cos(a) * metres}, {0.0, 0.0, 0.0})
    end

    health = fn guid -> zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health) end

    {hits, headings, _} =
      Enum.reduce_while(Stream.cycle([nil]), {%{}, [], Map.new(players, fn {_, g} -> {g, health.(g)} end)}, fn _, {hits, headings, last} ->
        t = System.monotonic_time(:millisecond) - t0

        if t > ms do
          {:halt, {hits, headings, last}}
        else
          Process.sleep(50)
          now = Map.new(players, fn {_, g} -> {g, health.(g)} end)
          hits = for {d, g} <- players, now[g] < last[g], reduce: hits, do: (acc -> Map.update(acc, d, [t], &(&1 ++ [t])))
          {:cont, {hits, Enum.uniq([elem(Instance.get_creature(zone, boss).entity.rotation, 0) | headings]), now}}
        end
      end)

    %{red: yaw, hits: hits, headings: headings, rows: rows_of(first ++ packets_so_far(zone, watcher), boss)}
  end

  defp args_of(creature_id), do: Enum.find(Registry.all(), &(&1.type == :creature and &1.id == creature_id)).args

  defp kill_pair(zone, player, vortex) do
    {fixed, floating} = map_state(zone).roster[vortex]

    for g <- [fixed, floating] do
      guid = guardian(zone, g, vortex)
      assert guid, "#{g} in #{vortex}"
      {:ok, :killed, _} = damage(zone, guid, player, Instance.get_creature(zone, guid).entity.health + 1)
    end
  end

  describe "the Elemental Guardians" do
    test "a pulled guardian finds its partner (the kit of that pairing starts), pulls it in, and takes 90 % less damage while they stand close" do
      zone = raid_zone()
      {x, y, z} = vortex(:alpha)
      player = join(zone, {x, y, z + 12.0})
      {fixed, floating} = map_state(zone).roster.alpha
      assert fixed == :earth
      megalith = guardian(zone, :earth, :alpha)
      partner = guardian(zone, floating, :alpha)

      # The pair's own health, both alike, before anybody pulls them.
      health = ElementalGuardian.pair_health(:earth, floating)
      assert eventually(fn -> Enum.all?([megalith, partner], &(Instance.get_creature(zone, &1).entity.max_health == health)) end, 3_000)

      {:ok, :damaged, _} = damage(zone, megalith, player, 10)
      assert eventually(fn -> sstate(zone, ElementalGuardian, megalith).partner == floating end, 2_000), "paired with #{floating}"
      assert eventually(fn -> sstate(zone, ElementalGuardian, megalith).phase == "with_#{floating}" end, 2_000)
      assert_action(zone, {:fixate, :self, ^player, _})

      # 18 m apart: close. 5,000,000 damage is mostly healed back (90 %).
      before = Instance.get_creature(zone, megalith).entity.health
      {:ok, :damaged, _} = damage(zone, megalith, player, 5_000_000)
      assert eventually(fn -> before - Instance.get_creature(zone, megalith).entity.health < 1_000_000 end, 3_000), "90 % less damage while close"

      # far apart: the full damage
      :ok = Instance.update_creature(zone, partner, &put_in(&1.entity.position, {x + 500.0, y, z}))
      before = Instance.get_creature(zone, megalith).entity.health
      {:ok, :damaged, _} = damage(zone, megalith, player, 5_000_000)
      Process.sleep(200)
      assert before - Instance.get_creature(zone, megalith).entity.health >= 4_900_000
      drain_packets()
    end

    test "the Avatus-incoming enrage: the lead yells, 34 s later the pair's Obliteration ends the raid" do
      zone = raid_zone()
      {x, y, z} = vortex(:alpha)
      player = join(zone, {x, y, z + 12.0})
      megalith = guardian(zone, :earth, :alpha)
      {:ok, :damaged, _} = damage(zone, megalith, player, 10)
      assert eventually(fn -> sstate(zone, ElementalGuardian, megalith).partner != nil end, 2_000)
      fire(zone, ElementalGuardian, megalith, :on_timer, [:avatus_incoming, nil])
      assert_action(zone, {:yell, :self, "Time to die, sapients!"})
      assert sstate(zone, ElementalGuardian, megalith).incoming
      fire(zone, ElementalGuardian, megalith, :on_timer, [:obliteration, nil])
      assert 78_363 in casts(zone)
      assert eventually(fn -> not alive?(zone, player) end, 2_000)
    end

    test "Life pairs share a health pool" do
      zone = raid_zone()
      {x, y, z} = vortex(:delta)
      player = join(zone, {x, y, z + 12.0})
      {:life, floating} = map_state(zone).roster.delta
      life = guardian(zone, :life, :delta)
      partner = guardian(zone, floating, :delta)
      {:ok, :damaged, _} = damage(zone, life, player, 10)
      assert eventually(fn -> sstate(zone, ElementalGuardian, life).partner == floating end, 2_000)
      :ok = Instance.update_creature(zone, partner, &put_in(&1.entity.position, {x + 70.0, y, z}))
      {:ok, :damaged, _} = damage(zone, life, player, 3_000_000)
      assert eventually(fn -> abs(pct_of(zone, partner) - pct_of(zone, life)) < 1.0 end, 3_000), "one health pool"
      assert pct_of(zone, partner) < 90.0
    end

    # Visceralus with Pyrobane, whichever pairs the week has. The wave's own Proxy moves its caster 250 m and takes it away
    # after 27 s: he used to cast it himself.
    test "Pyrobane's Inferno Wave leaves him in the room: who stands in its gap is not hit, who stands in the wall is, and the pair dies" do
      ids = for key <- [:life, :fire], do: ElementalGuardian.id_of(key)
      scripts = for b <- Registry.all(), b.type == :creature and b.id in ids, do: {:creature, [b.id], b.module, %{b.args | auto_attack: false}}
      zone = start_zone(instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []}, scripts: [{:map, :all, __MODULE__.Pair, nil} | scripts])

      [visceralus, pyrobane] =
        for {id, at} <- Enum.zip(ids, [{40.0, 0.0, 0.0}, {0.0, 0.0, 0.0}]) do
          Instance.scripts(zone, {:signal_maps, :spawn, {id, at}})
          unit(zone, id, at)
        end

      assert visceralus && pyrobane, "the pair did not come: #{inspect(script_errors(zone), limit: 3)}"
      # (it is his move that is measured: neither walks to the player, nor casts or swings but for the wave)
      for guid <- [visceralus, pyrobane], do: :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true)))
      # (both are there before the wave: a field hurts those alone whose client was shown it)
      [gap, wall] = [join(zone, {0.0, 0.0, 6.0}), join(zone, {0.0, 0.0, 6.0}, 7_702)]
      join_fight(zone, pyrobane, [gap, wall])
      assert eventually(fn -> sstate(zone, ElementalGuardian, pyrobane).phase == "with_life" end, 2_000), "not paired with Visceralus"
      for guid <- [visceralus, pyrobane], do: hold_timers(zone, script_id(zone, ElementalGuardian, guid))
      # (the wave goes on a timer of his)
      release_timers(zone, script_id(zone, ElementalGuardian, pyrobane))

      wave = Enum.find(args_of(30_503).abilities, &(&1.spell4_id == 73_185))
      assert wave.first_ms == 90_000 and wave.every_ms == 90_000
      fire(zone, ElementalGuardian, pyrobane, :on_timer, [{:ability, wave.index}, nil])
      unit = eventually(fn -> List.first(creatures_of(zone, 63_632, {0.0, 0.0, 0.0}, 60.0)) end, 3_000)
      assert unit, "no wave: #{inspect(script_errors(zone), limit: 3)}"

      {yaw, _, _} = unit.entity.rotation
      ahead = fn metres, side -> {-:math.sin(yaw) * metres + :math.cos(yaw) * side, 0.0, -:math.cos(yaw) * metres - :math.sin(yaw) * side} end
      Instance.player_moved(zone, wall, ahead.(10.0, 20.0), {0.0, 0.0, 0.0})
      Instance.player_moved(zone, gap, ahead.(10.0, 0.0), {0.0, 0.0, 0.0})
      health = fn guid -> zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health) end
      assert eventually(fn -> health.(wall) < @sturdy end, 15_000), "the wall hit nobody"

      assert eventually(fn -> creatures_of(zone, 63_632, {0.0, 0.0, 0.0}, 400.0) == [] end, 30_000), "the wave does not end"
      Process.sleep(1_000)
      assert health.(gap) == @sturdy, "hit in the gap"
      {x, _, z} = Instance.get_creature(zone, pyrobane).entity.position
      assert abs(x) < 1.0 and abs(z) < 1.0, "carried off to #{inspect({x, z})}"

      for guid <- [pyrobane, visceralus] do
        assert {:ok, :killed, _} = damage(zone, guid, gap, Instance.get_creature(zone, guid).entity.health + 1)
      end

      assert script_errors(zone) == []
    end

    # Five cones 72 degrees apart, the first 36 off his front. The client's row turns him by 126 degrees in 7 s, which puts them
    # half way between where they began; the strikes don't turn, so the row is not sent.
    @tag timeout: 120_000
    test "Visceralus's Blinding Light strikes where its red began, to the last, and the client is not told to turn it" do
      ids = for key <- [:life, :fire], do: ElementalGuardian.id_of(key)
      scripts = for b <- Registry.all(), b.type == :creature and b.id in ids, do: {:creature, [b.id], b.module, %{b.args | auto_attack: false}}
      zone = start_zone(instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []}, scripts: [{:map, :all, __MODULE__.Pair, nil} | scripts])

      [visceralus, pyrobane] =
        for {id, at} <- Enum.zip(ids, [{0.0, 0.0, 0.0}, {60.0, 0.0, 0.0}]) do
          Instance.scripts(zone, {:signal_maps, :spawn, {id, at}})
          unit(zone, id, at)
        end

      assert visceralus && pyrobane, "the pair did not come: #{inspect(script_errors(zone), limit: 3)}"
      for guid <- [visceralus, pyrobane], do: :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true)))
      tank = join(zone, {0.0, 0.0, 6.0})
      join_fight(zone, visceralus, [tank])
      assert eventually(fn -> sstate(zone, ElementalGuardian, visceralus).phase == "with_fire" end, 2_000), "not paired with Pyrobane"
      for guid <- [visceralus, pyrobane], do: hold_timers(zone, script_id(zone, ElementalGuardian, guid))

      light = Enum.find(args_of(30_501).abilities, &(&1.spell4_id == 47_593))
      cast = still_cast(zone, ElementalGuardian, visceralus, light.index, 47_593, 15.0, [36.0, 0.0, 18.0, 54.0], 11_000)
      assert Map.keys(cast.hits) == [36.0], "hit: #{inspect(cast)}"
      assert List.last(cast.hits[36.0]) > 5_000, "the last strike came early: #{inspect(cast)}"
      assert [heading] = cast.headings, "he turned: #{inspect(cast)}"
      assert_in_delta heading, cast.red, 0.001
      assert cast.rows != [] and 128_257 not in cast.rows, "the turn was sent: #{inspect(cast.rows)}"
      assert script_errors(zone) == []
    end

    # Megalith with Aileron, whichever pairs the week has. Supercell's ForcedMove is for the unit it is cast at (150 m back in
    # 8 s), and he casts it on himself: it took him off, and from 60 m off his place past his leash of 200 m.
    for off <- [0.0, 60.0] do
      @tag timeout: 180_000
      test "Aileron is still in the fight after three Supercells begun #{trunc(off)} m from his place, and Megalith is untouched" do
        off = unquote(off)
        ids = for key <- [:earth, :air], do: ElementalGuardian.id_of(key)
        scripts = for b <- Registry.all(), b.type == :creature and b.id in ids, do: {:creature, [b.id], b.module, %{b.args | auto_attack: false}}
        zone = start_zone(instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []}, scripts: [{:map, :all, __MODULE__.Pair, nil} | scripts])

        [megalith, aileron] =
          for {id, at} <- Enum.zip(ids, [{40.0, 0.0, 0.0}, {0.0, 0.0, 0.0}]) do
            Instance.scripts(zone, {:signal_maps, :spawn, {id, at}})
            unit(zone, id, at)
          end

        assert megalith && aileron, "the pair did not come: #{inspect(script_errors(zone), limit: 3)}"
        # (it is the spell's move that is measured: neither walks to the player, nor casts or swings but for the Supercell)
        for guid <- [megalith, aileron], do: :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true)))
        place = {0.0, 0.0, -off}
        player = join(zone, {0.0, 0.0, 6.0 - off})
        {:ok, :damaged, _} = damage(zone, aileron, player, 10)
        assert eventually(fn -> sstate(zone, ElementalGuardian, aileron).phase == "with_earth" end, 2_000), "not paired with Megalith"
        assert eventually(fn -> sstate(zone, ElementalGuardian, megalith).phase == "with_air" end, 2_000), "Megalith did not join"
        for guid <- [megalith, aileron], do: hold_timers(zone, script_id(zone, ElementalGuardian, guid))
        :ok = Instance.update_creature(zone, aileron, &put_in(&1.entity.position, place))

        supercell = Enum.find(args_of(30_502).abilities, &(&1.spell4_id == 73_285))
        cast? = fn -> Enum.count(casts(zone), &(&1 == 73_285)) end

        for n <- 1..3 do
          fire(zone, ElementalGuardian, aileron, :on_timer, [{:ability, supercell.index}, nil])
          assert eventually(fn -> cast?.() == n end, 3_000), "Supercell #{n} was not cast"
          # (its move takes 8 s, its channel 20 s; Megalith, who stands still here, gives up a player beyond his reach who hasn't hit
          # him for a while, so he is hit for one point again and again)
          for _ <- 1..7 do
            {:ok, :damaged, _} = damage(zone, megalith, player, 1)
            Process.sleep(3_000)
          end

          him = Instance.get_creature(zone, aileron)
          assert_near(him.entity.position, place)
          assert him.ai.state == :combat, "out of the fight after Supercell #{n}: #{him.ai.state}"
          assert sstate(zone, ElementalGuardian, aileron).phase == "with_earth"
        end

        # the players in it are not moved, and by the client's rows none is meant to be: the move is for its target (2) alone
        {:ok, %{position: position}} = Instance.get_entity(zone, player)
        assert_near(position, {0.0, 0.0, 6.0 - off})
        moves = for %{effectType: 3} = row <- BezgelorData.Store.get_spell4_effects(73_285), do: row.targetFlags
        assert moves != [] and Enum.all?(moves, &(&1 == 2)), "whom Supercell moves: #{inspect(moves)}"

        other = Instance.get_creature(zone, megalith)
        assert_near(other.entity.position, {40.0, 0.0, 0.0})
        assert other.ai.state == :combat, "Megalith is out of the fight: #{other.ai.state}"
        assert other.entity.max_health - other.entity.health in 0..21, "Megalith lost #{other.entity.max_health - other.entity.health}"
        refute Map.has_key?(other.script_flags, :scripted_moves)

        for guid <- [aileron, megalith] do
          assert {:ok, :killed, _} = damage(zone, guid, player, Instance.get_creature(zone, guid).entity.health + 1)
        end

        assert script_errors(zone) == []
      end
    end

    test "a pair is down when both guardians are dead: its objective, datacore and challenge; the third opens Avatus" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_mechanic])
      zone = raid_zone()
      player = join(zone, vortex(:alpha) |> then(fn {x, y, z} -> {x, y, z + 12.0} end))
      av = unit(zone, @avatus, @avatus_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, av), :script_flags, %{})[:invulnerable] end, 3_000), "Avatus sealed"

      kill_pair(zone, player, :alpha)
      assert eventually(fn -> status_of(zone, 395) == :succeeded end, 3_000), "395"
      assert eventually(fn -> status_of(zone, 386) == :succeeded end, 3_000), "the first datacore"
      assert_action(zone, {:log, :info, "[Raid] pair_alpha saved to the lockout"})
      {f, g} = map_state(zone).roster.alpha
      assert eventually(fn -> status_of(zone, 2584) == :succeeded end, 3_000), "Immortal: Megalith (#{f})"
      assert eventually(fn -> status_of(zone, %{{:earth, :air} => 2506, {:earth, :fire} => 2507, {:earth, :logic} => 2508}[{f, g}]) == :succeeded end, 3_000), "the pair's challenge"
      refute status_of(zone, 398) == :succeeded

      kill_pair(zone, player, :beta)
      kill_pair(zone, player, :delta)
      assert eventually(fn -> status_of(zone, 397) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 398) == :succeeded end, 3_000), "the datacores are placed"
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, av), :script_flags, %{})[:invulnerable] end, 3_000), "Avatus opens"
      assert map_state(zone).seal_open
      drain_packets()
    end
  end

  describe "Hydroflux with Pyrobane" do
    @drenched 52_874
    @engulfed 52_876
    @frost_bomb 75_058
    @fire_bomb 75_059
    @entombed 74_326
    @ice_tomb 64_790

    # The two 20 m apart, whichever pairs the week has, each holding its place and its timers: the test fires what it looks
    # at. The first two players are their tanks.
    defp water_and_fire(offsets) do
      ids = for key <- [:water, :fire], do: ElementalGuardian.id_of(key)

      scripts =
        for b <- Registry.all(), b.type == :creature and b.id in ids do
          still = for a <- b.args.abilities, do: %{a | first_ms: 600_000, every_ms: 600_000}
          {:creature, [b.id], b.module, %{b.args | auto_attack: false, abilities: still}}
        end

      zone =
        start_zone(
          instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: []},
          scripts: [{:map, :all, __MODULE__.Pair, nil} | scripts]
        )

      [water, fire] =
        for {id, at} <- Enum.zip(ids, [{0.0, 0.0, 0.0}, {20.0, 0.0, 0.0}]) do
          Instance.scripts(zone, {:signal_maps, :spawn, {id, at}})
          unit(zone, id, at)
        end

      assert water && fire, "the pair did not come: #{inspect(script_errors(zone), limit: 3)}"

      for guid <- [water, fire] do
        :ok =
          Instance.update_creature(zone, guid, fn c ->
            Map.update(
              c,
              :script_flags,
              %{stationary: true},
              &Map.put(&1 || %{}, :stationary, true)
            )
          end)
      end

      players =
        for {{x, z}, i} <- Enum.with_index(offsets),
            do: luckless(zone, join(zone, {x, 0.0, z}, 7_701 + i))

      [first, second | others] = players
      join_fight(zone, water, [first, second | others])
      join_fight(zone, fire, [second, first | others])

      assert eventually(
               fn -> sstate(zone, ElementalGuardian, water).phase == "with_fire" end,
               2_000
             )

      assert eventually(
               fn -> sstate(zone, ElementalGuardian, fire).phase == "with_water" end,
               2_000
             )

      for guid <- [water, fire], do: hold_timers(zone, script_id(zone, ElementalGuardian, guid))
      {zone, water, fire, players}
    end

    defp together(zone, water, name),
      do: fire(zone, ElementalGuardian, water, :on_timer, [{:water_fire, name}, nil])

    defp stacks(zone, guid, spell) do
      z = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      now = System.monotonic_time(:millisecond)
      Context.stacks(Context.new(z, nil, nil, nil, nil, %{}, now), guid, spell)
    end

    defp bearers(zone, players, spell), do: Enum.filter(players, &(stacks(zone, &1, spell) > 0))

    defp living?(zone, guid), do: elem(Instance.get_entity(zone, guid), 1).health > 0

    # Eight players round the two, more than 3.5 m from each other and within 40 m of both.
    defp eight, do: for(i <- 0..7, do: {-10.0 + 5.0 * i, 12.0})

    test "four frost and four fire bombs, no tank among them; two who meet are rid of them, the others die; the tombs and bombs end with Pyrobane" do
      {zone, water, fire, [tank, other_tank | raid] = players} =
        water_and_fire([{-4.0, -4.0}, {24.0, -4.0} | eight()])

      together(zone, water, :auras)

      assert eventually(fn -> bearers(zone, players, @drenched) == players end, 2_000)
      assert eventually(fn -> bearers(zone, players, @engulfed) == players end, 2_000)

      together(zone, water, :bombs)
      assert eventually(fn -> length(bearers(zone, players, @fire_bomb)) == 4 end, 2_000)
      frost = bearers(zone, players, @frost_bomb)
      fiery = bearers(zone, players, @fire_bomb)
      assert Enum.sort(frost ++ fiery) == Enum.sort(raid)

      # A Frost Bomb takes Engulfed off its bearer, a Fire Bomb Drenched.
      assert eventually(fn -> bearers(zone, frost, @engulfed) == [] end, 2_000)
      assert bearers(zone, frost, @drenched) == frost
      assert eventually(fn -> bearers(zone, fiery, @drenched) == [] end, 2_000)
      assert bearers(zone, fiery, @engulfed) == fiery

      [one | frost_left] = frost
      [two | fire_left] = fiery
      {:ok, %{position: {x, y, z}}} = Instance.get_entity(zone, two)
      :ok = Instance.update_entity(zone, one, &%{&1 | position: {x, y, z + 2.0}})
      assert eventually(fn -> bearers(zone, [one], @frost_bomb) == [] end, 2_000)
      assert eventually(fn -> bearers(zone, [two], @fire_bomb) == [] end, 1_000)
      assert bearers(zone, frost_left, @frost_bomb) == frost_left

      together(zone, water, :explode)

      assert eventually(
               fn -> not Enum.any?(frost_left ++ fire_left, &living?(zone, &1)) end,
               3_000
             )

      for guid <- [one, two, tank, other_tank], do: assert(living?(zone, guid))

      # With Pyrobane dead there are no more of them.
      health = Instance.get_creature(zone, fire).entity.health
      assert {:ok, :killed, _} = damage(zone, fire, tank, health + 1)
      together(zone, water, :bombs)
      together(zone, water, :tomb)
      Process.sleep(500)
      assert bearers(zone, [one, two], @frost_bomb) == []
      assert bearers(zone, [one, two], @fire_bomb) == []
      assert creatures_of(zone, @ice_tomb, {0.0, 0.0, 0.0}, 60.0) == []
      assert script_errors(zone) == []
    end

    test "Drenched and Engulfed reach 60 m, and the fourteenth stack of one loses Heat Transfer" do
      {zone, water, _fire, [near, _tank, far]} =
        water_and_fire([{-4.0, -4.0}, {24.0, -4.0}, {-45.0, 0.0}])

      lost = fn ->
        for {_, {:signal, :map, :challenge_failed, %{objective: 2510}}} <- actions(zone), do: 1
      end

      for n <- 1..13 do
        together(zone, water, :auras)
        assert eventually(fn -> stacks(zone, near, @drenched) == n end, 2_000), "stack #{n}"
      end

      # 45 m from Hydroflux and 65 m from Pyrobane
      assert stacks(zone, far, @drenched) == 13
      assert stacks(zone, far, @engulfed) == 0
      assert lost.() == []

      together(zone, water, :auras)
      assert eventually(fn -> stacks(zone, near, @drenched) == 14 end, 2_000)
      together(zone, water, :auras)
      assert eventually(fn -> lost.() == [1] end, 1_000), "Heat Transfer is not lost"
      assert script_errors(zone) == []
    end

    test "an Ice Tomb holds the two farthest who are no tank until it is broken, and a hit of an Engulfed player melts a twentieth of it" do
      {zone, water, _fire, [_tank, _other, close, left, right]} =
        water_and_fire([{-4.0, -4.0}, {24.0, -4.0}, {10.0, 3.0}, {0.0, 26.0}, {5.0, -26.0}])

      together(zone, water, :auras)
      assert eventually(fn -> stacks(zone, close, @engulfed) == 1 end, 2_000)

      together(zone, water, :tomb)

      assert [%{entity: %{guid: tomb, max_health: most, position: {x, y, z}}}] =
               eventually(
                 fn ->
                   with [] <- creatures_of(zone, @ice_tomb, {0.0, 0.0, 0.0}, 30.0), do: nil
                 end,
                 3_000
               )

      assert eventually(
               fn -> Enum.all?([left, right], &(stacks(zone, &1, @entombed) == 1)) end,
               2_000
             )

      assert stacks(zone, close, @entombed) == 0

      [before_left, before_close] =
        for g <- [left, close], do: elem(Instance.get_entity(zone, g), 1).health

      # Two of its hits: what regenerates in between is less than the second.
      Process.sleep(3_500)
      assert elem(Instance.get_entity(zone, left), 1).health <= before_left - div(@sturdy, 20)
      assert elem(Instance.get_entity(zone, close), 1).health >= before_close

      Instance.player_moved(zone, close, {x, y, z + 2.0}, {0.0, 0.0, 0.0})
      # (it does not deflect the one hit)
      :ok = Instance.update_creature(zone, tomb, &put_in(&1.entity, Map.put(&1.entity, :properties, %{33 => 0.0, 101 => 0.0})))
      Process.sleep(200)
      # (a direct hit: spell group 333, which Engulfed's Proc row names)
      cast(zone, close, @kick, tomb)

      assert eventually(
               fn -> Instance.get_creature(zone, tomb).entity.health <= most * 0.96 end,
               3_000
             ),
             "the hit melted nothing: #{Instance.get_creature(zone, tomb).entity.health} of #{most}"

      assert {:ok, :killed, _} = damage(zone, tomb, close, most)

      assert eventually(
               fn -> Enum.all?([left, right], &(stacks(zone, &1, @entombed) == 0)) end,
               2_000
             )

      assert script_errors(zone) == []
    end
  end

  describe "the Frostbringer Warlock" do
    # A level 50 player's hit by 62557 is about 150,000 before armor; nothing else of hers comes near it.
    test "Exploding Ice is drawn for 5 s before it hits, and spares who stands within 7 m of its middle" do
      zone = raid_zone()
      {x, y, z} = {3463.38, -723.37, -3532.19}
      near = luckless(zone, join(zone, {x, y, z}))
      warlock = unit(zone, 31_674, {x, y, z}, 170.0)
      {wx, wy, wz} = Instance.get_creature(zone, warlock).entity.position
      Instance.player_moved(zone, near, {wx + 6.0, wy, wz}, {0.0, 0.0, 0.0})
      far = luckless(zone, join(zone, {wx + 36.0, wy, wz}, 7_702))
      hold_timers(zone, script_id(zone, Encounter, warlock))
      join_fight(zone, warlock, [near, far])
      assert eventually(fn -> sstate(zone, Encounter, warlock).phase == 1 end, 2_000)

      lost = fn -> for guid <- [near, far], do: @sturdy - elem(Instance.get_entity(zone, guid), 1).health end
      fire(zone, Encounter, warlock, :on_timer, [{:ability, 1}, nil])
      assert 62_555 in casts(zone)
      Process.sleep(4_000)
      assert Enum.all?(lost.(), &(&1 < 100_000)), "nobody is hit while it is drawn: #{inspect(lost.())}"
      assert eventually(fn -> Enum.any?(lost.(), &(&1 > 100_000)) end, 3_000), "it hits"
      Process.sleep(500)
      assert [_] = Enum.filter(lost.(), &(&1 > 100_000)), "the one in its middle is spared: #{inspect(lost.())}"
      drain_packets()
    end
  end

  describe "Avatus" do
    # A level 50 player in light armor has about 50,000 health and shield; what they lose is counted before armor.
    @tag timeout: 240_000
    test "a player who keeps moving at his flank lives past the first minute" do
      zone = raid_zone()
      {ax, ay, az} = @avatus_at
      tank = join(zone, {ax + 4.0, ay, az})
      for v <- [:alpha, :beta, :delta], do: kill_pair(zone, tank, v)
      av = unit(zone, @avatus, @avatus_at)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, av), :script_flags, %{})[:invulnerable] end, 3_000), "Avatus opens"
      mover = join(zone, {ax, ay, az + 50.0}, 7_702)
      Instance.player_moved(zone, tank, {ax + 4.0, ay, az}, {0.0, 0.0, 0.0})
      join_fight(zone, av, [tank, mover])

      # Back and forth 8 m to either side at a run, 7 m a second.
      steps = Enum.map(Enum.concat(0..18, 17..1//-1), &(&1 * 0.875 - 8.0))
      health = fn -> elem(Instance.get_entity(zone, mover), 1).health end

      losses =
        for {x, n} <- steps |> Stream.cycle() |> Stream.zip(1..520), reduce: [] do
          losses ->
            Instance.player_moved(zone, mover, {ax + x, ay, az + 50.0}, {0.0, 0.0, 0.0})
            Process.sleep(125)
            lost = @sturdy - health.() - Enum.sum(Enum.map(losses, &elem(&1, 1)))
            if lost > 0, do: [{n * 125, lost} | losses], else: losses
        end

      lost = Enum.sum(Enum.map(losses, &elem(&1, 1)))
      assert sstate(zone, Avatus, av).phase == 1
      assert lost < 50_000, "lost #{lost}: #{inspect(Enum.reverse(losses))}"
      drain_packets()
    end

    test "grids and Holo Hands or Cannons by main phase; the portals at 75 % (two color rooms) and 50 %; the Final Showdown at 25 %; the kill completes the raid and opens the exit" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = raid_zone()
      {ax, ay, az} = @avatus_at
      tank = join(zone, {ax + 4.0, ay, az})
      for v <- [:alpha, :beta, :delta], do: kill_pair(zone, tank, v)
      av = unit(zone, @avatus, @avatus_at)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, av), :script_flags, %{})[:invulnerable] end, 3_000), "Avatus opens"
      assert Instance.get_creature(zone, av).entity.max_health == 72_000_016

      {:ok, :damaged, _} = damage(zone, av, tank, 10)
      assert eventually(fn -> sstate(zone, Avatus, av).phase == 1 end, 2_000)
      # (the Gun Grid is not built: phase 1 has no grid)
      fire(zone, Avatus, av, :on_timer, [:grid, nil])
      assert sstate(zone, Avatus, av).grids == 0
      refute 45_321 in casts(zone), "the grid that covers the whole floor"
      fire(zone, Avatus, av, :on_timer, [:holo, nil])
      assert eventually(fn -> length(creatures_of(zone, 48_977, @avatus_at, 60.0)) == 2 end, 3_000), "two Holo Hands"

      # 75 %: the portals, two color rooms; Avatus can't be hurt
      health_pct(zone, av, tank, 74)
      assert eventually(fn -> sstate(zone, Avatus, av).portals == 1 end, 2_000)
      assert eventually(fn -> unit(zone, 46_267, @avatus_at, 60.0) && unit(zone, 32_272, @avatus_at, 60.0) end, 3_000), "yellow and green"
      assert {:error, :invulnerable} = damage(zone, av, tank, 10)

      yellow = unit(zone, 46_267, @avatus_at, 60.0)
      green = unit(zone, 32_272, @avatus_at, 60.0)
      {:ok, :killed, _} = damage(zone, yellow, tank, Instance.get_creature(zone, yellow).entity.health + 1)
      assert eventually(fn -> status_of(zone, 2513) == :succeeded end, 3_000), "Treading Carefully"
      refute sstate(zone, Avatus, av).room_bosses == []
      {:ok, :killed, _} = damage(zone, green, tank, Instance.get_creature(zone, green).entity.health + 1)
      assert eventually(fn -> sstate(zone, Avatus, av).room_bosses == [] end, 3_000)
      assert eventually(fn -> sstate(zone, Avatus, av).phase == 2 end, 3_000), "phase 2"
      assert eventually(fn -> status_of(zone, 2516) == :succeeded end, 3_000)
      assert {:ok, :damaged, _} = damage(zone, av, tank, 10)
      fire(zone, Avatus, av, :on_timer, [:grid, nil])
      assert 46_047 in casts(zone), "Laser Grid"
      fire(zone, Avatus, av, :on_timer, [:holo, nil])
      assert eventually(fn -> length(creatures_of(zone, 47_771, @avatus_at, 60.0)) == 3 end, 3_000), "three Lateral Shot Cannons"
      # They stand and fight with what they have; when their time is up they go, and Avatus fights on.
      cannons = for c <- creatures_of(zone, 47_771, @avatus_at, 60.0), do: c.entity.guid
      cannon = hd(cannons)
      join_fight(zone, cannon, [tank])
      for n <- 0..1, do: fire(zone, Encounter, cannon, :on_timer, [{:ability, n}, nil])
      assert eventually(fn -> 45_113 in casts(zone) and 45_265 in casts(zone) end, 8_000), "the cannon's two attacks"
      assert %{ai: %{state: :combat}, entity: %{health: left}} = Instance.get_creature(zone, cannon)
      assert left > 0
      fire(zone, Avatus, av, :on_timer, [{:holo_gone, {:holo, sstate(zone, Avatus, av).adds}}, nil])
      assert eventually(fn -> not Enum.any?(creatures_of(zone, 47_771, @avatus_at, 60.0), &(&1.entity.guid in cannons)) end, 3_000), "their time is up"
      assert sstate(zone, Avatus, av).phase == 2
      assert {:ok, :damaged, _} = damage(zone, av, tank, 10)

      # 50 %: red and blue; Tactical Strike lost by the clock
      health_pct(zone, av, tank, 49)
      assert eventually(fn -> sstate(zone, Avatus, av).portals == 2 end, 2_000)
      assert eventually(fn -> unit(zone, 46_268, @avatus_at, 60.0) && unit(zone, 46_266, @avatus_at, 60.0) end, 3_000), "red and blue"
      fire(zone, Avatus, av, :on_timer, [:tactical_strike, nil])
      assert eventually(fn -> status_of(zone, 2515) == :failed end, 3_000), "Tactical Strike lost"

      for id <- [46_268, 46_266] do
        g = unit(zone, id, @avatus_at, 60.0)
        {:ok, :killed, _} = damage(zone, g, tank, Instance.get_creature(zone, g).entity.health + 1)
      end

      assert eventually(fn -> sstate(zone, Avatus, av).phase == 3 end, 3_000), "phase 3"
      assert eventually(fn -> status_of(zone, 2514) == :succeeded end, 3_000)
      fire(zone, Avatus, av, :on_timer, [:grid, nil])
      assert 46_066 in casts(zone), "Threat Deterrent Grid"

      # 25 %: the Final Showdown
      health_pct(zone, av, tank, 24)
      assert eventually(fn -> sstate(zone, Avatus, av).showdown end, 2_000)
      assert eventually(fn -> creatures_of(zone, 32_378, @avatus_at, 60.0) != [] end, 3_000), "the Caretaker"
      fire(zone, Avatus, av, :on_timer, [:clash, nil])
      assert 45_779 in casts(zone), "Clashing Forces"
      assert eventually(fn -> length(creatures_of(zone, 47_771, @avatus_at, 60.0)) >= 2 end, 3_000), "cannons come with it"

      {:ok, :killed, _} = damage(zone, av, tank, Instance.get_creature(zone, av).entity.health + 1)
      assert eventually(fn -> public_events(zone)[157].status == :success end, 5_000), "the event completes"
      assert eventually(fn -> status_of(zone, 399) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 2583) == :succeeded end, 3_000), "Immortal: Avatus"
      assert eventually(fn -> status_of(zone, 2512) == :succeeded end, 3_000), "The Final Showdown"
      assert eventually(fn -> creatures_of(zone, 65_316, {618.0, -196.0, -156.0}, 5.0) != [] end, 3_000), "the exit portal"
      assert_receive {:event, :instance_completed, %{world_id: @world, outcome: "success"}}, 5_000
      drain_packets()
    end
  end

  defp vortex(:alpha), do: {-14_307.55, -551.83, 17_876.13}
  defp vortex(:beta), do: {-4052.0, -578.0, 17_879.0}
  defp vortex(:delta), do: {9742.0, -526.0, 17_874.0}

  defp est_health(creature_id) do
    doc()["encounters"] |> Enum.flat_map(&(&1["creatures"] || [])) |> Enum.find_value(&if(&1["creature_id"] == creature_id, do: &1["est_max_health"]))
  end
end
