defmodule BezgelorWorld.Script.SkullcanoTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:spawn_add, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :add, level: 35, faction: 219}]

  def on_signal(:free, position, _ctx), do: [{:signal, {:creature_id, 24_507}, :freed, %{position: position}}]
  def on_signal(:move, {creature_id, position, speed}, _ctx), do: [{:move_to, {:creature_id, creature_id}, position, speed}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.SkullcanoTest do
  @moduledoc """
  Skullcano to Level 2: the data (every boss, kit, objective and medal rule), the encounter
  scripts run in a real zone with the client oracle on every packet (`BezgelorWorld.ScriptCase`),
  the dungeon's map script (branch, gauntlets, challenges, timer bonus, finish) and the public
  event's medal rule. The data's timers are shortened where a test would wait for them; spells,
  targets, phases and thresholds are the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.SkullcanoTest.Spawner
  alias BezgelorWorld.Scripts.Skullcano, as: Dungeon
  alias BezgelorWorld.Scripts.Skullcano.{Gruhar, Mordechai, Octog, Thunderfoot, Tugga}

  @tugga 24_493
  @tugga_vet 24_898
  @thunderfoot 24_475
  @thunderfoot_vet 24_893
  @octog 24_486
  @octog_vet 24_894
  @gruhar 24_490
  @gruhar_vet 24_896
  @mordechai 24_489
  @mordechai_vet 24_895
  @sturdy 100_000_000
  @terraformer {-722.71, -682.5, -444.62}
  # the Warrior's Kick (Spell4Base), an interrupt
  @kick 38_017

  defp doc, do: Instances.for_world(1263)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)

  # -- the data ------------------------------------------------------------------------------------

  describe "the data" do
    test "the five bosses and every kit have a labelled encounter script, bound to both difficulties" do
      assert Enum.map(doc()["encounters"], & &1["id"]) == ["tugga", "thunderfoot", "octog", "gruhar", "mordechai"]

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        expected = if e["script"]["module"], do: Module.concat(BezgelorWorld.Scripts, e["script"]["module"]), else: Encounter

        for id <- Map.values(e["creature_id"]) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter | modules()] end)
          assert [{^expected, %{creature_id: ^id}}] = bound, "creature #{id} unbound: #{inspect(bound)}"
        end
      end
    end

    test "every phase and ability carries a label and a basis; phase and ability names agree" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])

        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest", "all_players"]
          for ph <- a["phases"] || [], do: assert(ph in ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end
    end

    test "the spells the scripts cast exist and belong to the encounter the basis names" do
      belong = %{
        "tugga" => ~r/e321 - Tugga/,
        "thunderfoot" => ~r/e322 - (Thunderfoot|Moodie)|Thunderfoot/,
        "octog" => ~r/e323 - (Bosun Octog|Razooki)|Bosun Octog/,
        "gruhar" => ~r/Gruh|Trash - Dead Eye/,
        "mordechai" => ~r/e324 - Mordechai/
      }

      for e <- doc()["encounters"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]), spell != nil do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ belong[e["id"]], "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      for e <- doc()["trash"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ ~r/Trash|e32[1-9]|Skullcano|Moodie|Miniboss/, "#{e["id"]} #{a["name"]}: #{row.description}"
      end
    end

    test "text ids, hazard creatures, adds, spawns and doors exist in the client data" do
      for e <- doc()["encounters"], enc = script_of(e) do
        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), is_integer(a["yell"]) or is_list(a["yell"]), id <- List.wrap(a["yell"]) do
          assert {:ok, text} = BezgelorData.get_text(id)
          assert text != ""
        end

        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(hz_creature(hz["creature"])))

        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for d <- doc()["doors"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(d["creature_id"]))
      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")
    end

    test "difficulty maps resolve per creature: interrupt armor, Magma Totem, Enraging Fury, mushrooms, thresholds" do
      assert spec_for(@tugga).interrupt_armor == 1 and spec_for(@gruhar).interrupt_armor == 3 and spec_for(@mordechai).interrupt_armor == 2
      assert spec_for(@thunderfoot).interrupt_armor == -1 and spec_for(@thunderfoot).moo_spell == 31_147
      assert spec_for(@octog).moo_spell == 83_306

      assert ability(@tugga, "Molten Rain").spell4_id == 41_016 and ability(@tugga_vet, "Molten Rain").spell4_id == 63_344
      assert ability(@thunderfoot, "Enraging Fury", [1]).spell4_id == 36_324 and ability(@thunderfoot_vet, "Enraging Fury", [1]).spell4_id == 70_631

      # normal: a new mushroom keeps coming; veteran: none (reference); veteran only: Moodies, Fatal Shot, Chain Scab Stabs
      assert "Summon Mushroom" in names(spec_for(@thunderfoot)) and "Summon Mushroom" not in names(spec_for(@thunderfoot_vet))
      assert "Summon Moodie" in names(spec_for(@thunderfoot_vet)) and "Summon Moodie" not in names(spec_for(@thunderfoot))
      assert "Fatal Shot" in names(spec_for(@gruhar_vet)) and "Fatal Shot" not in names(spec_for(@gruhar))
      assert "Chain Scab Stabs" in names(spec_for(@octog_vet)) and "Chain Scab Stabs" not in names(spec_for(@octog))
      assert Enum.any?(spec_for(@octog_vet).abilities, &(&1.name == "Monkey Mines" and &1.phases == [1]))
      refute Enum.any?(spec_for(@octog).abilities, &(&1.name == "Monkey Mines")), "no mines on normal: they are the veteran fight's"
      assert Enum.any?(spec_for(@octog_vet).abilities, &(&1.name == "Monkey Mines" and &1.phases == [2]))

      # Tugga's frenzy at 75%, Octog's ink at 70%, Mordechai's laser phases
      assert Enum.find(spec_for(@tugga).phases, &(&1.id == 2)).health_below == 75.0
      assert Enum.find(spec_for(@octog).phases, &(&1.id == 2)).health_below == 70.0
      assert Enum.map(spec_for(@mordechai).phases, & &1.id) |> Enum.sort() == ["B1", "B2", "B3", "L1", "L2", "L3"]
      assert Enum.find(spec_for(@mordechai).phases, &(&1.id == "L2")).health_below == 75.0
      # the Squirgs: three on normal, four on veteran
      assert squirgs(spec_for(@octog)) == 3 and squirgs(spec_for(@octog_vet)) == 4
    end

    test "tuning: health from the creature formula (the wiki's launch numbers), the retail damage scale (#169)" do
      # The wiki gives 355,700 / 327,000 / 354,700 for Thunderfoot, Octog and Mordechai on normal.
      for {normal, vet, n_health, v_health} <- [{@tugga, @tugga_vet, 376_569, 1_109_099}, {@thunderfoot, @thunderfoot_vet, 355_709, 1_776_409},
                                                {@octog, @octog_vet, 327_049, 1_234_259}, {@mordechai, @mordechai_vet, 354_679, 1_218_409},
                                                {@gruhar, @gruhar_vet, 244_019, 593_754}] do
        assert %{"normal" => %{health: nil, damage_scale: 1.0}} = spec_for(normal).tuning
        assert spec_for(vet).tuning == spec_for(normal).tuning
        assert BezgelorWorld.CreatureProperties.max_health(normal, 35) == n_health
        assert BezgelorWorld.CreatureProperties.max_health(vet, 50) == v_health
      end

      # the hazards that stand for a boss's attack are tuned like the boss; the kits' own hazards are not
      for a <- spec_for(@octog).abilities, a.hazard, do: assert(a.hazard.damage_scale == 1.0)
    end

    test "every optional objective of the event can reach its count with the creatures the instance spawns" do
      spawns = Instances.spawns(doc(), :normal)
      count = fn ids -> Enum.count(spawns, &(&1.creature_id in ids)) end
      objectives = BezgelorData.PublicEvents.template(148).objectives |> Map.new(&{&1.id, &1})
      credit = Definitions.get(148).credit

      assert count.(credit[334].kill) >= objectives[334].count
      assert count.(credit[335].activate) >= objectives[335].count
      assert count.(credit[333].activate) >= objectives[333].count
      assert count.(credit[365].activate) >= objectives[365].count
      assert count.(credit[338].kill) >= objectives[338].count
      # the Jailors free three prisoners each (objective 336 wants 13) and the essences are the first path's
      assert 3 * count.([24_510]) >= objectives[336].count
      assert Enum.count(Instances.phase_spawns(doc(), :normal, 1), &(&1.creature_id == 51_861)) >= objectives[337].count
      assert Enum.count(Instances.phase_spawns(doc(), :normal, 2), &(&1.creature_id == 24_680)) >= objectives[338].count
      # Kill Enemies (19) counts the trash
      trash = Dungeon.trash_ids()
      assert Enum.count(spawns, &(&1.creature_id in trash)) >= objectives[5345].count
    end

    test "Level 1: entrance portal, exit portals, start, no lockout, bosses and loot tier, path creatures in phases" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds and "exit_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1263}} = BezgelorWorld.Instances.portal(32_444)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(40_772)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(32_419)

      for id <- ["sk-exit", "sk-exit-boat"] do
        assert %{entity_type: 14} = Enum.find(Instances.spawns(doc(), :normal), &(&1.id == id)), "exit portal unit #{id}"
      end

      for id <- [24_493, 24_475, 24_486, 24_489] do
        assert %{tier: :group_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 35), "creature #{id}"
      end

      # the path creatures arrive with their phase, not at the start
      assert Instances.phase_spawns(doc(), :normal, 1) |> Enum.map(& &1.creature_id) |> Enum.member?(24_488)
      assert Instances.phase_spawns(doc(), :normal, 2) |> Enum.map(& &1.creature_id) |> Enum.member?(33_452)
      refute Instances.spawns(doc(), :normal) |> Enum.filter(&(&1.phase == 0)) |> Enum.any?(&(&1.creature_id in [24_488, 33_452]))
      assert Enum.map(Instances.phases(doc()), & &1) == [0, 1, 2]

      route = Dungeon.routes()
      assert length(route.cavern) >= 6 and is_tuple(route.chasm_end)
    end
  end

  defp modules, do: [Tugga, Thunderfoot, Octog, Gruhar, Mordechai]

  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id
  defp hz_creature(%{} = ids), do: ids["normal"]
  defp hz_creature(id), do: id

  defp walk(enc) do
    (enc["on_aggro"] || []) ++
      (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  defp names(spec), do: Enum.map(spec.abilities, & &1.name)

  defp ability(creature_id, name, phases \\ nil) do
    Enum.find(spec_for(creature_id).abilities, &(&1.name == name and (phases == nil or &1.phases == phases)))
  end

  defp squirgs(spec) do
    ability = Enum.find(spec.abilities, &(&1.name == "Ink Shield"))
    Enum.find_value(ability.actions, fn {:spawn, _, _, opts} -> opts[:count]; _ -> nil end)
  end

  defp spec_for(creature_id) do
    [{_module, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m in [Encounter | modules()] end)
    spec
  end

  # -- the medals --------------------------------------------------------------------------------

  describe "the event's medals (points, like the other dungeons)" do
    defp event(statuses) do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(148), Definitions.get(148), 0)

      objectives =
        Enum.reduce(statuses, e.objectives, fn {id, status}, acc -> Map.update!(acc, id, &%{&1 | status: status}) end)

      %{e | objectives: objectives}
    end

    @bosses [322, 323, 324]
    @optional [321, 333, 334, 335, 336, 365, 440, 5345]
    @challenges [841, 941, 942, 943, 944]

    defp done(ids), do: for(id <- ids, do: {id, :succeeded})

    for {path_optional, path_challenge, label} <- [{337, 839, "Molten Chasm"}, {338, 838, "Molten Cavern"}] do
      test "the thresholds follow the launch rule on the #{label} path: bronze bosses + optionals, silver + the 45-minute bonus, gold + the challenges" do
        optional = @optional ++ [unquote(path_optional)]
        challenges = @challenges ++ [unquote(path_challenge)]
        assert Definitions.get(148).thresholds == [6300, 8800, 10_600]
        assert PublicEvent.medal_points(event(done(@bosses))) == 1500
        assert PublicEvent.medal_points(event(done(@bosses ++ optional))) == 6300
        assert PublicEvent.medal_points(event(done(@bosses ++ optional ++ [3203]))) == 8800
        assert PublicEvent.medal_points(event(done(@bosses ++ optional ++ [3203] ++ challenges))) == 10_600

        assert PublicEvent.medal_tier(event(done(@bosses)), 0) == 0
        assert PublicEvent.medal_tier(event(done(@bosses ++ optional)), 0) == 1
        assert PublicEvent.medal_tier(event(done(@bosses ++ optional ++ [3203])), 0) == 2
        assert PublicEvent.medal_tier(event(done(@bosses ++ optional ++ [3203] ++ Enum.drop(challenges, 1))), 0) == 2
        assert PublicEvent.medal_tier(event(done(@bosses ++ optional ++ [3203] ++ challenges)), 0) == 3
        # a late clear with every challenge is only bronze: the timer bonus is 2500 of the points
        assert PublicEvent.medal_tier(event(done(@bosses ++ optional ++ challenges)), 0) == 1
      end
    end

    test "the definition holds the challenges unless a script fails them; the sequence and the phases of the paths" do
      d = Definitions.get(148)
      assert d.medal == :points
      assert Enum.sort(d.hold_unless_failed) == [838, 839, 840, 941, 942, 943, 944]
      assert d.sequence == [[322], [323], [324]]
      assert d.phase_on == [%{phase: 1, on: {:succeeded, 339}}, %{phase: 2, on: {:succeeded, 340}}]
      # the other dungeons' events are still there
      assert Definitions.get(145).medal == :points and Definitions.get(161).medal == :points
    end
  end

  # -- the zone: shared helpers --------------------------------------------------------------------

  defp spec(creature_id, opts) do
    spec = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 1_500)
    keep = Keyword.get(opts, :abilities)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  defp module_of(creature_id), do: Registry.lookup(:creature, creature_id) |> Enum.find_value(fn {m, _} -> if m in [Encounter | modules()], do: m end)

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    scripts = [{:map, :all, Spawner, nil}, {:creature, [creature_id], module_of(creature_id), spec}] ++ Keyword.get(opts, :extra, [])
    instance = if d = opts[:difficulty], do: [instance: %{kind: :dungeon, owner: nil, difficulty: d, defeated: []}], else: []
    zone = start_zone([scripts: scripts] ++ instance)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    level = Keyword.get(opts, :level, 35)
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, level}})

    guid =
      eventually(
        fn ->
          case creatures_of(zone, creature_id, boss_at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, guid}
  end

  defp pull({zone, player, guid}) do
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {zone, player, guid}
  end

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp boss_script(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and boss_module?(&1.module)))
  defp boss_module?(module), do: Module.concat([module]) in [Encounter | modules()]

  defp state_of(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, boss_script(zone, guid).id})
    state
  end

  defp script_name(zone, guid), do: boss_script(zone, guid).name

  defp player_health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp armor_of(zone, guid) do
    Instance.get_creature(zone, guid).spawn_def
    |> Map.get(:stat_overrides, [])
    |> Enum.find_value(&if(&1.stat_id == 21, do: &1.value))
  end

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)

  defp timers_of(zone, guid), do: boss_script(zone, guid).timers

  defp capture_events(types \\ ~w(phase defeated reset enrage mechanic)a) do
    id = "skullcano-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      for(t <- types, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # -- Stew-Shaman Tugga ---------------------------------------------------------------------------

  describe "Stew-Shaman Tugga" do
    test "pulled: Molten Rain and the totem pair go through the spell pipeline with telegraphs; below 75% the frenzy: his cry, no armor" do
      capture_events()
      spec = spec(@tugga, abilities: ["Molten Rain", "Magma Totem Pair"], every: 60_000, stagger: 5_000)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1
      assert armor_of(zone, guid) == 1

      assert eventually(fn -> 41_016 in casts(zone) and 40_988 in casts(zone) end, 6_000), "Molten Rain and the totems: #{inspect(casts(zone))}"
      await_spell_start([41_016, 40_988])
      assert eventually(fn -> length(creatures_of(zone, 32_664, {0.0, 0.0, 0.0}, 40.0)) >= 2 end, 3_000), "two totems"

      health_pct(zone, guid, player, 74)
      assert state_of(zone, guid).phase == 2
      assert_action(zone, {:yell, :self, {:text_id, 291_636}})
      assert armor_of(zone, guid) == 0
      assert_receive {:encounter_event, :phase, %{name: "Stew-Shaman Tugga (optional)", phase: 2, from_phase: 1}}, 3_000
    end

    test "Into the Stew roots a player when the cast completes (Root 20 s), not when it is interrupted; the root ends with the timer" do
      spec = spec(@tugga, abilities: ["Into the Stew"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 63_303 in casts(zone) end, 4_000)
      assert_action(zone, {:apply_aura, ^player, 63_304}, 4_000)
      assert state_of(zone, guid).rooted == player

      trigger(zone, script_name(zone, guid), :on_timer, [:stew_free, nil])
      assert_action(zone, {:remove_aura, ^player, 63_304})
      assert state_of(zone, guid).rooted == nil
    end

    test "Into the Stew does not root a player who slipped into the Void during the cast (GitHub #1039)" do
      spec = spec(@tugga, abilities: ["Into the Stew"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      other = join(zone, id: 7_702, position: {5.0, 0.0, 0.0})
      {:ok, :damaged, _} = damage(zone, guid, other, 1)
      assert eventually(fn -> state_of(zone, guid).stew != nil end, 4_000)
      victim = state_of(zone, guid).stew
      assert victim in [player, other]

      in_the_void? = slip_into_void(zone, victim)
      trigger(zone, script_name(zone, guid), :on_cast_completed, [63_303, []])
      assert in_the_void?.()
      assert %{stew: nil, rooted: nil} = state_of(zone, guid)
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, _, 63_304}}, &1))
      assert script_errors(zone) == []
    end

    test "an interrupt that gets through stops Into the Stew: nobody is rooted" do
      spec = spec(@tugga, abilities: ["Into the Stew"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 63_303 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[63_303]])
      Process.sleep(2_200)
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 63_304}}, &1)), "the interrupted cast rooted a player"
    end

    test "in the frenzy each interrupt that gets through raises his armor by one; it falls back after a while" do
      spec = spec(@tugga, abilities: [])
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 74)
      assert armor_of(zone, guid) == 0

      trigger(zone, script_name(zone, guid), :on_interrupted, [[36_172]])
      assert armor_of(zone, guid) == 1
      trigger(zone, script_name(zone, guid), :on_interrupted, [[36_172]])
      assert armor_of(zone, guid) == 2
      trigger(zone, script_name(zone, guid), :on_timer, [:armor_decay, nil])
      assert armor_of(zone, guid) == 0
    end

    test "Devour Flesh needs meat on the floor; the piece he eats is removed and the map script hears of it" do
      spec = spec(@tugga, abilities: ["Devour Flesh"], first: 150, every: 700)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()

      health_pct(zone, guid, player, 74)
      Process.sleep(1_800)
      assert 41_010 not in casts(zone), "he devoured nothing"

      Instance.scripts(zone, {:signal_maps, :spawn_add, {32_616, {2.0, 0.0, 0.0}}})
      assert eventually(fn -> creatures_of(zone, 32_616, {0.0, 0.0, 0.0}, 20.0) != [] end, 2_000)
      assert eventually(fn -> 41_010 in casts(zone) end, 4_000), "Devour Flesh with meat on the floor"
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:signal, :map, "meat_eaten", _}}, &1)) end, 5_000),
             "errors: #{inspect(script_errors(zone), limit: 3)} timers: #{inspect(Enum.take(Enum.reverse(actions(zone)), 6), limit: 8)}"

      assert eventually(fn -> creatures_of(zone, 32_616, {0.0, 0.0, 0.0}, 20.0) == [] end, 2_000), "the piece is gone"
    end

    # GitHub #1598: Devour Flesh's DespawnUnit row is for the unit the spell was cast at, the meat. Cast on himself it
    # took him out of the zone in mid-fight: no death, no loot, and his script's timers ran on without him.
    test "Tugga is still there after his meal, and eats the next piece" do
      spec = spec(@tugga, abilities: ["Devour Flesh"], first: 150, every: 700)
      {zone, player, guid} = fight(@tugga, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 74)

      eaten = fn -> Enum.count(actions(zone), &match?({_, {:signal, :map, "meat_eaten", _}}, &1)) end

      for n <- 1..2 do
        Instance.scripts(zone, {:signal_maps, :spawn_add, {32_616, {2.0, 0.0, 0.0}}})
        assert eventually(fn -> eaten.() == n end, 8_000), "piece #{n}: #{inspect(script_errors(zone), limit: 3)}"
      end

      assert %{ai: %{state: :combat}} = Instance.get_creature(zone, guid)
      assert {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)
      assert script_errors(zone) == []
    end

    test "a player who uses a piece of meat eats it (Feeling... full? 80371)" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [32_616], BezgelorWorld.Scripts.Skullcano.Meat, nil}])
      player = join(zone, position: {1.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {32_616, {2.0, 0.0, 0.0}}})
      assert eventually(fn -> creatures_of(zone, 32_616, {0.0, 0.0, 0.0}, 20.0) != [] end, 2_000)
      [%{entity: %{guid: meat}}] = creatures_of(zone, 32_616, {0.0, 0.0, 0.0}, 20.0)
      Instance.activate_unit(zone, player, meat, :cast, 1)
      full = fn -> for a <- Instance.spell_state(zone, player)[:auras] || [], a.spell4_id == 80_371, do: a.stacks end
      assert eventually(fn -> full.() != [] end, 6_000), "he is not full"
      assert eventually(fn -> creatures_of(zone, 32_616, {0.0, 0.0, 0.0}, 20.0) == [] end, 2_000)
      # (one piece, one portion: it stacks to three)
      assert Enum.uniq(full.()) == [1]
    end

    test "the Magma Totem fights back with its Magma Plume, a cross through the spell pipeline" do
      totem_spec = spec(32_664, abilities: ["Magma Plume"], first: 150, every: 4_000)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [32_664], Encounter, totem_spec}])
      player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_664, {0.0, 0.0, 0.0}, 35}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, 32_664, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      assert eventually(fn -> 36_005 in casts(zone) end, 6_000), "Magma Plume"
      await_spell_start(36_005)
    end
  end

  # -- Thunderfoot ---------------------------------------------------------------------------------

  describe "Thunderfoot" do
    test "no interrupt armor to break (infinite) and a Moment of Opportunity of his own; Thunder Pound and Pulverize go through the spell pipeline" do
      spec = spec(@thunderfoot, abilities: ["Thunder Pound", "Pulverize"], every: 60_000, stagger: 4_000)
      {zone, _player, guid} = fight(@thunderfoot, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == -1
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 31_147
      assert eventually(fn -> 36_341 in casts(zone) and 36_283 in casts(zone) end, 9_000), "Pound and Pulverize: #{inspect(casts(zone))}"
      await_spell_start([36_341, 36_283])
    end

    test "a Thunder Pound that lands on a mushroom destroys it and stuns him into a Moment of Opportunity; a mushroom out of reach stays" do
      capture_events()
      spec = spec(@thunderfoot, abilities: [])
      {zone, _player, guid} = fight(@thunderfoot, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      Instance.scripts(zone, {:signal_maps, :spawn_add, {33_071, {6.0, 0.0, 0.0}}})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {33_071, {60.0, 0.0, 0.0}}})
      assert eventually(fn -> length(creatures_of(zone, 33_071, {0.0, 0.0, 0.0}, 100.0)) == 2 end, 2_000)

      trigger(zone, script_name(zone, guid), :on_spell_hit, [36_341, []])
      assert_action(zone, {:cast, :self, 31_147, :self})
      assert_action(zone, {:hold, :self, 5_000})
      assert eventually(fn -> length(creatures_of(zone, 33_071, {0.0, 0.0, 0.0}, 100.0)) == 1 end, 2_000), "the near mushroom is gone"
      assert [far] = creatures_of(zone, 33_071, {0.0, 0.0, 0.0}, 100.0)
      assert elem(far.entity.position, 0) > 50.0
      assert_receive {:encounter_event, :mechanic, %{name: "Thunderfoot", mechanic: "mushroom", outcome: "destroyed"}}, 2_000
    end

    # Creature2 33071 is the mushroom of both difficulties; its Antigen (Spell4 36386) has one damage row for each.
    test "a mushroom is of the run it stands in, normal or veteran, and still is after a reset" do
      for difficulty <- [0, 1] do
        {zone, _player, guid} =
          fight(33_071, spec(33_071, abilities: []), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, difficulty: difficulty)

        flag = fn -> Instance.get_creature(zone, guid).script_flags.difficulty end
        assert eventually(fn -> flag.() == difficulty end, 2_000), "a run of difficulty #{difficulty}: #{inspect(flag.())}"
      end

      {zone, _player, guid} =
        fight(@thunderfoot, spec(@thunderfoot, abilities: []), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, difficulty: 1) |> pull()

      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> state_of(zone, guid).phase == nil end, 2_000), "he resets"
      assert Instance.get_creature(zone, guid).script_flags.difficulty == 1

      # written for veteran: veteran without a run, too
      {zone, _player, guid} = fight(@thunderfoot_vet, spec(@thunderfoot_vet, abilities: []), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0})
      assert eventually(fn -> Instance.get_creature(zone, guid).script_flags.difficulty == 1 end, 2_000)
    end

    test "Enraging Fury (his cry) and the phase below half: Fury twice as often; the veteran has none of the new mushrooms" do
      capture_events()
      spec = spec(@thunderfoot, abilities: ["Enraging Fury"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@thunderfoot, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 36_324 in casts(zone) end, 5_000), "Enraging Fury"
      assert_action(zone, {:yell, :self, {:text_id, 363_719}})
      health_pct(zone, guid, player, 45)
      assert state_of(zone, guid).phase == 2
      assert_receive {:encounter_event, :phase, %{name: "Thunderfoot", phase: 2, from_phase: 1}}, 3_000
    end

    test "Seismic Tremor: a jump avoids the damage and tells the map nothing; a fall and a floor the server does not know do not" do
      capture_events()
      spec = spec(@thunderfoot, abilities: ["Thunder Pound"], first: 1_000, every: 60_000)
      {zone, puller, guid} = fight(@thunderfoot, spec, {0.0, 0.0, 0.0}, {12.0, 0.0, 0.0})

      # Out of the Pound's reach, in the Tremor's 100 m circle.
      crate = join(zone, id: 7_702, position: {0.0, 3.0, 45.0}, luck: false)
      falling = join(zone, id: 7_703, position: {0.0, 6.0, -45.0}, luck: false)
      jumper = join(zone, id: 7_704, position: {-45.0, 0.0, 0.0}, luck: false)
      # (the client's movement state: 0x100 on the ground, 0x4 and 0x8 a fall, 0x40 a jump)
      Instance.player_state(zone, crate, 0x100)
      Instance.player_state(zone, falling, 0x0C)
      for player <- [puller, crate, falling, jumper], do: {:ok, :damaged, _} = damage(zone, guid, player, 1)

      assert tremor_while_jumping(zone, jumper) == "hit_3_of_4"
      assert eventually(fn -> player_health(zone, crate) < @sturdy and player_health(zone, falling) < @sturdy end, 3_000), "on the ground, or falling"
      assert player_health(zone, jumper) == @sturdy, "in a jump"

      assert [told] = for({_, {:signal, :map, "tremor_hit", %{"players" => players}}} <- actions(zone), do: players)
      assert Enum.sort(told) == Enum.sort([puller, crate, falling])
    end
  end

  # One jump after another until the Tremor comes; its outcome.
  defp tremor_while_jumping(zone, player, left \\ 60) do
    Instance.player_state(zone, player, 0x100)
    Instance.player_state(zone, player, 0x42)

    receive do
      {:encounter_event, :mechanic, %{name: "Thunderfoot", mechanic: "seismic_tremor", outcome: outcome}} -> outcome
    after
      200 -> if left > 0, do: tremor_while_jumping(zone, player, left - 1), else: flunk("no Seismic Tremor")
    end
  end

  # -- Bosun Octog ---------------------------------------------------------------------------------

  describe "Bosun Octog" do
    test "Hookshot is always followed by Shred on the player it pulled, and only then can he be interrupted" do
      capture_events()
      spec = spec(@octog, abilities: ["Hookshot"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == -1
      assert eventually(fn -> 31_283 in casts(zone) end, 3_000)
      assert eventually(fn -> 41_850 in casts(zone) end, 4_000), "Shred"
      assert_action(zone, {:cast, :self, 41_850, ^player})
      assert armor_of(zone, guid) == 1
      await_spell_start(41_850)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[41_850]])
      assert armor_of(zone, guid) == -1
      assert_receive {:encounter_event, :mechanic, %{name: "Bosun Octog", mechanic: "shred", outcome: "interrupted"}}, 2_000
    end

    # #293: Shred (41850) is a Multiphase cast of 2.5 s; its channel columns are not read, so the interrupt window
    # (armor 1 while he casts it) closes with its last phase.
    test "Shred's window closes when its 2.5 s cast completes" do
      spec = spec(@octog, abilities: ["Hookshot"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 41_850 in casts(zone) end, 4_000), "Shred"
      shred_at = System.monotonic_time(:millisecond)
      assert armor_of(zone, guid) == 1

      assert eventually(fn -> armor_of(zone, guid) == -1 end, 4_000)
      took = System.monotonic_time(:millisecond) - shred_at
      assert took < 4_000, "the window stayed open #{took} ms"
      refute state_of(zone, guid).shred
      refute :shred_end in timers_of(zone, guid)
    end

    test "Radio Dispatch drops the pod on a player and Razooki lands there" do
      spec = spec(@octog, abilities: ["Radio Dispatch"], first: 150, every: 60_000)
      {zone, _player, _guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creatures_of(zone, 56_572, {10.0, 0.0, 0.0}, 5.0) != [] end, 3_000), "the pod's unit on the player"
      assert eventually(fn -> creatures_of(zone, 39_419, {10.0, 0.0, 0.0}, 8.0) != [] end, 7_000), "Razooki lands"
      await_spell_start(41_455)
    end

    test "below 70% the Ink Shield: he cannot be hurt until the three Squirgs are dead; breaking it early gives the Moment of Opportunity" do
      capture_events()
      squirg = {:creature, [38_426, 56_952], BezgelorWorld.Scripts.Skullcano.Squirg, nil}
      spec = spec(@octog, abilities: ["Ink Shield"], first: 150, every: 120_000)
      {zone, player, guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, extra: [squirg]) |> pull()
      health_pct(zone, guid, player, 65)
      assert state_of(zone, guid).phase == 2
      assert eventually(fn -> 41_872 in casts(zone) end, 3_000), "Ink Shield"
      assert eventually(fn -> length(creatures_of(zone, 38_426, {0.0, 0.0, 0.0}, 60.0)) == 3 end, 3_000),
             "three Squirgs: #{inspect(Enum.map(Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100.0, true), &{&1.entity.creature_id, &1.entity.position}))} #{inspect(script_errors(zone), limit: 3)} #{inspect(Enum.filter(actions(zone), &match?({_, {:spawn, _, _, _}}, &1)))}"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert state_of(zone, guid).shield

      for s <- creatures_of(zone, 38_426, {0.0, 0.0, 0.0}, 60.0), do: damage(zone, s.entity.guid, player, 1_000_000)
      assert eventually(fn -> not state_of(zone, guid).shield end, 3_000), "the shield breaks with the last Squirg"
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
      assert_action(zone, {:cast, :self, 83_306, :self})
      assert_receive {:encounter_event, :mechanic, %{name: "Bosun Octog", mechanic: "ink_shield", outcome: "broken"}}, 2_000
    end

    test "the shield also drops by itself after 45 s" do
      spec = spec(@octog, abilities: ["Ink Shield"], first: 150, every: 120_000)
      {zone, player, guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> state_of(zone, guid).shield end, 3_000)
      trigger(zone, script_name(zone, guid), :on_timer, [:shield_end, nil])
      assert eventually(fn -> not state_of(zone, guid).shield end, 2_000)
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
    end

    test "a Monkey Mine that Octog stands in goes off on him and stacks Broken Armor; he dies telling the map script how many" do
      mine = {:creature, [33_556], BezgelorWorld.Scripts.Skullcano.MonkeyMine, nil}
      spec = spec(@octog, abilities: [])
      {zone, player, guid} = fight(@octog, spec, {0.0, 0.0, 0.0}, {30.0, 0.0, 0.0}, extra: [mine]) |> pull()
      Instance.scripts(zone, {:signal_maps, :spawn_add, {33_556, {2.0, 0.0, 0.0}}})
      assert eventually(fn -> state_of(zone, guid).stacks == 1 end, 4_000), "Broken Armor"
      assert_action(zone, {:apply_aura, :self, 63_273})
      assert_action(zone, {:cast, :self, 63_272, :self})

      damage(zone, guid, player, 1_000_000_000)
      assert_action(zone, {:signal, :map, "octog_down", %{"stacks" => 1, "goal" => 10}}, 3_000)
    end
  end

  # -- Quartermaster Gruh'ar -------------------------------------------------------------------------

  describe "Quartermaster Gruh'ar" do
    test "normal: three interrupt armor, Kneecap and Dead Eye; no Fatal Shot" do
      spec = spec(@gruhar, abilities: ["Kneecap", "Dead Eye", "Roundhouse"], every: 60_000, stagger: 2_500)
      {zone, _player, guid} = fight(@gruhar, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == 3
      assert eventually(fn -> 80_251 in casts(zone) and 41_899 in casts(zone) and 63_673 in casts(zone) end, 9_000), "#{inspect(casts(zone))}"
      await_spell_start([80_251, 41_899, 63_673])
    end

    # #293: Fatal Shot (63677) is a Normal cast of 3 s; its channel columns are not read (the client builds channel
    # data only for Channeled spells), so the shot lands when the cast bar runs out, not 9.3 s in.
    test "veteran Fatal Shot kills its target when its 3 s cast completes (the pipeline's end, not a timer)" do
      capture_events()
      spec = spec(@gruhar_vet, abilities: ["Fatal Shot"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@gruhar_vet, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}, level: 50) |> pull()
      assert_receive {:encounter_event, :mechanic, %{name: "Quartermaster Gruh'ar", mechanic: "fatal_shot", outcome: "started"}}, 3_000
      started = System.monotonic_time(:millisecond)

      assert_receive {:encounter_event, :mechanic, %{name: "Quartermaster Gruh'ar", mechanic: "fatal_shot", outcome: "killed"}}, 6_000
      took = System.monotonic_time(:millisecond) - started
      assert took >= 2_500 and took < 6_000, "the shot landed #{took} ms after the cast started"
      assert Enum.any?(actions(zone), &match?({_, {:hurt, ^player, _, _}}, &1))
      refute :fatal_forget in timers_of(zone, guid)
      # (every packet the player received went through the client's parser)
      await_spell_start(63_677)
    end

    test "Fatal Shot interrupted late in its cast by real Kicks (armor 3, the fourth gets through): nobody dies" do
      capture_events()
      spec = spec(@gruhar_vet, abilities: ["Fatal Shot"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@gruhar_vet, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}, level: 50) |> pull()
      # Four Warriors 2.5 m from him, facing him (yaw 0).
      {ox, _, oz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.5)
      kickers = for i <- 1..4, do: join(zone, id: 7_930 + i, position: {-ox, 0.0, -oz}, login: false, character: [level: 50, class: 1])
      assert armor_of(zone, guid) == 3

      assert_receive {:encounter_event, :mechanic, %{name: "Quartermaster Gruh'ar", mechanic: "fatal_shot", outcome: "started"}}, 3_000
      # Late in the 3 s window: the pipeline still has the cast pending.
      Process.sleep(1_900)
      for k <- kickers, do: cast(zone, k, @kick, guid)

      assert_receive {:encounter_event, :mechanic, %{name: "Quartermaster Gruh'ar", mechanic: "fatal_shot", outcome: "interrupted"}}, 2_000
      refute_receive {:encounter_event, :mechanic, %{name: "Quartermaster Gruh'ar", mechanic: "fatal_shot", outcome: "killed"}}, 3_000
      refute Enum.any?(actions(zone), &match?({_, {:hurt, ^player, _, _}}, &1))
      # (every packet the players received went through the client's parser)
      await_spell_start(63_677)
    end
  end

  # -- Mordechai Redmoon -----------------------------------------------------------------------------

  describe "Mordechai Redmoon" do
    test "pulled: the first laser phase, he is untouchable, the Terraformer fires crosses in turn (each a Molten Torrent through the spell pipeline), Molten Gold falls" do
      capture_events()
      spec = spec(@mordechai, abilities: ["Molten Gold"], first: 400, every: 60_000)
      boss_at = {elem(@terraformer, 0) + 40.0, elem(@terraformer, 1), elem(@terraformer, 2)}
      {zone, player, guid} = fight(@mordechai, spec, boss_at, {elem(@terraformer, 0) + 30.0, elem(@terraformer, 1), elem(@terraformer, 2) + 30.0}) |> pull()
      assert state_of(zone, guid).phase == "L1"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_action(zone, {:yell, :self, {:text_id, 322_512}})

      assert eventually(fn -> Enum.count(casts_at_spawned(zone), &(&1 == 39_391)) >= 2 end, 8_000), "two crosses: #{inspect(casts_at_spawned(zone))}"
      await_spell_start(39_391)
      yaws = for {_, {:spawn, 56_572, _, opts}} <- actions(zone), is_map(opts) and Map.has_key?(opts, :yaw), do: opts.yaw
      assert length(Enum.uniq(yaws)) >= 2, "each cross turns: #{inspect(yaws)}"
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 38_567, _}}, &1)) end, 4_000), "Molten Gold"
    end

    test "the lava pit in the middle kills whoever stands in it while the lasers run" do
      spec = spec(@mordechai, abilities: [])
      boss_at = {elem(@terraformer, 0) + 40.0, elem(@terraformer, 1), elem(@terraformer, 2)}
      {x, y, z} = @terraformer
      {zone, player, _guid} = fight(@mordechai, spec, boss_at, {x + 2.0, y, z}, health: 1_000) |> pull()
      assert eventually(fn -> player_health(zone, player) <= 0 end, 5_000), "the pit"
    end

    # Molten Torrent's row 159649, twice the target's maximum health, is for his turrets (Prerequisite 13853, #2595).
    test "a laser beam hurts the player it sweeps, but not by a share of their health" do
      {x, y, z} = @terraformer

      {zone, player, _guid} =
        fight(@mordechai, spec(@mordechai, abilities: []), {x + 40.0, y, z}, {x + 30.0, y, z}, difficulty: 0) |> pull()

      assert eventually(fn -> player_health(zone, player) < @sturdy end, 25_000), "no beam landed"
      assert player_health(zone, player) > 0.9 * @sturdy, "a beam took #{@sturdy - player_health(zone, player)} of #{@sturdy}"
    end

    test "the boss phase: he can be hurt, Big Bang goes through the pipeline; the second laser phase at 75% and the Barrage after it" do
      capture_events()
      spec = spec(@mordechai, abilities: ["Big Bang", "Vicious Barrage"], first: 150, every: 60_000, stagger: 5_000)
      {zone, player, guid} = fight(@mordechai, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      trigger(zone, script_name(zone, guid), :on_signal, [:phase, "B1"])
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
      assert eventually(fn -> 39_481 in casts(zone) end, 4_000), "Big Bang (Pin)"
      assert 38_465 not in casts(zone), "Vicious Barrage is after the second laser phase"

      health_pct(zone, guid, player, 70)
      assert state_of(zone, guid).phase == "L2"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_receive {:encounter_event, :phase, %{name: "Mordechai Redmoon", phase: "L2"}}, 3_000

      trigger(zone, script_name(zone, guid), :on_signal, [:phase, "B2"])
      assert eventually(fn -> 38_465 in casts(zone) end, 9_000), "Vicious Barrage in the second boss phase"
    end

    test "the overcharge: whoever faces the Terraformer is blinded (944 lost); if he faces it too he is blinded and stands still; if not, 944 is lost as well" do
      capture_events()
      {x, y, z} = @terraformer
      spec = spec(@mordechai, abilities: [])
      # the boss south of the Terraformer facing it (yaw 0 looks towards smaller z), the player north facing away
      {zone, player, guid} = fight(@mordechai, spec, {x, y, z + 30.0}, {x, y, z - 30.0}) |> pull()
      trigger(zone, script_name(zone, guid), :on_signal, [:phase, "B1"])
      Instance.player_moved(zone, player, {x, y, z - 30.0}, {0.0, 0.0, 0.0})

      # the player faces away (yaw 0 at z - 30 looks away from the Terraformer); the boss faces it
      trigger(zone, script_name(zone, guid), :on_timer, [:overcharge, nil])
      assert_action(zone, {:cast, :self, 63_397, :self})
      assert_action(zone, {:hold, :self, 5_000})
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 63_397}}, &1)), "the player looked away"
      refute Enum.any?(actions(zone), &match?({_, {:signal, :map, "blinded", _}}, &1))
      assert Enum.any?(actions(zone), &match?({_, {:hurt, ^player, _, _}}, &1)), "the blast hurts everyone"

      # now the player looks at it (yaw pi), the boss looks away
      Instance.player_moved(zone, player, {x, y, z - 30.0}, {:math.pi(), 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:overcharge, nil])
      assert_action(zone, {:apply_aura, ^player, 63_397})
      assert_action(zone, {:signal, :map, "blinded", _})
    end

    test "the overcharge does not blind a player in Void Slip's Void (GitHub #1039)" do
      {x, y, z} = @terraformer
      spec = spec(@mordechai, abilities: [])
      {zone, player, guid} = fight(@mordechai, spec, {x, y, z + 30.0}, {x, y, z - 30.0}) |> pull()
      slipped = join(zone, id: 7_702, position: {x + 2.0, y, z - 30.0})
      trigger(zone, script_name(zone, guid), :on_signal, [:phase, "B1"])

      # both look at the Terraformer (yaw pi)
      Instance.player_moved(zone, player, {x, y, z - 30.0}, {:math.pi(), 0.0, 0.0})
      Instance.player_moved(zone, slipped, {x + 2.0, y, z - 30.0}, {:math.pi(), 0.0, 0.0})

      in_the_void? = slip_into_void(zone, slipped)
      trigger(zone, script_name(zone, guid), :on_timer, [:overcharge, nil])
      assert in_the_void?.()
      assert for({_, {:apply_aura, who, 63_397}} <- actions(zone), do: who) == [player]
      assert_action(zone, {:signal, :map, "blinded", %{"players" => [^player]}})
      assert script_errors(zone) == []
    end
  end

  defp casts_at_spawned(zone), do: for({_, {:cast, {:spawned, _}, spell, _}} <- actions(zone), do: spell)

  # -- the dungeon's map script -------------------------------------------------------------------

  defp status_of(zone, objective) do
    case public_events(zone)[148] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, objective), do: public_events(zone)[148].objectives[objective]
  defp lost?(zone, objective), do: status_of(zone, objective) == :failed

  defp dungeon_zone(difficulty \\ 0, extra \\ []) do
    zone =
      start_zone(
        scripts:
          [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil}, {:public_event, [148], BezgelorWorld.Scripts.Skullcano.Event, nil}] ++ extra,
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[148] end, 3_000),
           "event 148 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    zone
  end

  defp boss_down(zone, boss), do: Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => boss}})

  describe "the map script" do
    test "starts the event; the branch doors and Mordechai's door stand closed; the path creatures are not there yet" do
      zone = dungeon_zone()
      assert status_of(zone, 321) == :active and status_of(zone, 3203) == :active and status_of(zone, 5345) == :active
      assert status_of(zone, 322) == :active, "Thunderfoot's objective opens the sequence"
      assert length(creatures_of(zone, 24_695, {106.22, -921.66, -550.41}, 5.0)) == 1
      assert length(creatures_of(zone, 24_694, {76.74, -920.73, -533.77}, 5.0)) == 1
      assert length(creatures_of(zone, 32_943, {-767.34, -692.7, -457.93}, 5.0)) == 1
      assert creatures_of(zone, 24_488, {133.21, -897.33, -797.83}, 100.0) == []
    end

    test "Thunderfoot down, the Molten Chasm chosen: 322 and 339 done, its door opens, its creatures arrive, 337 and 839 become active, the cavern's do not" do
      capture_events(~w(mechanic)a)
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "branch_chasm", nil})
      boss_down(zone, "thunderfoot")

      assert eventually(fn -> status_of(zone, 322) == :succeeded and status_of(zone, 339) == :succeeded end, 3_000)
      assert_action(zone, {:door, {:spawned, {:door, 24_695}}, :open})
      assert eventually(fn -> creatures_of(zone, 24_488, {133.21, -897.33, -797.83}, 10.0) != [] end, 3_000), "Laveka arrives with the phase"
      assert eventually(fn -> length(creatures_of(zone, 51_861, {75.0, -905.0, -790.0}, 80.0)) == 7 end, 3_000), "seven Primal Fire Essences"
      assert status_of(zone, 337) == :active and status_of(zone, 839) == :active
      assert status_of(zone, 340) in [nil, :inactive] and status_of(zone, 338) in [nil, :inactive] and status_of(zone, 838) in [nil, :inactive]
      assert creatures_of(zone, 33_452, {-42.0, -904.22, -460.54}, 20.0) == [], "no Kaskalak on the chasm path"
      assert_receive {:encounter_event, :mechanic, %{name: "Skullcano", mechanic: "branch", outcome: "chasm"}}, 2_000
    end

    test "the Molten Cavern chosen: Kaskalak arrives, 338 and 838 active; he walks when the group is near, waits when it is not, and arriving finishes 328" do
      zone = dungeon_zone()
      near = join(zone, id: 7_701, position: {-42.0, -904.22, -458.0})
      Instance.scripts(zone, {:signal_maps, "branch_cavern", nil})
      boss_down(zone, "thunderfoot")

      assert eventually(fn -> status_of(zone, 340) == :succeeded end, 3_000)
      assert_action(zone, {:door, {:spawned, {:door, 24_694}}, :open})
      assert eventually(fn -> creatures_of(zone, 33_452, {-42.0, -904.22, -460.54}, 5.0) != [] end, 3_000), "Chief Kaskalak"
      assert status_of(zone, 338) == :active and status_of(zone, 838) == :active and status_of(zone, 839) in [nil, :inactive]
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:move_to, _, _, 3.5}}, &1)) end, 4_000), "he walks to the first waypoint"

      # carried to the end of the tube (the walk itself is 600 m): the escort is done
      [_ | _] = route = Dungeon.routes().cavern
      last = List.last(route)
      Instance.scripts(zone, {:signal_maps, :move, {33_452, last, 2_000.0}})
      Instance.player_moved(zone, near, last, {0.0, 0.0, 0.0})
      assert eventually(fn -> status_of(zone, 328) == :succeeded end, 6_000), "objective 328 (escort)"
    end

    test "the heat: a player more than 10 m from Kaskalak loses a share of their health a second after a few seconds; one at his side does not" do
      zone = dungeon_zone()
      beside = join(zone, id: 7_701, position: {-42.0, -904.22, -458.0})
      far = join(zone, id: 7_702, position: {-42.0, -904.22, -415.0})
      Instance.scripts(zone, {:signal_maps, "branch_cavern", nil})
      boss_down(zone, "thunderfoot")

      assert eventually(fn -> player_health(zone, far) < @sturdy end, 14_000), "the far player burns"
      assert player_health(zone, beside) == @sturdy
    end

    test "the chasm is crossed when a player reaches its end: objective 329" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "branch_chasm", nil})
      boss_down(zone, "thunderfoot")
      assert eventually(fn -> status_of(zone, 339) == :succeeded end, 3_000)
      assert status_of(zone, 329) in [nil, :inactive, :active]

      Instance.player_moved(zone, player, Dungeon.routes().chasm_end, {0.0, 0.0, 0.0})
      assert eventually(fn -> status_of(zone, 329) == :succeeded end, 5_000), "objective 329"
    end

    test "Octog down opens Mordechai's door" do
      zone = dungeon_zone()
      boss_down(zone, "octog")
      assert eventually(fn -> status_of(zone, 323) == :succeeded end, 3_000)
      assert_action(zone, {:door, {:spawned, {:door, 32_943}}, :open})
    end

    test "a death loses Deathless (840), once; in the cavern also Survive the heat (838)" do
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      refute lost?(zone, 840)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 840) end, 3_000), "840 lost"
      assert eventually(fn -> script_state(zone, "Skullcano").deaths == 1 end, 2_000)

      zone = dungeon_zone()
      _player = join(zone, position: {-42.0, -904.22, -458.0}, health: 50)
      Instance.scripts(zone, {:signal_maps, "branch_cavern", nil})
      boss_down(zone, "thunderfoot")
      assert eventually(fn -> status_of(zone, 838) == :active end, 3_000)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 838) end, 3_000), "838 lost"
    end

    test "the challenges from the bosses: meat eaten (941), a tremor on the ground (942), too few Broken Armor (943), a blinding (944), a Dark Fireball (839)" do
      # (on veteran: 943 is veteran's)
      zone = dungeon_zone(1)
      player = join(zone, position: {0.0, 0.0, 0.0})

      for {signal, data, objective} <- [
            {"meat_eaten", %{"boss" => "tugga"}, 941},
            {"tremor_hit", %{"players" => [player]}, 942},
            {"octog_down", %{"stacks" => 3, "goal" => 10}, 943},
            {"blinded", %{"players" => [player]}, 944}
          ] do
        refute lost?(zone, objective)
        Instance.scripts(zone, {:signal_maps, signal, data})
        assert eventually(fn -> lost?(zone, objective) end, 3_000), "#{objective} lost by #{signal}"
      end

      # ten stacks keep 943; an overload that did not blind him loses 944 (a second zone)
      zone = dungeon_zone(1)
      Instance.scripts(zone, {:signal_maps, "octog_down", %{"stacks" => 10, "goal" => 10}})
      Process.sleep(300)
      refute lost?(zone, 943)
      Instance.scripts(zone, {:signal_maps, "overload_missed", %{"boss" => "mordechai"}})
      assert eventually(fn -> lost?(zone, 944) end, 3_000)

      # Laveka's fireball (the hazard unit's spell) that hits a player loses 839, on the chasm path
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "branch_chasm", nil})
      boss_down(zone, "thunderfoot")
      assert eventually(fn -> status_of(zone, 839) == :active end, 3_000)
      trigger(zone, "Skullcano", :on_creature_spell, [%{guid: 1}, 39_422, [player]])
      assert eventually(fn -> lost?(zone, 839) end, 3_000), "839 lost"
    end

    # Only the Monkey Mines give Broken Armor, and only the veteran fight has them.
    test "gold can be had on normal: Bury the Bosun (943) does not open there and gold is its 300 points less; veteran as before" do
      veteran = public_events(dungeon_zone(1))[148]
      assert veteran.thresholds == [6300, 8800, 10_600]
      assert Enum.find(veteran.objective_states, &(&1.id == 943)).status == :active

      zone = dungeon_zone(0)
      assert eventually(fn -> public_events(zone)[148].thresholds == [6300, 8800, 10_300] end, 3_000)
      assert status_of(zone, 943) == :inactive
      for id <- [840, 941, 942], do: assert(status_of(zone, id) == :active, "challenge #{id} is open")

      # Every point there is without 943, on either path, is gold; one challenge less is silver, as on veteran.
      thresholds = public_events(zone)[148].thresholds

      for {path_optional, path_challenge} <- [{337, 839}, {338, 838}] do
        rest = @bosses ++ @optional ++ [path_optional, path_challenge, 3203]
        run = fn challenges -> %{event(done(rest ++ challenges)) | thresholds: thresholds} end
        assert PublicEvent.medal_tier(run.([841, 941, 942, 944]), 0) == 3
        assert PublicEvent.medal_tier(run.([841, 941, 942]), 0) == 2
      end
    end

    # Recordings of retail: on normal the tracker never lists it, in the whole fight with Mordechai. Its points count
    # for the gold of normal, so it is won and lost as before.
    test "Like Starin' at the Sun (944) is not shown on normal: won with Mordechai's death, lost by a blinded player; on veteran it is shown" do
      assert status_of(dungeon_zone(1), 944) == :active

      zone = dungeon_zone(0)
      _player = join(zone, position: {0.0, 0.0, 0.0})
      assert eventually(fn -> status_of(zone, 944) == :inactive end, 3_000)
      Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "mordechai"}})
      assert eventually(fn -> status_of(zone, 841) == :active end, 3_000)
      assert status_of(zone, 944) == :inactive, "still not shown in his fight"
      boss_down(zone, "mordechai")
      assert eventually(fn -> public_events(zone)[148].status == :success end, 5_000)
      assert status_of(zone, 944) == :succeeded

      zone = dungeon_zone(0)
      player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "blinded", %{"players" => [player]}})
      assert eventually(fn -> lost?(zone, 944) end, 3_000)
      boss_down(zone, "mordechai")
      assert eventually(fn -> public_events(zone)[148].status == :success end, 5_000)
      assert lost?(zone, 944)
    end

    test "on normal Octog's death without Broken Armor loses nothing, and the end counts no Bury the Bosun (943)" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone(0)
      _player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "octog_down", %{"stacks" => 0, "goal" => 10}})
      boss_down(zone, "octog")
      assert eventually(fn -> status_of(zone, 323) == :succeeded end, 3_000)
      assert status_of(zone, 943) == :inactive

      boss_down(zone, "tugga")
      boss_down(zone, "mordechai")
      assert eventually(fn -> public_events(zone)[148].status == :success end, 5_000)
      assert status_of(zone, 943) == :inactive
      assert_receive {:event, :instance_completed, %{challenges: 7, outcome: "success"}}, 5_000
    end

    test "every trash kill counts for Kill Enemies (5345); a Jailor frees three prisoners (336)" do
      zone = dungeon_zone(0, [{:creature, [24_510, 24_908], BezgelorWorld.Scripts.Skullcano.Jailor, nil}, {:creature, [24_507, 24_508, 24_509], BezgelorWorld.Scripts.Skullcano.Prisoner, nil}])
      player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {24_510, {5.0, 0.0, 0.0}}})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {24_507, {7.0, 0.0, 0.0}}})
      jailor = eventually(fn -> with [c | _] <- creatures_of(zone, 24_510, {5.0, 0.0, 0.0}, 3.0), do: c.entity.guid end, 3_000)
      assert jailor

      {:ok, :damaged, _} = damage(zone, jailor, player, 1)
      assert_action(zone, {:set_faction, :self, 390})
      damage(zone, jailor, player, 1_000_000_000)

      assert eventually(fn -> count_of(zone, 336) == 3 end, 3_000), "three prisoners freed"
      assert eventually(fn -> count_of(zone, 5345) == 1 end, 3_000), "one trash kill"
      assert_action(zone, {:set_faction, :self, 219})
    end

    test "a Prisoner is freed though the Jailor's corpse fell to a floor far below, and not by one of another cell" do
      zone = dungeon_zone(0, [{:creature, [24_507, 24_508, 24_509], BezgelorWorld.Scripts.Skullcano.Prisoner, nil}])
      join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {24_507, {7.0, 0.0, 0.0}}})
      assert eventually(fn -> creatures_of(zone, 24_507, {7.0, 0.0, 0.0}, 3.0) != [] end, 3_000)

      Instance.scripts(zone, {:signal_maps, :free, {40.0, 0.0, 0.0}})
      assert_action(zone, {:signal, _, :freed, %{position: {40.0, _, _}}})
      refute Enum.any?(actions(zone), &match?({_, {:set_faction, :self, 219}}, &1))
      Instance.scripts(zone, {:signal_maps, :free, {5.0, -31.0, 0.0}})
      assert_action(zone, {:set_faction, :self, 219})
    end

    test "a Primal Fire Essence within 4 m is gathered (337)" do
      zone = dungeon_zone(0, [{:creature, [51_861], BezgelorWorld.Scripts.Skullcano.Essence, nil}])
      player = join(zone, position: {30.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "branch_chasm", nil})
      boss_down(zone, "thunderfoot")
      assert eventually(fn -> status_of(zone, 337) == :active end, 3_000)
      [first | _] = creatures_of(zone, 51_861, {75.0, -905.0, -790.0}, 100.0)
      Instance.player_moved(zone, player, first.entity.position, {0.0, 0.0, 0.0})
      assert eventually(fn -> count_of(zone, 337) >= 1 end, 4_000), "an essence gathered"
    end

    # Recordings of retail: the ten minutes stand at 9:59 as Gruh'ar's objective clears, on normal and on veteran.
    for {name, difficulty} <- [{"normal", 0}, {"veteran", 1}] do
      test "Gruh'ar's death starts the 600 s challenge 841 on #{name}, and Mordechai's engagement does not start it again" do
        zone = dungeon_zone(unquote(difficulty))
        _player = join(zone, position: {0.0, 0.0, 0.0})
        assert status_of(zone, 841) == :inactive
        boss_down(zone, "gruhar")
        assert eventually(fn -> status_of(zone, 841) == :active end, 3_000)

        Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "mordechai"}})
        # (a second signal, answered after the first: both have run when its loss is seen)
        Instance.scripts(zone, {:signal_maps, "meat_eaten", %{"boss" => "tugga"}})
        assert eventually(fn -> lost?(zone, 941) end, 3_000)
        assert Enum.count(actions(zone), &match?({_, {:public_event, :activate, 148, 841}}, &1)) == 1

        boss_down(zone, "mordechai")
        assert eventually(fn -> status_of(zone, 841) == :succeeded end, 5_000)
      end
    end

    test "Gruh'ar's death is told to the map script by his own encounter, on both difficulties" do
      deaths =
        for %{"name" => name, "script" => %{"encounter" => %{"on_death" => on_death}}} <- doc()["encounters"],
            %{"signal" => "map", "name" => "boss_down", "data" => data} <- on_death,
            do: {name, data["boss"]}

      assert Enum.any?(deaths, &match?({_, "gruhar"}, &1)), inspect(deaths)
    end

    test "Mordechai: engaged starts the 600 s challenge 841; down within time completes it and the event; Tugga skipped, 941 is lost; the medal carries the points" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "mordechai"}})
      assert eventually(fn -> status_of(zone, 841) == :active end, 3_000)

      boss_down(zone, "mordechai")
      assert eventually(fn -> public_events(zone)[148].status == :success end, 5_000), "the event did not complete"
      assert status_of(zone, 841) == :succeeded
      assert status_of(zone, 324) == :succeeded and status_of(zone, 3203) == :succeeded, "timer bonus"
      assert lost?(zone, 941), "Tugga was not killed: his diet is not earned"
      assert status_of(zone, 942) == :succeeded and status_of(zone, 840) == :succeeded, "held challenges succeed"
      assert_receive {:event, :instance_completed, %{world_id: _, medal: medal, medal_points: points, deaths: 0, outcome: "success"}}, 5_000
      assert points >= 500 + 2500 + 300 and medal in 0..3
    end

    test "Tugga down first keeps his diet challenge" do
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      boss_down(zone, "tugga")
      boss_down(zone, "mordechai")
      assert eventually(fn -> public_events(zone)[148].status == :success end, 5_000)
      assert status_of(zone, 941) == :succeeded
    end
  end
end
