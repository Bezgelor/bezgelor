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

  alias BezgelorCore.Telegraph
  alias BezgelorData.{Instances, Store}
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
  # Phage Maw's batteries: the spell that holds who has one, its bar and the bar's button.
  @holds 56_780
  @tank_bar 481
  @throw 57_760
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
  end

  # -- the raid instance -------------------------------------------------------------------------

  defp raid_zone(opts \\ []) do
    overrides = Keyword.get(opts, :specs, %{})

    scripts =
      for b <- Registry.all(), b.type == :creature or (b.type == :map and b.id == @world) or (b.type == :spell and b.id == @throw) do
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

  defp drain_packets do
    receive do
      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        drain_packets()

      {:connection_message, _} ->
        drain_packets()
    after
      100 -> :ok
    end
  end

  describe "the raid instance" do
    test "spawns the bosses (tuned), minibosses and trash; Ohmna sealed; the Prototypes' bots on their pedestals; the Convergence's roster" do
      zone = raid_zone()
      x89 = unit(zone, @x89, @x89_at)
      assert Instance.get_creature(zone, x89).entity.max_health == 5_792_504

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
  end

  describe "Phage Maw's batteries" do
    setup do
      zone = raid_zone()
      maw = unit(zone, @phage_maw, @phage_maw_at)
      {[gen | _], [bat | _]} = PhageMaw.layout(@phage_maw_at)
      assert eventually(fn -> length(batteries(zone)) == 18 end, 3_000)
      {:ok, zone: zone, maw: maw, gen: gen, bat: bat}
    end

    test "one button and a root hold who picks one up; the throw takes it into the generator ahead", %{zone: zone, maw: maw, gen: gen, bat: bat} do
      assert Store.action_bar_shortcut(@tank_bar, 0) == {6, @throw}
      player = join(zone, outside(bat))
      assert press(zone, player) == :none, "no bar without a battery"

      Instance.player_moved(zone, player, bat, {Telegraph.angle_to(bat, gen), 0.0, 0.0})
      assert eventually(fn -> player in holders(zone, maw) and held?(zone, player) end, 3_000), "held, with the bar"
      assert length(batteries(zone)) == 17

      assert press(zone, player) == :cast
      assert eventually(fn -> sstate(zone, PhageMaw, maw).deposited == 1 end, 8_000), "the tank went in"
      assert holders(zone, maw) == []
      assert eventually(fn -> not held?(zone, player) end, 2_000), "free again"
      assert eventually(fn -> creatures_of(zone, 54_351, @phage_maw_at, 90.0) == [] end, 2_000), "the flying tank is gone"
      assert length(batteries(zone)) == 17
      drain_packets()
    end

    test "a player in its way catches it and throws it on", %{zone: zone, maw: maw, gen: gen, bat: bat} do
      player = join(zone, outside(bat))
      # Away from the generators: 20 m along the way the first one throws, a friend stands.
      yaw = Telegraph.angle_to(bat, @phage_maw_at) + 0.8
      friend_at = ahead(bat, yaw, 20.0)
      friend = join(zone, friend_at, 7_702)

      Instance.player_moved(zone, player, bat, {yaw, 0.0, 0.0})
      assert eventually(fn -> held?(zone, player) end, 3_000)
      assert press(zone, player) == :cast
      assert eventually(fn -> holders(zone, maw) == [friend] end, 8_000), "caught"
      assert eventually(fn -> held?(zone, friend) and not held?(zone, player) end, 2_000)
      assert sstate(zone, PhageMaw, maw).deposited == 0

      Instance.player_moved(zone, friend, friend_at, {Telegraph.angle_to(friend_at, gen), 0.0, 0.0})
      assert press(zone, friend) == :cast
      assert eventually(fn -> sstate(zone, PhageMaw, maw).deposited == 1 end, 8_000), "thrown on, into the generator"
      drain_packets()
    end

    test "no battery is lost: one thrown at nobody lies on the floor, and a holder who falls or leaves drops it", %{zone: zone, maw: maw, bat: bat} do
      player = join(zone, outside(bat))
      yaw = Telegraph.angle_to(bat, @phage_maw_at) + 0.8
      Instance.player_moved(zone, player, bat, {yaw, 0.0, 0.0})
      assert eventually(fn -> held?(zone, player) end, 3_000)
      assert press(zone, player) == :cast
      assert eventually(fn -> length(batteries(zone)) == 18 end, 10_000), "on the floor again"
      assert sstate(zone, PhageMaw, maw).tanks == %{}

      # Picked up where it lies (off the ring of the others), and dropped by the holder's leaving.
      [lying] = for c <- batteries(zone), Context.distance(c.entity.position, @phage_maw_at) < 39.0, do: c.entity.position
      Instance.player_moved(zone, player, lying, {yaw, 0.0, 0.0})
      assert eventually(fn -> holders(zone, maw) == [player] end, 3_000)
      assert length(batteries(zone)) == 17
      Instance.leave(zone, player)
      assert eventually(fn -> length(batteries(zone)) == 18 and holders(zone, maw) == [] end, 3_000)

      # And by a holder's death.
      other = join(zone, outside(bat), 7_702)
      Instance.player_moved(zone, other, lying, {yaw, 0.0, 0.0})
      assert eventually(fn -> holders(zone, maw) == [other] end, 3_000)
      :ok = Instance.update_entity(zone, other, &%{&1 | health: 0})
      assert eventually(fn -> length(batteries(zone)) == 18 and holders(zone, maw) == [] end, 3_000)
      drain_packets()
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

  defp batteries(zone), do: creatures_of(zone, 53_173, @phage_maw_at, 90.0) |> Enum.filter(&(&1.ai.state != :dead))
  defp holders(zone, maw), do: Map.keys(sstate(zone, PhageMaw, maw).carrying)

  # Rooted (crowd control state 2), with the bar of one button.
  defp held?(zone, player) do
    auras = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[player] |> Map.get(:auras, %{}) |> Map.values() |> Enum.filter(&(&1[:spell4_id] == @holds))
    Enum.any?(auras, &(&1[:cc_state] == 2)) and Enum.any?(auras, &match?(%{action_bar: %{set_id: @tank_bar}}, &1))
  end

  # Ten metres from the battery, off the ring.
  defp outside({x, y, z}), do: {x + 10.0, y, z}

  defp press(zone, player),
    do: Instance.bar_button(zone, player, %{set: 7, index: 0, target: 0, position: nil, client_cast_id: System.unique_integer([:positive])})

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
