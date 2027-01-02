defmodule BezgelorWorld.Script.GeneticArchivesTest do
  @moduledoc """
  The Genetic Archives (world 1462): the data (every boss, miniboss, unit and
  trash kit labelled and bound; Level 1 facts: entrances, the weekly lockout
  of bosses and minibosses, event 159) and the encounter scripts in a real
  raid instance with the client oracle on every packet
  (`BezgelorWorld.ScriptCase`). Long timers are fired through `trigger/4`
  (the hook the timer would call); spells, targets and thresholds are the
  JSON's and the modules'.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [ahead: 3, cast: 4]

  alias BezgelorData.Instances
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Context, Encounter, Registry}
  alias BezgelorWorld.Scripts.GeneticArchives, as: Raid
  alias BezgelorWorld.Scripts.GeneticArchives.{DreadphageOhmna, ExperimentX89, Kuralak, PhageMaw, PhagebornConvergence, PhagetechPrototypes}

  @world 1462
  @sturdy 100_000_000

  @x89 49_198
  @kuralak 52_969
  @commander 54_032
  @phage_maw 52_974
  @god 53_608
  @ohmna 49_395

  @x89_at {-1147.05, -111.38, -520.53}
  @kuralak_at {169.48, -110.42, -489.55}
  @prototypes_at {1848.04, -306.6, -121.89}
  @phage_maw_at {3734.31, -305.5, -124.5}
  @convergence_at {2793.25, -341.14, -1126.37}
  @ohmna_at {2793.2, -446.44, -119.62}

  defp doc, do: Instances.for_world(@world)
  defp labelled?(provenance), do: provenance in ~w(derived reference guess)

  # -- the data --------------------------------------------------------------------------------

  describe "the data" do
    test "six bosses, ten minibosses, the units and every trash kit have a labelled script bound to their creature" do
      ids = Enum.map(doc()["encounters"], & &1["id"])
      assert Enum.take(ids, 6) == ~w(experiment_x89 kuralak phagetech_prototypes phage_maw phageborn_convergence dreadphage_ohmna)
      assert length(ids) == 16

      for e <- doc()["encounters"] ++ doc()["units"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} provenance"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""

        for id <- Map.values(e["creature_id"]) do
          assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} (#{e["id"]}) bound once"
          assert module == Encounter or String.starts_with?(inspect(module), "BezgelorWorld.Scripts.GeneticArchives")
        end

        for p <- e["script"]["encounter"]["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- e["script"]["encounter"]["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} #{a["name"]}"
          phase_ids = Enum.map(e["script"]["encounter"]["phases"], & &1["id"])
          for ph <- a["phases"] || [], do: assert(ph in phase_ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end
    end

    test "every spell a script casts exists in the client data" do
      spells =
        for e <- doc()["encounters"] ++ doc()["units"] ++ doc()["trash"], a <- e["script"]["encounter"]["abilities"], a["spell4_id"], do: a["spell4_id"]

      module_spells = [47_316, 47_285, 47_286, 58_707, 60_120, 60_121, 60_845, 60_161, 60_366, 58_408, 56_589, 60_446, 58_564, 57_837, 57_850, 59_801, 59_802,
                       66_646, 66_635, 66_475, 66_487, 66_490, 59_709, 56_517, 60_612, 60_614, 57_215, 57_225, 56_985, 56_945, 60_442, 58_399, 60_367, 60_349,
                       60_377, 57_284, 57_838, 57_232, 59_741, 58_479, 58_476, 58_494, 47_975, 47_494, 72_641, 58_817, 72_662, 72_701]

      for id <- Enum.uniq(spells ++ module_spells), do: assert({:ok, _} = BezgelorData.Store.get(:spells, id), "Spell4 #{id}")
    end

    # Symbiotic Reconstruction revives a fallen Symbiote (not modelled); of the "Four Horsemen" the guides
    # give Repulsive Recharge to the Wartorn Phageborn and the Plaguebearer only.
    test "in the trash packs only the Wartorn Phageborn and the Plaguebearer cast their heal" do
      casters = for t <- doc()["trash"], a <- t["script"]["encounter"]["abilities"], a["spell4_id"] in [56_619, 61_471], do: {t["creature_id"]["normal"], a["spell4_id"]}
      assert Enum.sort(casters) == [{55_041, 61_471}, {55_042, 61_471}]

      for id <- [53_020, 55_040, 55_043] do
        assert %{} = kit = Enum.find(doc()["trash"], &(&1["creature_id"]["normal"] == id))
        assert [%{"provenance" => "guess"}] = kit["script"]["encounter"]["abilities"], "creature #{id} keeps its other ability"
      end
    end

    test "the creatures the scripts spawn exist" do
      for id <- [53_031, 53_535, 54_029, 54_030, 54_031, 58_500, 58_502, 54_055, 54_056, 53_102, 53_173, 54_289, 52_963, 52_964, 52_968, 52_970, 52_971,
                 53_324, 53_307, 53_617, 49_695, 49_503, 50_841, 54_609, 62_881, 59_792, 54_969, 53_579] do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "Creature2 #{id}"
      end
    end

    test "Level 1: entrance portal in Western Grimvault, start, exit portal, a weekly raid lockout that any boss or miniboss kill saves" do
      assert {:ok, %{direction: :enter, world_id: @world}} = BezgelorWorld.Instances.portal(59_199)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(54_969)
      assert %{position: {x, _, z}, world_location_id: 24_083} = Instances.start(doc())
      assert_in_delta x, -463.5, 0.1
      assert_in_delta z, 240.2, 0.1
      assert %{world_id: 1061} = Instances.open_world_entrance(doc())
      assert Instances.lockout_period(doc()) == :weekly
      assert Instances.max_players(doc()) == 20

      saves = Instances.encounter_creatures(doc())
      # bosses, the Prototypes' four bots, and every miniboss
      for id <- [@x89, @kuralak, @phage_maw, @god, @ohmna, 54_029, 54_030, 54_031, 54_032, 56_178, 56_184, 56_377, 54_968, 54_785, 54_787, 56_174, 56_106, 54_935, 55_066] do
        assert Map.has_key?(saves, id), "#{id} saves the lockout"
      end

      assert saves[54_031] == "phagetech_prototypes"
      # the Convergence's bosses are units: only the god unit's death saves it
      refute Map.has_key?(saves, 52_970)

      for id <- [@x89, @kuralak, @ohmna], do: assert(%{tier: :raid_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 50), "creature #{id}")
    end

    test "event 159: the raid's order (Act 1, the seal, Ohmna), bonus objectives and credit" do
      d = Definitions.get(159)
      assert d.scope == :instance
      assert d.sequence == [[2433], [2388, 2389, 2390, 2391], [415]]
      assert 410 in d.bonus and 2702 in d.bonus and 2577 in d.bonus
      assert %{kill: [49_395]} = d.credit[415]
    end

    test "the tuning holds for both keys of the raid's one difficulty" do
      for e <- Enum.take(doc()["encounters"], 6), e["id"] != "phageborn_convergence" do
        t = e["script"]["encounter"]["tuning"]
        assert t["normal"] == t["veteran"], e["id"]
        assert is_integer(t["normal"]["health"])
      end
    end
  end

  # -- pure geometry -----------------------------------------------------------------------------

  describe "Experiment X-89's floor" do
    test "61 hexagonal platforms (circumradius 11, 19.05 m apart) fill the radius-80 arena" do
      hexes = ExperimentX89.hexes(@x89_at)
      assert map_size(hexes) == 61
      {ax, _, az} = @x89_at
      {cx, cz} = hexes[{0, 0}]
      {nx, nz} = hexes[{1, 0}]
      assert_in_delta :math.sqrt((nx - cx) * (nx - cx) + (nz - cz) * (nz - cz)), 19.05, 0.01
      assert Enum.all?(hexes, fn {_, {x, z}} -> :math.sqrt((x - ax) * (x - ax) + (z - az) * (z - az)) <= 80.0 end)

      assert ExperimentX89.platform_at(hexes, {ax + 9.5, -111.0, az}) == {0, 0}
      assert ExperimentX89.platform_at(hexes, {ax + 200.0, -111.0, az}) == nil
      assert ExperimentX89.platform_at(Map.delete(hexes, {0, 0}), {ax, -111.0, az}) == nil
    end

    test "Shattering Shockwave's line touches the platforms ahead, the farthest last" do
      hexes = ExperimentX89.hexes(@x89_at)
      {ax, ay, az} = @x89_at
      line = ExperimentX89.shockwave_line(hexes, @x89_at, {ax + 10.0, ay, az})
      assert hd(line) == {0, 0}
      {lx, _} = hexes[List.last(line)]
      assert lx > ax + 60.0
    end

    # Its row 47271 is 12 m wide. Down a column of platforms, whose neighbours' middles lie 16.5 m to either side, it
    # touches the column alone; 24 m wide it took the platforms on both sides too.
    test "Shattering Shockwave's line is 12 m wide: the platforms beside it stand" do
      hexes = ExperimentX89.hexes(@x89_at)
      {ax, ay, az} = @x89_at

      assert ExperimentX89.shockwave_line(hexes, @x89_at, {ax, ay, az + 10.0}) == [{0, 0}, {0, 1}, {0, 2}, {0, 3}, {0, 4}]

      assert Enum.any?(BezgelorData.Store.get_spell4_telegraphs(47_271), &match?(%{damageShapeEnum: 7, param00: 12.0, param02: 85.0}, &1))
    end
  end

  # -- the raid instance -------------------------------------------------------------------------

  defp raid_zone(opts \\ []) do
    overrides = Keyword.get(opts, :specs, %{})

    scripts =
      for b <- Registry.all(), b.type in [:creature, :map], b.type == :creature or b.id == @world do
        {b.type, [b.id], b.module, Map.get(overrides, b.id, b.args)}
      end

    zone =
      start_zone(
        world_id: @world,
        instance_id: 700_000 + System.unique_integer([:positive]),
        instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: Keyword.get(opts, :defeated, [])},
        scripts: scripts
      )

    assert eventually(fn -> public_events(zone)[159] end, 5_000), "event 159 did not start: #{inspect(script_errors(zone), limit: 4)}"
    zone
  end

  defp join(zone, position, id \\ 7_701) do
    guid = enter(zone, connection(), position: position, id: id, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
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

  defp fire(zone, module, owner, hook, args), do: Instance.scripts(zone, {:trigger, script_id(zone, module, owner), hook, args})

  defp map_state(zone), do: sstate(zone, Raid, nil)

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp alive?(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health > 0
  end

  defp status_of(zone, objective) do
    case public_events(zone)[159] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  # `esper` gets a big lead on `boss` and summons a Tier 8 Geist, which the boss then fights.
  defp geist_on(zone, boss, esper) do
    {:ok, :damaged, _} = damage(zone, boss, esper, 200_000)
    :ok = cast(zone, esper, {:spell4, 55_895}, 0)
    assert geist = eventually(fn -> :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[esper] |> Map.get(:pets, %{}) |> Map.keys() |> List.first() end, 3_000), "no Geist"
    assert eventually(fn -> Instance.get_creature(zone, boss).ai.target_guid == geist end, 3_000), "the boss does not turn to the Geist"
    geist
  end

  defp stand(zone, guid, at), do: :ok = Instance.update_creature(zone, guid, &(&1 |> Map.delete(:move) |> put_in([:entity, Access.key(:position)], at)))
  defp threat_order(zone, guid), do: Instance.get_creature(zone, guid).ai.threat_table |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.map(&elem(&1, 0))

  defp casts(zone), do: for({_, {:cast, _, spell, _}} <- actions(zone), do: spell)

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
    test "spawns the bosses (tuned), minibosses and trash; Ohmna sealed; the Prototypes' bots on their pedestals; the Convergence's roster" do
      zone = raid_zone()
      x89 = unit(zone, @x89, @x89_at)
      assert Instance.get_creature(zone, x89).entity.max_health == 23_170_014

      assert unit(zone, 56_377, {-464.18, -93.36, -490.14}), "Fetid Miscreation"
      assert creatures_of(zone, 55_040, {170.0, -96.0, -306.0}, 10.0) != [], "the Four Horsemen"

      ohmna = unit(zone, @ohmna, @ohmna_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, ohmna), :script_flags, %{})[:invulnerable] end, 3_000), "Ohmna sealed"

      for id <- [54_029, 54_030, 54_031], do: assert(unit(zone, id, @prototypes_at, 150.0), "bot #{id}")
      aug = unit(zone, 54_029, @prototypes_at, 150.0)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, aug), :script_flags, %{})[:invulnerable] end, 3_000), "an inactive bot can't be hurt"

      roster = PhagebornConvergence.roster()
      assert length(roster) == 4

      for role <- roster,
          do: assert(unit(zone, PhagebornConvergence.members()[role], @convergence_at, 40.0), "#{role} spawned")

      assert length(creatures_of(zone, 53_031, @kuralak_at, 60.0)) == 10, "Kuralak's ten pillars"
      assert script_errors(zone) == []
    end

    test "Experiment X-89: Corruption Globule takes the platform under its target, who falls; Strain Bomb's carrier is safe and put back" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      tank = join(zone, {ax + 3.0, ay, az})
      other = join(zone, {ax + 16.5, ay, az + 9.525}, 7_702)
      x89 = unit(zone, @x89, @x89_at)
      {:ok, :damaged, _} = damage(zone, x89, tank, 10)
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).phase == 1 end, 2_000)

      fire(zone, ExperimentX89, x89, :on_timer, [:globule, nil])
      assert 47_316 in casts(zone)

      assert %{target: ^other} = sstate(zone, ExperimentX89, x89).globule
      fire(zone, ExperimentX89, x89, :on_timer, [:globule_explode, nil])

      s = sstate(zone, ExperimentX89, x89)
      assert s.lost == 1
      assert ExperimentX89.platform_at(s.hexes, {ax + 16.5, ay, az + 9.525}) == nil

      # two floor checks off the floor: the fall
      fire(zone, ExperimentX89, x89, :on_timer, [:floor, nil])
      assert alive?(zone, other)
      fire(zone, ExperimentX89, x89, :on_timer, [:floor, nil])
      assert eventually(fn -> not alive?(zone, other) end, 2_000), "the player fell"
      assert alive?(zone, tank)

      # Strain Bomb (the other player is dead: on the tank); its carrier is immune to the fall
      fire(zone, ExperimentX89, x89, :on_timer, [:strain_bomb, nil])
      assert %{target: ^tank} = sstate(zone, ExperimentX89, x89).bomb
      :ok = Instance.update_entity(zone, tank, &%{&1 | position: {ax + 150.0, ay, az}})
      fire(zone, ExperimentX89, x89, :on_timer, [:floor, nil])
      fire(zone, ExperimentX89, x89, :on_timer, [:floor, nil])
      assert alive?(zone, tank), "the carrier does not fall"
      fire(zone, ExperimentX89, x89, :on_timer, [:bomb_explode, nil])

      assert eventually(fn ->
               {:ok, %{position: {px, _, _}}} = Instance.get_entity(zone, tank)
               px < ax + 80.0
             end, 3_000), "put back on the floor"
      drain_packets()
    end

    for {name, spell} <- [{"Atomic Surge", 32_351}, {"Plasma Blast", 32_342}] do
      test "Kuralak refuses #{name}'s control without rejecting its damage" do
        zone = raid_zone()
        boss = unit(zone, @kuralak, @kuralak_at)
        hold_timers(zone, script_id(zone, Kuralak, boss))
        leader = join(zone, ahead(@kuralak_at, 0.0, 4.0))
        off_tank = join(zone, ahead(@kuralak_at, :math.pi(), 4.0), 7_702)

        # Eliminate a random deflect of the damage row without touching the encounter's control immunity.
        :ok =
          Instance.update_creature(zone, boss, fn c ->
            update_in(c.entity, fn entity ->
              properties =
                Map.merge(Map.get(entity, :properties) || %{}, %{33 => 0.0, 101 => 0.0})

              Map.put(entity, :properties, properties)
            end)
          end)

        assert {:ok, :damaged, _} = damage(zone, boss, leader, 100_000)
        assert {:ok, :damaged, _} = damage(zone, boss, off_tank, 10)
        before = Instance.get_creature(zone, boss)
        assert before.ai.target_guid == leader

        assert :ok = cast(zone, off_tank, {:spell4, unquote(spell)}, boss)

        assert after_cast =
                 eventually(
                   fn ->
                     c = Instance.get_creature(zone, boss)
                     if c.entity.health < before.entity.health, do: c
                   end,
                   3_000
                 )

        assert after_cast.ai.threat_table[leader] == 100_000
        assert after_cast.ai.threat_table[off_tank] in 11..99_998

        refute Enum.any?(Map.get(after_cast, :auras, %{}), fn {_id, aura} ->
                 aura[:cc_state] == 13
               end)

        assert {:ok, :damaged, _} = damage(zone, boss, off_tank, 1)
        assert Instance.get_creature(zone, boss).ai.target_guid == leader
      end
    end

    test "Experiment X-89: the player his Shockwave was aimed at leaves during its bar: the platform on its line breaks" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      tank = join(zone, {ax + 6.0, ay, az})
      # (the next in his threat stands on another side of him)
      other = join(zone, {ax, ay, az + 12.0}, 7_702)
      x89 = unit(zone, @x89, @x89_at)
      hold_timers(zone, script_id(zone, ExperimentX89, x89))
      {:ok, :damaged, _} = damage(zone, x89, tank, 1_000)
      {:ok, :damaged, _} = damage(zone, x89, other, 10)
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).phase == 1 end, 2_000)
      floor = sstate(zone, ExperimentX89, x89).hexes

      abilities = Enum.find(doc()["encounters"], &(&1["id"] == "experiment_x89"))["script"]["encounter"]["abilities"]
      shockwave = Enum.find_index(abilities, &(&1["spell4_id"] == 47_271))
      fire(zone, ExperimentX89, x89, :on_timer, [{:ability, shockwave}, nil])
      assert eventually(fn -> 47_271 in casts(zone) end, 5_000), "no Shockwave"
      Instance.leave(zone, tank)

      assert eventually(fn -> Instance.get_creature(zone, x89).ai.target_guid == other end, 1_000), "he does not turn on the other"
      assert sstate(zone, ExperimentX89, x89).lost == 0, "the bar still runs"
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).lost == 1 end, 5_000), "no platform broke"

      assert [id] = Map.keys(floor) -- Map.keys(sstate(zone, ExperimentX89, x89).hexes)
      {hx, hz} = floor[id]
      assert hx - ax > 50.0 and abs(hz - az) < 25.0, "the platform #{inspect({hx - ax, hz - az})} from him broke"
      drain_packets()
    end

    test "Experiment X-89: the platform is on the line he faces, wherever his target stands by then" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      tank = join(zone, {ax + 10.0, ay, az})
      x89 = unit(zone, @x89, @x89_at)
      script = script_id(zone, ExperimentX89, x89)
      hold_timers(zone, script)
      {:ok, :damaged, _} = damage(zone, x89, tank, 1_000)
      assert eventually(fn -> Instance.get_creature(zone, x89).ai.target_guid == tank end, 2_000)

      state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      floor = sstate(zone, ExperimentX89, x89)
      ahead = {ax, ay, az + 10.0}
      yaw = BezgelorCore.Telegraph.angle_to(@x89_at, ahead)
      state = put_in(state.zone_creatures.creatures[x89].entity.rotation, {yaw, 0.0, 0.0})
      state = put_in(state.zone_creatures.creatures[x89].entity.position, @x89_at)
      gone = %{state | player_info: Map.delete(state.player_info, tank), entities: Map.delete(state.entities, tank)}

      for state <- [state, gone] do
        ctx = Context.new(state, script, x89, floor, nil, %{}, System.monotonic_time(:millisecond))
        assert {_, %{lost: 1, hexes: left}} = ExperimentX89.on_spell_hit(47_271, [], ctx)
        assert Map.keys(floor.hexes) -- Map.keys(left) == [List.last(ExperimentX89.shockwave_line(floor.hexes, @x89_at, ahead))]
      end

      drain_packets()
    end

    test "Kuralak: she vanishes behind an outer pillar (interrupt armor 1); an interrupt brings her back; 70 % is phase 2" do
      zone = raid_zone()
      {ax, ay, az} = @kuralak_at
      player = join(zone, {ax + 4.0, ay, az})
      k = unit(zone, @kuralak, @kuralak_at)
      {:ok, :damaged, _} = damage(zone, k, player, 10)
      assert eventually(fn -> sstate(zone, Kuralak, k).phase == 1 end, 2_000)
      assert 60_120 in casts(zone), "Archive Overload at the pull"

      fire(zone, Kuralak, k, :on_timer, [:vanish, nil])
      s = sstate(zone, Kuralak, k)
      assert s.hidden and s.hide_pillar in s.outer
      fire(zone, Kuralak, k, :on_timer, [:hide_cast, nil])
      assert_action(zone, {:set_interrupt_armor, :self, 1})
      assert 60_845 in casts(zone)

      fire(zone, Kuralak, k, :on_interrupted, [[60_845]])
      refute sstate(zone, Kuralak, k).hidden
      assert 60_161 in casts(zone)

      health_pct(zone, k, player, 65)
      assert eventually(fn -> sstate(zone, Kuralak, k).phase == 2 end, 2_000)
      assert_action(zone, {:cast, {:spawned, :outer_pillar}, 58_408, _})
      drain_packets()
    end

    test "Kuralak's eggs: Cultivate incubates players; interrupting the cocoon frees them; the fifth Cultivate (16 eggs) is the enrage" do
      zone = raid_zone()
      {ax, ay, az} = @kuralak_at
      tank = join(zone, {ax + 4.0, ay, az})
      a = join(zone, {ax - 6.0, ay, az}, 7_702)
      k = unit(zone, @kuralak, @kuralak_at)
      {:ok, :damaged, _} = damage(zone, k, tank, 10)
      health_pct(zone, k, tank, 60)
      assert eventually(fn -> sstate(zone, Kuralak, k).phase == 2 end, 2_000)

      fire(zone, Kuralak, k, :on_timer, [:cultivate, nil])
      assert_action(zone, {:apply_aura, ^a, 58_564})
      cocoon = unit(zone, 53_535, {ax - 6.0, ay, az}, 3.0)
      assert cocoon
      fire(zone, Kuralak, k, :on_timer, [{:egg, a}, nil])
      assert sstate(zone, Kuralak, k).eggs == %{cocoon => a}

      Instance.scripts(zone, {:trigger, Enum.find_value(script_list(zone), &if(&1.owner == cocoon, do: &1.id)), :on_interrupted, [[57_837]]})
      assert eventually(fn -> sstate(zone, Kuralak, k).eggs == %{} end, 2_000), "freed"
      assert_action(zone, {:remove_aura, ^a, 58_564})

      for _ <- 1..3, do: fire(zone, Kuralak, k, :on_timer, [:cultivate, nil])
      assert alive?(zone, tank)
      fire(zone, Kuralak, k, :on_timer, [:cultivate, nil])
      assert eventually(fn -> not alive?(zone, tank) end, 2_000), "16 eggs: the raid dies"
      drain_packets()
    end

    # GitHub #1039: the egg is put on without a cast, so the plane is asked when she picks.
    test "Kuralak's eggs: none for a player in Void Slip's Void" do
      zone = raid_zone()
      {ax, ay, az} = @kuralak_at
      tank = join(zone, {ax + 4.0, ay, az})
      a = join(zone, {ax - 6.0, ay, az}, 7_702)
      k = unit(zone, @kuralak, @kuralak_at)
      {:ok, :damaged, _} = damage(zone, k, tank, 10)
      health_pct(zone, k, tank, 60)
      assert eventually(fn -> sstate(zone, Kuralak, k).phase == 2 end, 2_000)
      hold_timers(zone, script_id(zone, Kuralak, k))

      in_the_void? = slip_into_void(zone, a)
      before = sstate(zone, Kuralak, k).cultivates
      fire(zone, Kuralak, k, :on_timer, [:cultivate, nil])
      assert sstate(zone, Kuralak, k).cultivates == before + 1
      assert creatures_of(zone, 53_535, {ax - 6.0, ay, az}, 3.0) == []
      assert in_the_void?.()
      drain_packets()
    end

    test "Phagetech Prototypes: the Commander at the pull, the Augmentor next; a bot at 3 % shuts down; four down and they die together" do
      zone = raid_zone()
      {ax, ay, az} = @prototypes_at
      player = join(zone, {ax + 4.0, ay, az})
      cmd = unit(zone, @commander, @prototypes_at)
      {:ok, :damaged, _} = damage(zone, cmd, player, 10)
      assert eventually(fn -> sstate(zone, PhagetechPrototypes, cmd).active == [:commander] end, 2_000)

      fire(zone, PhagetechPrototypes, cmd, :on_timer, [:second_bot, nil])
      assert sstate(zone, PhagetechPrototypes, cmd).active == [:commander, :augmentor]
      assert 59_802 in casts(zone), "Powering Up"
      fire(zone, PhagetechPrototypes, cmd, :on_timer, [{:activate, :augmentor}, nil])
      aug = unit(zone, 54_029, @prototypes_at, 150.0)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, aug), :script_flags, %{})[:invulnerable] end, 2_000)

      fire(zone, PhagetechPrototypes, cmd, :on_timer, [:rotate, nil])
      assert sstate(zone, PhagetechPrototypes, cmd).active == [:augmentor, :protector]
      assert 59_801 in casts(zone), "Powering Down"

      health_pct(zone, aug, player, 2)
      assert eventually(fn -> :augmentor in sstate(zone, PhagetechPrototypes, cmd).down end, 2_000)
      assert Instance.get_creature(zone, aug).entity.health > 0

      for role <- [:protector, :fabricator, :commander], do: fire(zone, PhagetechPrototypes, cmd, :on_signal, [:bot_down, role])
      assert eventually(fn -> Instance.get_creature(zone, cmd).ai.state == :dead end, 3_000), "the Commander dies with the others"
      assert eventually(fn -> Instance.get_creature(zone, aug).ai.state == :dead end, 3_000)
      assert eventually(fn -> status_of(zone, 2575) == :succeeded end, 3_000), "Immortal: Phagetech Prototypes held"
      drain_packets()
    end

    test "Phage Maw: batteries carried into the generators; 18 in and he lands; the air phase ends in Crater, survived inside the shield" do
      zone = raid_zone()
      {ax, ay, az} = @phage_maw_at
      player = join(zone, {ax + 50.0, ay, az})
      helper = join(zone, {ax + 50.0, ay, az + 4.0}, 7_702)
      maw = unit(zone, @phage_maw, @phage_maw_at)
      assert {:error, :invulnerable} = damage(zone, maw, player, 10)

      {[gen | _], [bat | _]} = PhageMaw.layout(@phage_maw_at)
      Instance.player_moved(zone, player, bat, {0.0, 0.0, 0.0})
      assert eventually(fn -> Map.has_key?(sstate(zone, PhageMaw, maw).carrying, player) end, 3_000), "picked up a battery"
      Instance.player_moved(zone, player, gen, {0.0, 0.0, 0.0})
      assert eventually(fn -> sstate(zone, PhageMaw, maw).deposited == 1 end, 3_000), "put it in"

      # The rest through the hooks (17 more).
      gens = [{:generator, 0}, {:generator, 1}, {:generator, 2}]

      for n <- 2..18 do
        g = Enum.at(gens, div(n - 1, 6))
        fire(zone, PhageMaw, maw, :on_signal, [:battery_touched, %{battery: hd(spawned_batteries(zone, maw)), player: player}])
        fire(zone, PhageMaw, maw, :on_signal, [:generator_reached, %{generator: generator_guid(zone, maw, g), player: player}])
      end

      assert eventually(fn -> sstate(zone, PhageMaw, maw).stage == :ground end, 3_000)
      assert eventually(fn -> Instance.get_creature(zone, maw).ai.state == :combat end, 3_000), "he lands and fights"
      assert 56_517 in casts(zone)

      fire(zone, PhageMaw, maw, :on_timer, [{:bomb_wave, 1}, nil])
      assert eventually(fn -> length(creatures_of(zone, 54_289, @phage_maw_at, 60.0)) == 4 end, 3_000), "four bombs"

      for b <- creatures_of(zone, 54_289, @phage_maw_at, 60.0), do: damage(zone, b.entity.guid, player, b.entity.health + 1)
      fire(zone, PhageMaw, maw, :on_timer, [:take_off, nil])
      assert sstate(zone, PhageMaw, maw).stage == :air
      fire(zone, PhageMaw, maw, :on_timer, [:crater, nil])
      carrier = sstate(zone, PhageMaw, maw).shield_carrier
      assert carrier in [player, helper]
      other = if carrier == player, do: helper, else: player
      {:ok, %{position: cp}} = Instance.get_entity(zone, carrier)
      :ok = Instance.update_entity(zone, other, &%{&1 | position: cp})
      fire(zone, PhageMaw, maw, :on_timer, [:crater_hit, nil])
      assert sstate(zone, PhageMaw, maw).stage == :ground
      assert alive?(zone, player) and alive?(zone, helper)
      drain_packets()
    end

    # A Tier 8 Geist (55895) takes 75% of its Esper's threat and the boss turns to it: the tank is still the player.
    test "Experiment X-89 fights the tank's Geist: the 4th Strain Bomb is the tank's, the Globule another's; Shockwave and Leap go for the Geist" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      esper = join(zone, {ax + 3.0, ay, az})
      other = join(zone, {ax + 16.5, ay, az + 9.525}, 7_702)
      x89 = unit(zone, @x89, @x89_at)
      hold_timers(zone, script_id(zone, ExperimentX89, x89))
      {:ok, :damaged, _} = damage(zone, x89, other, 1_000)
      geist = geist_on(zone, x89, esper)
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).phase == 1 end, 2_000)

      for _ <- 1..8 do
        fire(zone, ExperimentX89, x89, :on_timer, [:globule, nil])
        assert sstate(zone, ExperimentX89, x89).globule.target == other, "Corruption Globule is for a player other than the tank"
      end

      targets =
        for _ <- 1..4 do
          fire(zone, ExperimentX89, x89, :on_timer, [:strain_bomb, nil])
          sstate(zone, ExperimentX89, x89).bomb.target
        end

      assert targets == [other, other, other, esper], "every 4th Strain Bomb is the tank's"

      stand(zone, geist, {ax + 10.0, ay, az})
      fire(zone, ExperimentX89, x89, :on_spell_hit, [47_271, []])
      assert sstate(zone, ExperimentX89, x89).lost == 1, "Shattering Shockwave breaks a platform on its line to the Geist"

      stand(zone, geist, {ax + 60.0, ay, az})
      fire(zone, ExperimentX89, x89, :on_timer, [:leap_check, nil])
      assert_action(zone, {:cast, :self, 58_707, ^geist})
      drain_packets()
    end

    test "Experiment X-89 casts his Shockwave at a Geist: it takes no damage, its owner beside it does, and the platform breaks" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      esper = join(zone, {ax + 10.0, ay, az})
      x89 = unit(zone, @x89, @x89_at)
      hold_timers(zone, script_id(zone, ExperimentX89, x89))
      # (none but the Shockwave strikes)
      :ok = Instance.update_creature(zone, x89, &Map.put(&1, :auto_attack, false))
      geist = geist_on(zone, x89, esper)
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).phase == 1 end, 2_000)

      # Neither of them deflects it (33, 101).
      for guid <- [geist, x89], do: :ok = Instance.update_creature(zone, guid, &put_in(&1.entity, Map.put(&1.entity, :properties, %{33 => 0.0, 101 => 0.0})))
      %{health: whole} = Instance.get_creature(zone, geist).entity
      {:ok, %{health: before}} = Instance.get_entity(zone, esper)

      # Cast as the encounter casts it: turned to its target.
      %{position: at} = Instance.get_creature(zone, geist).entity
      yaw = BezgelorCore.Telegraph.angle_to(Instance.get_creature(zone, x89).entity.position, at)
      :ok = Instance.update_creature(zone, x89, &put_in(&1, [:entity, Access.key(:rotation)], {yaw, 0.0, 0.0}))
      request = %{spell4_id: 47_271, target_id: geist, target_position: at, user_initiated: false}
      send(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), {:creature_delayed_cast, x89, request})

      assert sstate(zone, ExperimentX89, x89).lost == 0
      assert eventually(fn -> sstate(zone, ExperimentX89, x89).lost == 1 end, 5_000), "no platform broke"
      assert eventually(fn -> match?({:ok, %{health: health}} when health < before, Instance.get_entity(zone, esper)) end, 2_000), "the Shockwave struck nobody"
      assert Instance.get_creature(zone, geist).entity.health == whole
      drain_packets()
    end

    test "Kuralak fights a tank's Geist: neither tank is incubated" do
      zone = raid_zone()
      {ax, ay, az} = @kuralak_at
      esper = join(zone, {ax + 4.0, ay, az})
      off_tank = join(zone, {ax, ay, az + 4.0}, 7_702)
      a = join(zone, {ax - 6.0, ay, az}, 7_703)
      k = unit(zone, @kuralak, @kuralak_at)
      hold_timers(zone, script_id(zone, Kuralak, k))
      health_pct(zone, k, esper, 60)
      assert eventually(fn -> sstate(zone, Kuralak, k).phase == 2 end, 2_000)
      {:ok, :damaged, _} = damage(zone, k, off_tank, 1_000)
      {:ok, :damaged, _} = damage(zone, k, a, 10)
      geist = geist_on(zone, k, esper)
      assert [^geist, ^esper, ^off_tank, ^a] = threat_order(zone, k)

      # One egg, then two: with three players to choose from, a tank who is not spared is picked.
      for _ <- 1..2, do: fire(zone, Kuralak, k, :on_timer, [:cultivate, nil])
      assert_action(zone, {:apply_aura, ^a, 58_564})
      assert Enum.uniq(for {_, {:apply_aura, guid, 58_564}} <- actions(zone), do: guid) == [a], "the two tanks are spared"
      drain_packets()
    end

    test "Phage Maw fights the tank's Geist: the tank is not the shield's carrier" do
      zone = raid_zone()
      {ax, ay, az} = @phage_maw_at
      # (an Esper is a healer class, which the pick prefers: only the tank rule keeps this one out)
      esper = enter(zone, connection(), position: {ax + 50.0, ay, az}, id: 7_701, character: [level: 50, class: 3])
      :ok = Instance.update_entity(zone, esper, &%{&1 | health: @sturdy, max_health: @sturdy})
      other = join(zone, {ax + 50.0, ay, az + 4.0}, 7_702)
      maw = unit(zone, @phage_maw, @phage_maw_at)
      hold_timers(zone, script_id(zone, PhageMaw, maw))

      for n <- 1..18 do
        fire(zone, PhageMaw, maw, :on_signal, [:battery_touched, %{battery: hd(spawned_batteries(zone, maw)), player: other}])
        fire(zone, PhageMaw, maw, :on_signal, [:generator_reached, %{generator: generator_guid(zone, maw, {:generator, div(n - 1, 6)}), player: other}])
      end

      assert eventually(fn -> sstate(zone, PhageMaw, maw).stage == :ground end, 3_000)
      assert eventually(fn -> match?({:ok, :damaged, _}, damage(zone, maw, other, 1_000)) end, 3_000), "he lands"
      geist = geist_on(zone, maw, esper)

      fire(zone, PhageMaw, maw, :on_timer, [:take_off, nil])
      assert Instance.get_creature(zone, maw).ai.target_guid == geist
      fire(zone, PhageMaw, maw, :on_timer, [:crater, nil])
      assert sstate(zone, PhageMaw, maw).shield_carrier == other
      drain_packets()
    end

    test "Phageborn Convergence: a boss pulled engages the council; a midphase solved gives a Moment of Opportunity; all four dead and the god unit dies" do
      zone = raid_zone()
      {ax, ay, az} = @convergence_at
      player = join(zone, {ax + 4.0, ay, az})
      god = unit(zone, @god, @convergence_at, 5.0)
      [first | _] = roster = PhagebornConvergence.roster()
      boss = unit(zone, PhagebornConvergence.members()[first], @convergence_at, 40.0)
      {:ok, :damaged, _} = damage(zone, boss, player, 10)
      assert eventually(fn -> sstate(zone, PhagebornConvergence, god).engaged end, 3_000)

      fire(zone, PhagebornConvergence, god, :on_timer, [:midphase, nil])
      %{role: role} = sstate(zone, PhagebornConvergence, god).midphase
      fire(zone, PhagebornConvergence, god, :on_signal, [:megacast_solved, role])
      fire(zone, PhagebornConvergence, god, :on_timer, [:midphase_end, nil])
      assert 59_741 in casts(zone), "a Moment of Opportunity on every boss"

      guids = for r <- roster, do: unit(zone, PhagebornConvergence.members()[r], @convergence_at, 60.0)
      # (the council are the real kills, not the god unit's adds: no summoner, so they keep their loot)
      for g <- guids, do: assert(Map.get(Instance.get_creature(zone, g).spawn_def, :add_of) == nil)
      [g1, g2 | rest] = guids
      for g <- [g1, g2], do: damage(zone, g, player, Instance.get_creature(zone, g).entity.health + 1)
      assert eventually(fn -> sstate(zone, PhagebornConvergence, god).end_step > 0 end, 3_000), "two down: Impending Demise"
      assert PhagebornConvergence.safe_radius(1) == 110.0

      for g <- rest, do: damage(zone, g, player, Instance.get_creature(zone, g).entity.health + 1)
      assert eventually(fn -> Instance.get_creature(zone, god).ai.state == :dead end, 3_000), "the god unit dies"
      drain_packets()
    end

    test "Dreadphage Ohmna: the seal breaks with the four Malfunctioning minibosses; leeches drain a core; she submerges at 85 %; her death ends the raid" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = raid_zone()
      {ax, ay, az} = @ohmna_at
      player = join(zone, {ax + 4.0, ay, az})
      ohmna = unit(zone, @ohmna, @ohmna_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, ohmna), :script_flags, %{})[:invulnerable] end, 3_000)

      for {id, at} <- [{56_174, {2624.7, -330.8, -376.7}}, {56_106, {2962.0, -330.8, -376.5}}, {54_935, {2624.8, -330.8, 135.0}}, {55_066, {2962.0, -330.8, 134.4}}] do
        g = unit(zone, id, at)
        assert g, "miniboss #{id}"
        {:ok, :killed, _} = damage(zone, g, player, Instance.get_creature(zone, g).entity.health + 1)
      end

      assert eventually(fn -> not Map.get(Instance.get_creature(zone, ohmna), :script_flags, %{})[:invulnerable] end, 3_000), "the seal is broken"
      assert MapSet.size(map_state(zone).seal) == 4

      {:ok, :damaged, _} = damage(zone, ohmna, player, 10)
      assert eventually(fn -> sstate(zone, DreadphageOhmna, ohmna).phase == 1 end, 2_000)
      fire(zone, DreadphageOhmna, ohmna, :on_timer, [:leech, nil])
      [core] = Map.keys(sstate(zone, DreadphageOhmna, ohmna).leeches)
      fire(zone, DreadphageOhmna, ohmna, :on_timer, [:drain, nil])
      assert sstate(zone, DreadphageOhmna, ohmna).cores[core] == 99

      health_pct(zone, ohmna, player, 84)
      assert eventually(fn -> sstate(zone, DreadphageOhmna, ohmna).submerged end, 2_000)
      assert length(creatures_of(zone, 49_503, @ohmna_at, 120.0) ++ creatures_of(zone, 50_841, @ohmna_at, 120.0)) >= 1
      fire(zone, DreadphageOhmna, ohmna, :on_timer, [:resurface, nil])

      {:ok, :killed, _} = damage(zone, ohmna, player, Instance.get_creature(zone, ohmna).entity.health + 1)
      assert eventually(fn -> public_events(zone)[159].status == :success end, 5_000), "the event completes"
      assert eventually(fn -> creatures_of(zone, 54_969, {2793.2, -450.0, -159.6}, 5.0) != [] end, 3_000), "the exit portal"
      assert_receive {:event, :instance_completed, %{world_id: @world, outcome: "success"}}, 5_000
      drain_packets()
    end

    test "Dreadphage Ohmna: two drained cores make her stronger, and after a wipe she has the damage she began with" do
      zone = raid_zone()
      {ax, ay, az} = @ohmna_at
      player = join(zone, {ax + 4.0, ay, az})
      ohmna = unit(zone, @ohmna, @ohmna_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, ohmna), :script_flags, %{})[:invulnerable] end, 3_000)
      # (the seal, as if the minibosses had fallen)
      :ok = Instance.update_creature(zone, ohmna, &%{&1 | script_flags: Map.put(&1.script_flags, :invulnerable, false)})
      # (her damage-dealt multipliers: none of her own is 1.0)
      multipliers = fn ->
        own = Map.get(Instance.get_creature(zone, ohmna).entity, :properties) || %{}
        Map.new([141, 142, 143], &{&1, own[&1] || 1.0})
      end

      before = multipliers.()

      {:ok, :damaged, _} = damage(zone, ohmna, player, 10)
      assert eventually(fn -> sstate(zone, DreadphageOhmna, ohmna).phase == 1 end, 2_000)

      for n <- 1..2 do
        fire(zone, DreadphageOhmna, ohmna, :on_timer, [:leech, nil])
        # (a core loses 1 % a tick)
        for _ <- 1..100, do: fire(zone, DreadphageOhmna, ohmna, :on_timer, [:drain, nil])
        assert sstate(zone, DreadphageOhmna, ohmna).drained == n
      end

      assert multipliers.()[142] > before[142] * 1.5
      {:ok, _} = Instance.leave(zone, player)
      assert eventually(fn -> sstate(zone, DreadphageOhmna, ohmna).phase == nil end, 10_000), "the wipe"
      assert multipliers.() == before
      drain_packets()
    end
  end

  # Its Discharge takes its caster away 0.5 s after it goes off (DespawnUnit): he cast it himself, and was gone 3 s after the pull.
  describe "the Phageborn Colossus" do
    @colossus 55_065
    @colossus_at {2793.0, -340.0, -420.0}
    @cyst 56_124
    @discharge 62_520

    defp colossus_zone do
      [%{args: args} | _] = for b <- Registry.all(), b.type == :creature and b.id == @colossus, do: b
      # (no swings: it is the bomb that is measured)
      zone = raid_zone(specs: %{@colossus => %{args | auto_attack: false}})
      {x, y, z} = @colossus_at
      # (both are there before the bomb: a field hurts those alone whose client was shown it)
      [near, far] = [join(zone, {x + 6.0, y, z}), join(zone, {x + 24.0, y, z}, 7_702)]
      colossus = unit(zone, @colossus, @colossus_at)
      :ok = Instance.update_creature(zone, colossus, &Map.put(&1, :script_flags, Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true)))
      join_fight(zone, colossus, [near, far])
      assert eventually(fn -> sstate(zone, Encounter, colossus).phase == 1 end, 2_000)
      hold_timers(zone, script_id(zone, Encounter, colossus))
      # (its bombs go by a timer of his)
      release_timers(zone, script_id(zone, Encounter, colossus))
      {zone, colossus, near, far, Enum.find(args.abilities, &(&1.spell4_id == @discharge))}
    end

    defp discharge(zone, colossus, ability) do
      fire(zone, Encounter, colossus, :on_timer, [{:ability, ability.index}, nil])
      assert eventually(fn -> cysts(zone) != [] end, 1_000), "no bomb: #{inspect(script_errors(zone), limit: 3)}"
    end

    defp cysts(zone), do: creatures_of(zone, @cyst, @colossus_at, 60.0)
    defp health(zone, guid), do: zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health)

    test "Discharge goes off once, from its bomb, hurts who stands in it at full damage, and leaves him in the fight" do
      {zone, colossus, near, far, ability} = colossus_zone()

      # (no chance in what is measured: the bomb is critical in 5 of 100 hits, at 1.64 times, and 5 of 100 are deflected)
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), fn state ->
        update_in(state.player_info[near].properties, &Map.merge(&1, %{33 => 0.0, 101 => 0.0, 105 => 1.0}))
      end)

      discharge(zone, colossus, ability)
      [bomb] = cysts(zone)
      assert bomb.entity.position == Instance.get_creature(zone, colossus).entity.position
      # (its own strength, no less)
      own = CreatureProperties.properties(@cyst, 50)
      set = Map.get(bomb.entity, :properties) || %{}
      strength = set[35] || own[35]
      assert_in_delta strength, own[35], own[35] * 0.001
      for p <- [141, 142, 143], do: assert(Map.get(set, p, 1.0) >= 1.0, "it hits below its strength (#{p})")

      # Every change of the near player's health in 5 s: the bomb's one hit (its cast 2 s).
      hits =
        for _ <- 1..200, reduce: [@sturdy] do
          [last | _] = seen ->
            Process.sleep(25)
            now = health(zone, near)
            if now < last, do: [now | seen], else: seen
        end

      assert [after_it, @sturdy] = hits, "it did not hit once: #{inspect(hits)}"
      # (16 times the attack power of who casts it, the client's share of its strength; this player wears nothing that takes any)
      {:ok, %{datafloat0: share}} = BezgelorData.Store.get_game_formula(1266)
      full = 16 * share * strength
      assert_in_delta @sturdy - after_it, full, full * 0.1, "#{@sturdy - after_it} of #{round(full)}"
      assert health(zone, far) == @sturdy, "hit 24 m away"
      assert cysts(zone) == [], "the bomb is still there"

      him = Instance.get_creature(zone, colossus)
      assert him, "Discharge took him away"
      assert him.ai.state == :combat and him.entity.health > 0
      assert sstate(zone, Encounter, colossus).phase == 1
      assert length(for({_, {:cast, who, @discharge, _}} <- actions(zone), do: who)) == 1
      refute Enum.any?(actions(zone), &match?({_, {:cast, :self, @discharge, _}}, &1))
      assert script_errors(zone) == []
    end

    test "no bomb is left after a wipe" do
      {zone, colossus, near, far, ability} = colossus_zone()
      discharge(zone, colossus, ability)
      for p <- [near, far], do: {:ok, _} = Instance.leave(zone, p)
      assert eventually(fn -> sstate(zone, Encounter, colossus).phase == nil end, 10_000), "the wipe"
      assert eventually(fn -> cysts(zone) == [] end, 1_000), "a bomb is left"
      Process.sleep(4_000)
      assert cysts(zone) == []
      assert Instance.get_creature(zone, colossus), "he is gone"
      assert script_errors(zone) == []
    end

    # Beside him: the Brute on the way to the Prototypes, whose spells never took him away.
    test "he can be killed after a Discharge, pays loot, and counts for the raid's lock as the trash beside him" do
      certain = %{junk: 1.0, junk_max: 1, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0}
      Application.put_env(:bezgelor_world, :loot, %{tiers: Map.new([:elite, :prime, :group_trash, :group_elite, :group_boss, :raid_trash, :raid_boss], &{&1, certain})})
      BezgelorWorld.Loot.Settings.reset()

      on_exit(fn ->
        Application.delete_env(:bezgelor_world, :loot)
        BezgelorWorld.Loot.Settings.reset()
      end)

      {zone, colossus, near, _far, ability} = colossus_zone()
      discharge(zone, colossus, ability)
      Process.sleep(3_500)
      brute_at = {2200.0, -320.0, -122.0}
      brute = unit(zone, 54_792, brute_at)
      other = join(zone, brute_at, 7_703)

      for {guid, player} <- [{colossus, near}, {brute, other}] do
        assert {:ok, :killed, _} = damage(zone, guid, player, Instance.get_creature(zone, guid).entity.health + 1)
        assert eventually(fn -> Enum.any?(drops(zone), &(&1.owner == guid)) end, 3_000), "no loot from #{guid}: #{inspect(drops(zone), limit: 3)}"
      end

      # (the lock is saved by bosses and minibosses; by neither of the two)
      saves = Instances.encounter_creatures(doc())
      for id <- [@colossus, 54_792], do: refute(Map.has_key?(saves, id), "#{id} saves the lockout")
      assert script_errors(zone) == []
    end

    defp drops({world, instance}), do: Instance.loot_list(GenServer.whereis(Instance.via_tuple(world, instance))).drops
  end

  # The Act 1 minibosses' own mechanics (GitHub #210).
  describe "the Act 1 minibosses" do
    alias BezgelorWorld.Scripts.GeneticArchives.{GeneticMonstrosity, MalformedMutant}

    @mutant 56_178
    @mutant_at {-1097.9, -95.1, -126.4}
    @growth 56_183
    @monstrosity 54_968
    @monstrosity_at {-463.6, -77.5, -124.8}
    @pustule 54_970

    # The boss in a fight it only stands in: no swings, no steps, and its timers held, so that what is measured is what the
    # test sets off.
    defp held_fight(creature_id, module, at, offsets) do
      [%{args: args} | _] =
        for b <- Registry.all(), b.type == :creature and b.id == creature_id, do: b

      zone = raid_zone(specs: %{creature_id => %{args | auto_attack: false}})
      boss = unit(zone, creature_id, at)
      {x, y, z} = Instance.get_creature(zone, boss).entity.position

      players =
        for {{dx, dz}, i} <- Enum.with_index(offsets),
            do: join(zone, {x + dx, y, z + dz}, 7_701 + i)

      :ok =
        Instance.update_creature(
          zone,
          boss,
          &Map.put(
            &1,
            :script_flags,
            Map.put(Map.get(&1, :script_flags) || %{}, :stationary, true)
          )
        )

      join_fight(zone, boss, players)
      assert eventually(fn -> sstate(zone, module, boss).phase == 1 end, 2_000)
      hold_timers(zone, script_id(zone, module, boss))
      {zone, boss, players, args}
    end

    defp cast_ability(zone, module, boss, args, name) do
      release_timers(zone, script_id(zone, module, boss))
      ability = Enum.find(args.abilities, &(&1.name == name))
      fire(zone, module, boss, :on_timer, [{:ability, ability.index}, nil])
    end

    defp life(zone, guid) do
      case Instance.get_entity(zone, guid) do
        {:ok, %{health: health}} -> health
        :error -> Instance.get_creature(zone, guid).entity.health
      end
    end

    # How many times the health of `guid` goes down within `ms`.
    defp losses(zone, guid, ms) do
      for _ <- 1..div(ms, 25), reduce: {life(zone, guid), 0} do
        {last, n} ->
          Process.sleep(25)
          now = life(zone, guid)
          {now, if(now < last, do: n + 1, else: n)}
      end
      |> elem(1)
    end

    defp stacks(zone, guid, spell) do
      z = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

      Context.stacks(
        Context.new(z, nil, nil, nil, nil, %{}, System.monotonic_time(:millisecond)),
        guid,
        spell
      )
    end

    defp living(zone, creature_id, at),
      do:
        zone
        |> creatures_of(creature_id, at, 120.0)
        |> Enum.filter(&(&1.ai.state != :dead))
        |> Enum.map(& &1.entity.guid)

    test "a growth of the Mutant that reaches a player is gone, and its leech hurts them and who stands beside them" do
      {zone, mutant, [carrier, beside, far], args} =
        held_fight(@mutant, MalformedMutant, @mutant_at, [{20.0, 0.0}, {21.5, 0.0}, {20.0, 12.0}])

      cast_ability(zone, MalformedMutant, mutant, args, "Mitosis")

      assert [growth | rest] =
               eventually(
                 fn ->
                   with [_, _] = two <- living(zone, @growth, @mutant_at),
                        do: two,
                        else: (_ -> nil)
                 end,
                 5_000
               ),
             "no growths"

      for other <- rest, do: {:ok, _, _} = damage(zone, other, far, 1_000_000_000)

      {:ok, %{position: at}} = Instance.get_entity(zone, carrier)
      stand(zone, growth, at)

      assert eventually(fn -> living(zone, @growth, @mutant_at) == [] end, 3_000),
             "the growth is still there"

      assert_action(zone, {:cast, :self, 62_936, ^carrier, _})

      assert eventually(fn -> stacks(zone, carrier, 69_923) == 1 end, 2_000),
             "no Cellular Breakdown"

      before = for g <- [carrier, far], do: life(zone, g)
      assert losses(zone, beside, 5_000) >= 3, "who stands beside the carrier is not hurt"
      [carrier_after, far_after] = for g <- [carrier, far], do: life(zone, g)
      assert carrier_after < hd(before)
      assert far_after == List.last(before), "hit 12 m away"
      assert script_errors(zone) == []
    end

    test "Genetic Consumption, cast to its end, eats the growths that stand: each heals the Mutant and gives it a stack" do
      {zone, mutant, [player], args} =
        held_fight(@mutant, MalformedMutant, @mutant_at, [{30.0, 0.0}])

      cast_ability(zone, MalformedMutant, mutant, args, "Mitosis")

      assert [_, _] =
               growths =
               eventually(
                 fn ->
                   with [_, _] = two <- living(zone, @growth, @mutant_at),
                        do: two,
                        else: (_ -> nil)
                 end,
                 5_000
               )

      for g <- growths,
          do:
            :ok =
              Instance.update_creature(
                zone,
                g,
                &Map.put(&1, :script_flags, %{stationary: true, passive: true})
              )

      health_pct(zone, mutant, player, 50)
      wounded = life(zone, mutant)
      assert stacks(zone, mutant, 70_490) == 0

      fire(zone, MalformedMutant, mutant, :on_cast_completed, [62_733, []])
      assert eventually(fn -> living(zone, @growth, @mutant_at) == [] end, 2_000)
      assert life(zone, mutant) > wounded

      assert eventually(fn -> stacks(zone, mutant, 70_490) == 2 end, 2_000),
             "#{stacks(zone, mutant, 70_490)} stacks"

      # none left: nothing to eat
      healed = life(zone, mutant)
      fire(zone, MalformedMutant, mutant, :on_cast_completed, [62_733, []])
      assert life(zone, mutant) == healed
      assert script_errors(zone) == []
    end

    test "Repulsive Cultivation leaves four pustules; the one that is hit bursts and its slime stays; a wipe clears them" do
      {zone, boss, [near, far], args} =
        held_fight(@monstrosity, GeneticMonstrosity, @monstrosity_at, [{25.0, 0.0}, {-30.0, 0.0}])

      cast_ability(zone, GeneticMonstrosity, boss, args, "Repulsive Cultivation")

      assert [hit | rest] =
               eventually(
                 fn ->
                   with [_, _, _, _] = four <- living(zone, @pustule, @monstrosity_at),
                        do: four,
                        else: (_ -> nil)
                 end,
                 7_000
               ),
             "no four pustules"

      home = Instance.get_creature(zone, boss).entity.position

      for g <- [hit | rest],
          do:
            assert_in_delta(
              Context.distance(Instance.get_creature(zone, g).entity.position, home),
              14.14,
              1.5
            )

      Process.sleep(1_500)
      assert length(living(zone, @pustule, @monstrosity_at)) == 4, "they do not stay"

      {px, py, pz} = Instance.get_creature(zone, hit).entity.position
      :ok = Instance.update_entity(zone, near, &%{&1 | position: {px + 3.0, py, pz}})
      assert losses(zone, near, 1_000) == 0, "a pustule nobody hit hurts"

      {:ok, _, _} = damage(zone, hit, near, 1_000)
      assert losses(zone, near, 6_000) >= 4, "no slime"
      assert life(zone, far) == @sturdy
      assert length(living(zone, @pustule, @monstrosity_at)) == 4
      assert length(for({_, {:cast, :self, 61_341, _}} <- actions(zone), do: 1)) == 1, "one burst"

      for p <- [near, far], do: {:ok, _} = Instance.leave(zone, p)

      assert eventually(fn -> living(zone, @pustule, @monstrosity_at) == [] end, 10_000),
             "a pustule is left after the wipe"

      assert script_errors(zone) == []
    end

    test "a terminal turns its bath on: the Monstrosity under it loses Cellular Amplification and gives a Moment of Opportunity" do
      {zone, boss, [player], _args} =
        held_fight(@monstrosity, GeneticMonstrosity, @monstrosity_at, [{20.0, 0.0}])

      assert eventually(fn -> stacks(zone, boss, 61_326) >= 2 end, 13_000),
             "no Cellular Amplification"

      release_timers(zone, script_id(zone, GeneticMonstrosity, boss))
      moments = fn -> length(for({_, {:apply_aura, :self, 74_360}} <- actions(zone), do: 1)) end

      use_terminal = fn n ->
        [terminal] =
          living(zone, 54_972, GeneticMonstrosity.terminals()[n])
          |> Enum.filter(
            &(Context.distance(
                Instance.get_creature(zone, &1).entity.position,
                GeneticMonstrosity.terminals()[n]
              ) < 3.0)
          )

        fire(zone, GeneticMonstrosity.Terminal, terminal, :on_activate, [
          %{guid: 1},
          %{guid: terminal},
          :activate
        ])
      end

      # the boss is in the middle of the room: neither bath reaches it
      use_terminal.(2)
      Process.sleep(5_500)
      assert moments.() == 0
      assert stacks(zone, boss, 61_326) >= 2

      # (its player goes with it: held where it stands, it would drop one out of its reach and end the fight)
      {x, y, z} = GeneticMonstrosity.baths()[1]
      :ok = Instance.update_entity(zone, player, &%{&1 | position: {x + 8.0, y, z}})
      stand(zone, boss, {x, y, z})
      use_terminal.(1)
      assert eventually(fn -> moments.() == 1 end, 5_000), "no Moment of Opportunity"

      assert eventually(fn -> stacks(zone, boss, 61_326) == 0 end, 1_000),
             "Cellular Amplification stays"

      assert script_errors(zone) == []
    end
  end

  describe "the map script" do
    test "the Fetid Miscreation's death brings the teleporter to Act 2; stepping on it moves the player to the hub" do
      zone = raid_zone()
      at = {-464.18, -93.36, -490.14}
      player = join(zone, {-440.0, -93.36, -490.14})
      fetid = unit(zone, 56_377, at)
      {:ok, :killed, _} = damage(zone, fetid, player, Instance.get_creature(zone, fetid).entity.health + 1)
      assert eventually(fn -> creatures_of(zone, 59_792, at, 3.0) != [] end, 3_000), "teleporter"
      assert eventually(fn -> status_of(zone, 2433) == :succeeded end, 3_000)

      Instance.player_moved(zone, player, at, {0.0, 0.0, 0.0})
      {x, _, z} = Raid.act2_arrival()

      assert eventually(fn ->
               {:ok, %{position: {px, _, pz}}} = Instance.get_entity(zone, player)
               abs(px - x) < 1.0 and abs(pz - z) < 1.0
             end, 3_000), "moved to the Act 2 hub"
    end

    test "a death while a boss is engaged loses its Immortal challenge; Skywalker lost stays lost when X-89 dies" do
      zone = raid_zone()
      {ax, ay, az} = @x89_at
      player = join(zone, {ax + 3.0, ay, az})
      x89 = unit(zone, @x89, @x89_at)
      {:ok, :damaged, _} = damage(zone, x89, player, 10)
      assert eventually(fn -> "experiment_x89" in map_state(zone).engaged end, 2_000)

      fire(zone, Raid, nil, :on_signal, [:challenge_failed, %{objective: 2702, why: "test"}])
      assert eventually(fn -> status_of(zone, 2702) == :failed end, 2_000)

      _victim = join(zone, {ax + 5.0, ay, az}, 7_705)
      Instance.scripts(zone, {:signal_maps, :noop, nil})
      {:ok, :killed, _} = damage(zone, x89, player, Instance.get_creature(zone, x89).entity.health + 1)
      assert eventually(fn -> status_of(zone, 410) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 2572) == :succeeded end, 3_000), "Immortal held (nobody died)"
      assert status_of(zone, 2702) == :failed
    end

    test "a saved instance with the Fetid Miscreation defeated has the teleporter from the start" do
      zone = raid_zone(defeated: ["fetid_miscreation"])
      assert eventually(fn -> creatures_of(zone, 59_792, {-464.18, -93.36, -490.14}, 3.0) != [] end, 3_000)
      assert creatures_of(zone, 56_377, {-464.18, -93.36, -490.14}, 5.0) == []
    end
  end

  defp spawned_batteries(zone, maw) do
    _ = maw
    creatures_of(zone, 53_173, @phage_maw_at, 60.0) |> Enum.filter(&(&1.ai.state != :dead)) |> Enum.map(& &1.entity.guid) |> then(&if(&1 == [], do: [0], else: &1))
  end

  defp generator_guid(zone, _maw, {:generator, k}) do
    {gens, _} = PhageMaw.layout(@phage_maw_at)
    p = Enum.at(gens, k)
    hd(creatures_of(zone, 53_102, p, 2.0)).entity.guid
  end
end
