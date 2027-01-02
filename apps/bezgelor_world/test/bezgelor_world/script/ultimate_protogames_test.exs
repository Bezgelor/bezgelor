defmodule BezgelorWorld.Script.UltimateProtogamesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.UltimateProtogamesTest do
  @moduledoc """
  Ultimate Protogames to Level 2: the data (every boss, kit, room, rule and the medal points), the encounter scripts run
  in a real zone with the client oracle on every packet (`BezgelorWorld.ScriptCase`), the dungeon's map script (the run,
  the six rooms, waves, rules, the score, the end). The data's timers are shortened where a test would wait for them;
  spells, targets, phases and thresholds are the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.UltimateProtogamesTest.Spawner
  alias BezgelorWorld.Scripts.UltimateProtogames, as: Dungeon
  alias BezgelorWorld.Scripts.UltimateProtogames.{Boss, Bubbles, Fuse, HutHut, Marauder, SlimyFeast}

  @bev 61_463
  @slimy 61_468
  @hut 61_417
  @master 63_319
  @gatekeeper 62_428
  @warden 62_324
  @mondo 62_575
  @bubbles 62_010
  @incinerator 62_902
  @ruffles 65_794
  @marauder 61_822
  @bomber 62_371
  @bosses [@bev, @slimy, @hut, @master, @gatekeeper, @warden, @mondo, @bubbles, @incinerator, @ruffles]
  @sturdy 100_000_000

  defp doc, do: Instances.for_world(2980)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)

  defp modules, do: [Boss, SlimyFeast, HutHut, Bubbles, Fuse, Marauder]

  # -- the data ------------------------------------------------------------------------------------

  describe "the data" do
    test "the eleven encounters and every kit have a labelled script, bound to their creature" do
      assert Enum.map(doc()["encounters"], & &1["id"]) ==
               ~w(bev_o_rage slimy_feast hut_hut elemental_master gatekeeper warden mondos_monstrosity bubbles incinerator ruffles hms_phineas)

      assert length(doc()["trash"]) >= 30

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        expected = if e["script"]["module"], do: Module.concat(BezgelorWorld.Scripts, e["script"]["module"]), else: Encounter

        for id <- Map.values(e["creature_id"]) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter | modules()] end)
          assert [{^expected, %{creature_id: ^id}}] = bound, "creature #{id} (#{e["id"]}) unbound: #{inspect(bound)}"
        end
      end
    end

    test "every phase and ability carries a label and a basis; the abilities name phases that exist" do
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

    test "the spells the scripts cast exist and belong to the room the basis names" do
      belong = %{
        "bev_o_rage" => ~r/e2680 - Vending Machine/,
        "slimy_feast" => ~r/Slimy Feast/,
        "hut_hut" => ~r/e2675 - Hut-Hut/,
        "elemental_master" => ~r/e2674 - Mini Boss/,
        "gatekeeper" => ~r/e2678 - Sneaky Prison/,
        "warden" => ~r/e2678 - Sneaky Prison/,
        "mondos_monstrosity" => ~r/e2673 - Crate Destruction/,
        "bubbles" => ~r/Squirg - Gorganoth/,
        "incinerator" => ~r/e2676 - Turret/,
        "ruffles" => ~r/Critter - Ravenok/,
        "hms_phineas" => ~r/e2677 - Super Smash/
      }

      for e <- doc()["encounters"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]), spell != nil do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ belong[e["id"]], "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      for e <- doc()["encounters"] ++ doc()["trash"], entry <- get_in(script_of(e), ["extra", "armored"]) || [], spell <- entry["spells"] ++ List.wrap(entry["moo"]) do
        assert {:ok, _} = BezgelorData.Store.get(:spells, spell), "armored spell #{spell} of #{e["id"]}"
      end

      for t <- doc()["trash"], a <- script_of(t)["abilities"], spell <- spells_of(a["spell4_id"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ ~r/\[UP\]|Squirg|Slimy|e26[67]\d|Critter/, "#{t["id"]} #{a["name"]}: #{row.description}"
      end

      for t <- doc()["trash"], %{} = fuse <- [get_in(script_of(t), ["extra", "fuse"])] do
        assert {:ok, _} = BezgelorData.Store.get(:spells, fuse["spell"]), "fuse spell of #{t["id"]}"
      end
    end

    test "creatures, hazards, adds, spawns and the rooms' creatures exist in the client data" do
      for e <- doc()["encounters"], enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(hz["creature"])))
        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")

      for {key, room} <- doc()["routes"]["rooms"], w <- room["waves"], s <- w["spawn"] do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(s["creature"]), "room #{key} creature #{s["creature"]}"
        assert is_integer(s["faction"])
      end

      food = get_in(script_of(encounter("slimy_feast")), ["extra", "food"])
      for id <- [food["bomb"], food["food"] | Map.values(food["crystals"])], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id))
      ink = get_in(script_of(encounter("bubbles")), ["extra", "ink"])
      assert {:ok, _} = BezgelorData.Store.get_creature_full(ink["squirglings"])
    end

    test "tuning: the archived Jabbithole health (level 50, Group) and the retail damage scale (#169)" do
      for {id, health} <- [
            {@bev, 2_538_856}, {@slimy, 2_500_014}, {@hut, 2_400_000}, {@master, 1_302_657}, {@warden, 830_314},
            {@mondo, 1_369_030}, {@bubbles, 1_430_014}, {@incinerator, 1_000_000}, {@ruffles, 3_420_014}, {@marauder, 62_700}
          ] do
        assert %{"normal" => %{health: ^health, damage_scale: 1.0}} = spec_for(id).tuning, "creature #{id}"
      end

      for tank <- [62_542, 62_543, 62_546], do: assert(%{"normal" => %{health: 1_563_977}} = spec_for(tank).tuning)

      # The waves and guards: the page where there is one, else the client's creature formula. What is only there to be broken keeps ours.
      for {id, health} <- [{62_451, 398_594}, {62_472, 404_843}, {62_428, 771_409}, {61_691, 226_783}, {62_321, 583_113}, {62_267, 554_197}, {61_537, 4_000}, {62_549, 40_000}],
          do: assert(%{"normal" => %{health: ^health}} = spec_for(id).tuning, "creature #{id}")

      for a <- spec_for(@bev).abilities, a.hazard, do: assert(a.hazard.damage_scale == 1.0)

      # every boss has an enrage (soft)
      for id <- @bosses do
        enrage = spec_for(id).enrage
        assert is_map(enrage) and enrage.after_ms == 600_000, "enrage of #{id}"
      end
    end

    test "Level 1: the start, the portals, no lockout, one phase per boss, the loot tier of a group boss and an exit" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds and "exit_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 2980}} = BezgelorWorld.Instances.portal(68_506)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(67_513)
      assert doc()["level"]["normal_creature_level"] == 50

      phase0 = for s <- Instances.spawns(doc(), :normal), s.phase == 0, do: s.creature_id
      assert Enum.sort(phase0) == List.duplicate(62_328, 8) ++ [65_751, 65_900, 67_513]
      assert %{entity_type: 14} = Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "up-exit-lobby"))

      for id <- [@bev, @slimy, @hut, @gatekeeper, @warden, @mondo], do: assert(%{tier: :group_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 50), "creature #{id}")
      for id <- [@master, @bubbles, @incinerator, @ruffles] do
        profile = BezgelorWorld.Loot.Profile.for_creature(id, 50)
        assert profile.tier in [:group_elite, :group_boss], "creature #{id}: #{inspect(profile)}"
      end

      boss_phase = for s <- Instances.spawns(doc(), :normal), s.role == "boss", do: {s.encounter, s.phase}
      assert Enum.sort(boss_phase) == Enum.sort(for {e, p} <- [{"bev_o_rage", 1}, {"slimy_feast", 2}, {"hut_hut", 3}, {"elemental_master", 4}, {"gatekeeper", 5}, {"warden", 6}, {"mondos_monstrosity", 7}, {"bubbles", 8}, {"incinerator", 9}, {"ruffles", 10}], do: {e, p})
    end

    test "the rooms: six per run (boss rooms 2, 4 and 6), every rule's objective is in the event and scored, unbuilt ones are listed" do
      routes = doc()["routes"]
      assert routes["order"]["boss_rooms"] == ~w(slimy_feast bev_o_rage hut_hut)
      assert Enum.sort(routes["order"]["boss_rooms"] ++ routes["order"]["event_pool"] ++ routes["order"]["not_built"]) == Enum.sort(Map.keys(routes["rooms"]) ++ ["proto_plunge"])

      plan = Dungeon.plan()
      assert length(plan) == 6 and [Enum.at(plan, 1), Enum.at(plan, 3), Enum.at(plan, 5)] == ~w(slimy_feast bev_o_rage hut_hut)
      events = [Enum.at(plan, 0), Enum.at(plan, 2), Enum.at(plan, 4)]
      assert length(Enum.uniq(events)) == 3 and Enum.all?(events, &(&1 in routes["order"]["event_pool"]))

      template = BezgelorData.PublicEvents.template(594)
      definition = Definitions.get(594)
      ids = Map.new(template.objectives, &{&1.id, &1})

      for {key, room} <- routes["rooms"] do
        assert labelled?(room["provenance"]) and is_binary(room["basis"]) and room["basis"] != "", key
        assert Map.has_key?(ids, room["objective"]), "#{key} objective"
        assert definition.points[room["objective"]] == room["main_points"]
        assert room["main_points"] == if(room["kind"] == "boss", do: 1500, else: 1000)

        for r <- room["rules"] do
          assert Map.has_key?(ids, r["id"]), "#{key} rule #{r["id"]}"
          assert labelled?(r["provenance"]) and is_binary(r["basis"]), "#{key} rule #{r["id"]}"
          category = ids[r["id"]].category
          assert category == String.to_atom(r["category"]), "#{key} rule #{r["id"]} is #{category} in the table"
          if r["kind"] == "unbuilt", do: refute(Map.has_key?(definition.points, r["id"]), "unbuilt #{r["id"]} must score nothing")
          if r["kind"] != "unbuilt", do: assert(definition.points[r["id"]] == r["points"] and r["points"] in [500, 250])
        end

        # every objective a rule advances needs a count (script objectives have none in the table)
        for r <- room["rules"], r["kind"] != "unbuilt", ids[r["id"]].count == 0, do: assert(definition.counts[r["id"]] == 1, "count of #{r["id"]}")
      end
    end
  end

  defp encounter(id), do: Enum.find(doc()["encounters"] ++ doc()["trash"], &(&1["id"] == id))
  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id

  defp walk(enc) do
    (enc["on_aggro"] || []) ++ (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  defp spec_for(creature_id) do
    [{_module, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m in [Encounter | modules()] end)
    spec
  end

  # -- the medals --------------------------------------------------------------------------------

  describe "the event's medals (points, like the other dungeons)" do
    defp event(statuses) do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(594), Definitions.get(594), 0)

      objectives =
        Enum.reduce(statuses, e.objectives, fn {id, status}, acc -> Map.update!(acc, id, &%{&1 | status: status}) end)

      %{e | objectives: objectives}
    end

    defp done(ids), do: for(id <- ids, do: {id, :succeeded})

    test "the client's medal points are all 0: the definition gives them (a room 1000 or 1500, an optional 500, a challenge 250)" do
      template = BezgelorData.PublicEvents.template(594)
      assert Enum.all?(template.objectives, &(&1.medal_points == 0))
      d = Definitions.get(594)
      assert d.medal == :points and d.thresholds == [6500, 10_000, 14_000] and d.scope == :instance
      assert PublicEvent.medal_points(event(done([2680]))) == 1500
      assert PublicEvent.medal_points(event(done([2680, 3206, 3205]))) == 1500 + 500 + 250
      assert PublicEvent.medal_points(event([{2680, :succeeded}, {3206, :failed}])) == 1500, "a lost medal objective scores nothing"
    end

    test "bronze for the six rooms, silver and gold with the optionals and challenges" do
      rooms = [2680, 2671, 2675, 2674, 2673, 2670]
      assert PublicEvent.medal_points(event(done(rooms))) == 3 * 1500 + 3 * 1000
      assert PublicEvent.medal_tier(event(done(Enum.take(rooms, 3))), 0) == 0
      assert PublicEvent.medal_tier(event(done(rooms)), 0) == 1
      assert PublicEvent.medal_tier(event(done(rooms ++ [3206, 3207, 3151, 3152, 2884, 2882])), 0) == 2
      bonus = [3206, 3207, 3151, 3152, 2884, 2882, 2890, 2921, 2947, 3199, 2888, 2885, 3205, 3210, 3148, 3149, 3150, 2878, 2924, 2926, 2941, 2920, 2951, 3198]
      assert PublicEvent.medal_tier(event(done(rooms ++ bonus)), 0) == 3
    end

    test "a failed room does not fail the event (the main objectives may fail)" do
      d = Definitions.get(594)
      for id <- [2680, 2671, 2675, 2674, 2678, 2673, 2670, 2676, 2672, 2677], do: assert(id in d.may_fail)
    end
  end

  # -- the zone: shared helpers --------------------------------------------------------------------

  defp spec(creature_id, opts) do
    spec = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 60_000)
    keep = Keyword.get(opts, :abilities)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  # The boss is done with its last cast (the runner holds every other ability back until then).
  defp free?(zone, guid), do: (Map.get(Instance.get_creature(zone, guid), :casting_until) || 0) <= System.monotonic_time(:millisecond)

  # an ability that only the module starts
  defp idle(spec, name), do: %{spec | abilities: Enum.map(spec.abilities, &if(&1.name == name, do: %{&1 | first_ms: 3_600_000, every_ms: nil}, else: &1))}

  defp module_of(creature_id), do: Registry.lookup(:creature, creature_id) |> Enum.find_value(fn {m, _} -> if m in [Encounter | modules()], do: m end)

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    Process.put(:joined, [guid | Process.get(:joined, [])])
    guid
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    scripts = [{:map, :all, Spawner, nil}, {:creature, [creature_id], module_of(creature_id), spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, 50}})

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

  defp armor_of(zone, guid) do
    Instance.get_creature(zone, guid).spawn_def
    |> Map.get(:stat_overrides, [])
    |> Enum.find_value(&if(&1.stat_id == 21, do: &1.value))
  end

  defp untouchable?(zone, guid), do: Instance.get_creature(zone, guid).script_flags |> Map.get(:invulnerable, false)
  defp moo_of(zone, guid), do: Instance.get_creature(zone, guid).script_flags |> Map.get(:moo_spell)

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)
  defp casts_at_spawned(zone), do: for({_, {:cast, {:spawned, _}, spell, _}} <- actions(zone), do: spell)

  defp spawned_ids(zone) do
    for {_, {:spawn, id, where, opts}} <- actions(zone), _ <- 1..if(is_list(where), do: length(where), else: Keyword.get(opts, :count, 1)), do: id
  end

  defp map_events(zone), do: for({_, {:signal, :map, "mechanic", %{"event" => event}}} <- actions(zone), do: event)

  defp capture_events(types \\ ~w(phase defeated reset enrage mechanic)a) do
    id = "ultimate-protogames-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      for(t <- types, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # -- Bev-O-Rage --------------------------------------------------------------------------------------

  describe "Bev-O-Rage" do
    test "Carbonated Destruction (10 s cast): interrupt armor 0, his Moment of Opportunity is the spell's own 2 s one, and an interrupt through it is a stopped theft" do
      capture_events()
      spec = spec(@bev, abilities: ["Carbonated Destruction"])
      {zone, _player, guid} = fight(@bev, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == -1
      trigger(zone, script_name(zone, guid), :on_signal, [:phase, 2])
      assert eventually(fn -> 79_320 in casts(zone) end, 4_000), "Carbonated Destruction: #{inspect(casts(zone))}"
      assert armor_of(zone, guid) == 0
      assert moo_of(zone, guid) == 79_329
      await_spell_start(79_320)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[79_320]])
      assert armor_of(zone, guid) == -1
      assert state_of(zone, guid).armored == nil
      assert_receive {:encounter_event, :mechanic, %{mechanic: "Carbonated Destruction", outcome: "interrupted"}}, 2_000
      assert "carbonated_destruction" in map_events(zone)
    end

    test "a Carbonated Destruction that completes costs everyone half their health and the map script hears of it" do
      capture_events()
      spec = spec(@bev, abilities: ["Carbonated Destruction"])
      {zone, player, guid} = fight(@bev, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      trigger(zone, script_name(zone, guid), :on_signal, [:phase, 2])
      assert eventually(fn -> 79_320 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_timer, [:armor_end, nil])
      assert_action(zone, {:hurt, ^player, 50_000_000, nil})
      assert_receive {:encounter_event, :mechanic, %{mechanic: "Carbonated Destruction", outcome: "failed"}}, 2_000
      assert "carbonated_destruction_failed" in map_events(zone)
      assert armor_of(zone, guid) == -1 and state_of(zone, guid).armored == nil
    end

    test "Sparks fall from a Spark unit on each chosen player; Reboot kicks the group into the Barrel Roll gauntlet at half health" do
      spec = spec(@bev, abilities: ["Spark"], stagger: 0)
      {zone, player, guid} = fight(@bev, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 71_110 in casts_at_spawned(zone) end, 4_000), "Spark from a hazard unit"
      assert 61_469 in spawned_ids(zone)
      await_spell_start(71_110)

      health_pct(zone, guid, player, 49)
      assert state_of(zone, guid).phase == 3
      assert_action(zone, {:cast, :self, 79_319, :self})
    end

    test "20% of his health within 15 s: the map script hears burst_20 once; slow damage does not count" do
      {zone, player, guid} = fight(@bev, spec(@bev, abilities: []), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 95)
      refute "burst_20" in map_events(zone)
      health_pct(zone, guid, player, 70)
      assert eventually(fn -> "burst_20" in map_events(zone) end, 2_000)
      health_pct(zone, guid, player, 40)
      assert Enum.count(map_events(zone), &(&1 == "burst_20")) == 1
    end

    test "the enrage: after ten minutes his damage scale triples; a wipe resets the armored state" do
      spec = spec(@bev, abilities: [])
      {zone, _player, guid} = fight(@bev, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      trigger(zone, script_name(zone, guid), :on_timer, [:enrage, nil])
      assert_action(zone, {:set_damage_scale, :self, 3.0})
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert state_of(zone, guid).armored == nil and armor_of(zone, guid) == -1
    end

    test "the enrage's damage scale ends with the fight: a wipe gives him the multipliers he was pulled with" do
      {zone, _player, guid} = fight(@bev, spec(@bev, abilities: []), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      # (damage dealt: physical, tech, magic; none of his own is 1.0)
      multipliers = fn ->
        own = Map.get(Instance.get_creature(zone, guid).entity, :properties) || %{}
        Map.new([141, 142, 143], &{&1, own[&1] || 1.0})
      end

      before = multipliers.()
      trigger(zone, script_name(zone, guid), :on_timer, [:enrage, nil])
      assert multipliers.() != before
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert multipliers.() == before
    end
  end

  # -- Slimy Feast ----------------------------------------------------------------------------------------

  describe "Slimy Feast" do
    defp slimy(food \\ %{}) do
      spec = spec(@slimy, abilities: [])
      spec = update_in(spec.extra["food"], &Map.merge(&1, Map.merge(%{"first_ms" => 600_000, "drop_every_ms" => [600_000], "eat_after_ms" => 600_000, "gastric_after_bomb_ms" => 100}, food)))
      {zone, player, guid} = fight(@slimy, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      {zone, player, guid}
    end

    defp drop(zone, guid, n) do
      before = length(spawned_ids(zone))
      trigger(zone, script_name(zone, guid), :on_timer, [:food_drop, nil])
      assert eventually(fn -> length(spawned_ids(zone)) > before end, 2_000), "food drop #{n}"
      assert eventually(fn -> length(creatures_of(zone, List.last(spawned_ids(zone)), {0.0, 0.0, 0.0}, 60.0)) >= 1 end, 2_000)
    end

    test "food lands near him; a crystal he eats gives its buff and is gone; the fourth kind is the bomb" do
      {zone, _player, guid} = slimy()
      drop(zone, guid, 0)
      assert List.last(spawned_ids(zone)) in [61_537, 61_538, 61_539, 61_540]
      trigger(zone, script_name(zone, guid), :on_timer, [{:eat, 0}, nil])
      assert Enum.any?(actions(zone), &match?({_, {:cast, :self, spell, :self}} when spell in [71_189, 71_190, 71_191, 71_192], &1)), "the buff"
      assert state_of(zone, guid).streak == 1
      assert map_size(state_of(zone, guid).buffs) == 1
      assert Enum.any?(actions(zone), &match?({_, {:despawn, g}} when is_integer(g), &1)), "the crystal is eaten"
    end

    test "food the group destroyed is denied; 30 s without eating (here 0) tells the map script no_soup" do
      {zone, player, guid} = slimy(%{"no_soup_ms" => 0})
      drop(zone, guid, 0)
      item = hd(creatures_of(zone, List.last(spawned_ids(zone)), {0.0, 0.0, 0.0}, 60.0))
      damage(zone, item.entity.guid, player, 1_000_000_000)
      trigger(zone, script_name(zone, guid), :on_timer, [{:eat, 0}, nil])
      assert eventually(fn -> "no_soup" in map_events(zone) end, 2_000)
      refute Enum.any?(actions(zone), &match?({_, {:cast, :self, spell, :self}} when spell in [71_189, 71_190, 71_191, 71_192], &1))
    end

    test "three different buffs at once: one_of_each; ten (here two) in a row: binge" do
      {zone, _player, guid} = slimy(%{"binge" => 2})

      for n <- 0..2 do
        drop(zone, guid, n)
        trigger(zone, script_name(zone, guid), :on_timer, [{:eat, n}, nil])
      end

      assert eventually(fn -> "binge" in map_events(zone) and "one_of_each" in map_events(zone) end, 2_000), inspect(map_events(zone))
      assert Enum.count(map_events(zone), &(&1 == "binge")) == 1, "once per fight"
    end

    test "a bomb he eats makes him purge: Gastric Rupture with interrupt armor 0; an interrupt gives the 10 s Moment of Opportunity" do
      capture_events()
      {zone, _player, guid} = slimy()

      for n <- 0..4 do
        drop(zone, guid, n)
        trigger(zone, script_name(zone, guid), :on_timer, [{:eat, n}, nil])
      end

      assert List.last(spawned_ids(zone)) == 61_541, "the fifth drop is the bomb"
      assert "purge_quick" in map_events(zone)
      assert eventually(fn -> 74_681 in casts(zone) end, 3_000), "Gastric Rupture"
      assert armor_of(zone, guid) == 0 and moo_of(zone, guid) == 72_392
      await_spell_start(74_681)
      assert state_of(zone, guid).streak == 0

      trigger(zone, script_name(zone, guid), :on_interrupted, [[74_681]])
      assert armor_of(zone, guid) == -1
      assert_receive {:encounter_event, :mechanic, %{mechanic: "Gastric Rupture", outcome: "interrupted"}}, 2_000
    end

    test "Acid Reflux falls from a unit on a player; Heat Wave is a self-cast channel" do
      spec = spec(@slimy, abilities: ["Acid Reflux", "Heat Wave"], stagger: 300)
      {zone, _player, _guid} = fight(@slimy, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 72_525 in casts_at_spawned(zone) end, 4_000), "Acid Reflux from a hazard unit"
      assert eventually(fn -> 72_475 in casts(zone) end, 4_000), "Heat Wave"
    end
  end

  # -- Hut-Hut ----------------------------------------------------------------------------------------------

  describe "Hut-Hut" do
    defp hut(charge \\ %{}) do
      spec = spec(@hut, abilities: [])
      spec = update_in(spec.extra["charge"], &Map.merge(&1, Map.merge(%{"first_ms" => 150, "shield_ms" => 60_000}, charge)))
      fight(@hut, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
    end

    test "Going All The Way: the charge goes out with a shield of 3.5% of his health" do
      {zone, _player, guid} = hut()
      assert eventually(fn -> 71_261 in casts(zone) end, 4_000)
      assert %{charge: %{left: 84_000}} = state_of(zone, guid)
      await_spell_start(71_261)
    end

    test "the shield broken in time: a Fumble (Butterfingers, the Touchdown Vulnerability), within 30 s the map script hears fumble_30" do
      capture_events()
      {zone, player, guid} = hut()
      assert eventually(fn -> state_of(zone, guid).charge != nil end, 4_000)
      damage(zone, guid, player, 100_000)
      assert eventually(fn -> 72_698 in casts(zone) and 71_612 in casts(zone) end, 2_000), "Butterfingers and the vulnerability"
      assert eventually(fn -> "fumble" in map_events(zone) and "fumble_30" in map_events(zone) end, 2_000)
      assert state_of(zone, guid).fumbles == 1 and state_of(zone, guid).charge == nil
      assert_receive {:encounter_event, :mechanic, %{mechanic: "going all the way", outcome: "fumble"}}, 2_000
    end

    test "the shield held: he scores and dances (Celebration Dance), Shut Out is lost" do
      capture_events()
      {zone, _player, guid} = hut()
      assert eventually(fn -> state_of(zone, guid).charge != nil end, 4_000)
      trigger(zone, script_name(zone, guid), :on_timer, [:charge_end, nil])
      assert_action(zone, {:cast, :self, 71_709, :self})
      assert "hut_scored" in map_events(zone)
      assert state_of(zone, guid).scored == 1
      assert_receive {:encounter_event, :mechanic, %{mechanic: "going all the way", outcome: "scored"}}, 2_000
    end

    test "Tackle is a cast on a random player; the linemen and special teams come with the phases" do
      spec = spec(@hut, abilities: ["Tackle", "Linemen"], stagger: 200)
      {zone, player, guid} = fight(@hut, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 71_240 in casts(zone) end, 4_000), "Tackle"
      assert eventually(fn -> free?(zone, guid) end, 4_000), "Tackle is over"
      assert eventually(fn -> 61_691 in spawned_ids(zone) end, 3_000), "linemen"
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> 63_032 in spawned_ids(zone) end, 3_000), "special teams in phase 2"
    end
  end

  # -- the Elemental Master -----------------------------------------------------------------------------------

  describe "the Elemental Master" do
    test "he goes through the forms: fire first (Fire Attuned), then water, air, earth, 22 s each, the abilities of the form only" do
      spec = spec(@master, abilities: ["Blast Back", "Fire Storm"], stagger: 200, every: 600)
      {zone, player, guid} = fight(@master, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1
      assert_action(zone, {:cast, :self, 72_013, :self})
      assert eventually(fn -> 75_920 in casts(zone) end, 4_000), "Blast Back in the fire form"
      await_spell_start(75_920)

      trigger(zone, script_name(zone, guid), :on_timer, [{:enter_phase, 2}, nil])
      assert state_of(zone, guid).phase == 2
      assert_action(zone, {:cast, :self, 72_014, :self})
      trigger(zone, script_name(zone, guid), :on_timer, [{:enter_phase, 3}, nil])
      assert_action(zone, {:cast, :self, 72_015, :self})

      health_pct(zone, guid, player, 19)
      assert state_of(zone, guid).phase == 9, "every form at once below 20%"
    end

    test "the water form's Ice Field and Cold Snap, the air form's Lightning Field and Conjure Twister, the earth form's roots" do
      spec = spec(@master, abilities: ["Ice Field", "Cold Snap", "Lightning Field", "Conjure Twister", "Restless Roots", "Rapid Overgrowth"], stagger: 100)
      {zone, _player, guid} = fight(@master, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()

      for {phase, spells} <- [{2, [75_925, 75_926]}, {3, [75_922, 75_924]}, {4, [75_928, 75_929]}] do
        trigger(zone, script_name(zone, guid), :on_timer, [{:enter_phase, phase}, nil])
        assert eventually(fn -> Enum.all?(spells, &(&1 in casts(zone) or &1 in casts_at_target(zone))) end, 5_000), "form #{phase}: #{inspect(casts(zone))}"
      end
    end
  end

  defp casts_at_target(zone), do: for({_, {:cast, :self, spell, target}} <- actions(zone), is_integer(target) or target == :target, do: spell)

  # -- the prison, Mondo, Bubbles, the Incinerator, Ruffles -----------------------------------------------------

  describe "the Gatekeeper and the Warden" do
    test "the Gatekeeper opens with Divide and Conquer and Lockdown; at 60% Smoke 'em Out and the Shield Matrix" do
      for {name, spell} <- [{"Divide and Conquer", 72_538}, {"Lockdown", 72_543}] do
        {zone, _player, _guid} = fight(@gatekeeper, spec(@gatekeeper, abilities: [name]), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
        assert eventually(fn -> spell in casts_any(zone) end, 4_000), name
        await_spell_start(spell)
      end

      spec = spec(@gatekeeper, abilities: ["Smoke 'em Out", "Shield Matrix"], stagger: 200)
      {zone, player, guid} = fight(@gatekeeper, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 59)
      assert state_of(zone, guid).phase == 2
      assert eventually(fn -> 72_544 in casts(zone) end, 4_000)
      assert eventually(fn -> 72_632 in casts(zone) end, 12_000)
    end

    test "the Warden: Guillotine, Lunge and, from 60%, Radio Reinforcements that bring a guard and a dog" do
      for {name, spell} <- [{"Guillotine", 72_579}, {"Lunge", 72_599}] do
        {zone, _player, _guid} = fight(@warden, spec(@warden, abilities: [name]), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
        assert eventually(fn -> spell in casts_any(zone) end, 4_000), name
      end

      spec = spec(@warden, abilities: ["Radio Reinforcements"])
      {zone, player, guid} = fight(@warden, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 59)
      assert eventually(fn -> 72_179 in casts(zone) end, 4_000)
      assert eventually(fn -> 62_322 in spawned_ids(zone) and 62_323 in spawned_ids(zone) end, 3_000)
    end
  end

  defp casts_any(zone), do: for({_, {:cast, _, spell, _}} <- actions(zone), do: spell)

  describe "Mondo's Monstrosity" do
    test "Earthquake and Pounce at the pull; Burrowed Pursuit (armor 1, MoO 72820) from 65%" do
      capture_events()
      {zone, _, _} = fight(@mondo, spec(@mondo, abilities: ["Earthquake"]), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 72_816 in casts(zone) end, 4_000), "Earthquake"
      {zone, _, _} = fight(@mondo, spec(@mondo, abilities: ["Pounce"]), {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 72_797 in casts_any(zone) end, 4_000), "Pounce"

      spec = spec(@mondo, abilities: ["Burrowed Pursuit"], every: 900)
      {zone, player, guid} = fight(@mondo, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 64)
      assert eventually(fn -> 72_818 in casts(zone) end, 4_000), "Burrowed Pursuit"
      assert armor_of(zone, guid) == 1 and moo_of(zone, guid) == 72_820
      trigger(zone, script_name(zone, guid), :on_interrupted, [[72_818]])
      assert armor_of(zone, guid) == -1
      assert_receive {:encounter_event, :mechanic, %{mechanic: "Burrowed Pursuit", outcome: "interrupted"}}, 2_000
    end

    test "below 30% the Shield is up (untouchable, armor 0) for its 5 s channel" do
      spec = spec(@mondo, abilities: ["Shield"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@mondo, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 29)
      assert eventually(fn -> 75_310 in casts(zone) end, 4_000)
      assert untouchable?(zone, guid) and armor_of(zone, guid) == 0
      trigger(zone, script_name(zone, guid), :on_timer, [:armor_end, nil])
      refute untouchable?(zone, guid)
    end
  end

  describe "Bubbles" do
    test "Pulverize: a 15 s cast with one point of armor; an interrupt gives the 4 s Moment of Opportunity; a cast that completes starts fifteen pounds on random players" do
      capture_events()
      spec = idle(spec(@bubbles, abilities: ["Pulverize", "Pound"], stagger: 0), "Pound")
      {zone, _player, guid} = fight(@bubbles, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 72_140 in casts(zone) end, 4_000)
      assert armor_of(zone, guid) == 1 and moo_of(zone, guid) == 76_675
      await_spell_start(72_140)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[72_140]])
      assert armor_of(zone, guid) == -1
      refute eventually(fn -> 72_142 in casts_at_spawned(zone) end, 600)
    end

    test "a Pulverize that completes starts the fifteen pounds" do
      capture_events()
      spec = idle(spec(@bubbles, abilities: ["Pulverize", "Pound"], stagger: 0), "Pound")
      {zone, _player, guid} = fight(@bubbles, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> state_of(zone, guid).armored != nil end, 4_000)
      trigger(zone, script_name(zone, guid), :on_timer, [:armor_end, nil])
      assert eventually(fn -> 72_142 in casts_at_spawned(zone) end, 4_000), "the pounds"
      assert 56_572 in spawned_ids(zone)
      assert_receive {:encounter_event, :mechanic, %{mechanic: "Pulverize", outcome: "failed"}}, 2_000
    end

    test "the Ink Shield at 66%: untouchable with four squirglings; the last one down gives him the Moment of Opportunity" do
      capture_events()
      spec = spec(@bubbles, abilities: [])
      fuse = spec(@bomber, abilities: [])
      fuse = update_in(fuse.extra["fuse"], &Map.put(&1, "after_ms", 60_000))
      extra = [{:creature, [@bomber], Fuse, fuse}]
      {zone, player, guid} = fight(@bubbles, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, extra: extra) |> pull()
      health_pct(zone, guid, player, 65)
      assert state_of(zone, guid).phase == 2
      assert untouchable?(zone, guid)
      assert match?({:error, _}, damage(zone, guid, player, 1))
      assert eventually(fn -> length(creatures_of(zone, @bomber, {0.0, 0.0, 0.0}, 40.0)) == 4 end, 3_000), "four squirglings"
      assert_receive {:encounter_event, :mechanic, %{mechanic: "ink shield", outcome: "up"}}, 2_000

      for c <- creatures_of(zone, @bomber, {0.0, 0.0, 0.0}, 40.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000), "the shield is gone"
      assert_action(zone, {:cast, :self, 76_675, :self})
      assert_receive {:encounter_event, :mechanic, %{mechanic: "ink shield", outcome: "broken"}}, 2_000
      assert {:ok, :damaged, _} = damage(zone, guid, player, 1)
    end

    test "the shield ends by itself after 40 s; a squirgling's fuse is its Squirg Burst" do
      spec = spec(@bubbles, abilities: [])
      fuse = spec(@bomber, abilities: [])
      fuse = update_in(fuse.extra["fuse"], &Map.put(&1, "after_ms", 150))
      {zone, player, guid} = fight(@bubbles, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, extra: [{:creature, [@bomber], Fuse, fuse}]) |> pull()
      health_pct(zone, guid, player, 65)
      assert untouchable?(zone, guid)
      assert eventually(fn -> 72_114 in casts(zone) end, 3_000), "Squirg Burst"
      trigger(zone, script_name(zone, guid), :on_timer, [:ink_end, nil])
      refute untouchable?(zone, guid)
    end
  end

  describe "the Incinerator and Ruffles" do
    test "the Incinerator: Incinerate on a player, Heal and a faster Incinerate from half" do
      spec = spec(@incinerator, abilities: ["Incinerate", "Heal"], stagger: 100)
      {zone, player, guid} = fight(@incinerator, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 72_616 in casts_any(zone) end, 4_000)
      await_spell_start(72_616)
      assert eventually(fn -> free?(zone, guid) end, 4_000), "Incinerate is over"
      health_pct(zone, guid, player, 49)
      assert eventually(fn -> 77_333 in casts(zone) end, 4_000), "Heal"
    end

    test "Ruffles: Pounce and Chomp; from half Rush and Lay Eggs" do
      spec = spec(@ruffles, abilities: ["Pounce", "Chomp", "Rush", "Lay Eggs"], stagger: 100, every: 800)
      {zone, player, guid} = fight(@ruffles, spec, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 77_293 in casts_any(zone) and 77_309 in casts_any(zone) end, 4_000)
      await_spell_start([77_293, 77_309])
      health_pct(zone, guid, player, 49)
      assert state_of(zone, guid).phase == 2
      assert eventually(fn -> 77_312 in casts_any(zone) and 77_267 in casts(zone) end, 4_000)
    end
  end

  describe "the marauders" do
    test "a marauder goes overboard at the damage of a kick, with most of its health left" do
      for {id, health, kick} <- [{62_266, 195_415, 90_000}, {62_267, 554_197, 150_000}, {62_270, 195_415, 90_000}] do
        assert %{module: Marauder} = module_spec(id)
        spec = %{spec_for(id) | abilities: []}
        assert spec.tuning["normal"].health == health and spec.extra["kick"]["damage"] == kick
        zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [id], Marauder, spec}])
        player = join(zone, position: {4.0, 0.0, 0.0})
        Instance.scripts(zone, {:signal_maps, :spawn, {id, {0.0, 0.0, 0.0}, 50}})
        assert eventually(fn -> match?([%{entity: %{max_health: ^health}}], creatures_of(zone, id, {0.0, 0.0, 0.0}, 20.0)) end, 3_000), "its original health"
        [%{entity: %{guid: guid}}] = creatures_of(zone, id, {0.0, 0.0, 0.0}, 20.0)
        assert {:ok, :damaged, _} = damage(zone, guid, player, kick - 1)
        refute eventually(fn -> Instance.get_creature(zone, guid).ai.state == :dead end, 300), "not yet"
        assert {:ok, :damaged, _} = damage(zone, guid, player, 1)
        assert eventually(fn -> Instance.get_creature(zone, guid).ai.state == :dead end, 3_000), "overboard"
      end
    end
  end

  describe "the kits with a fuse" do
    test "a Squirg Bomber casts its Squirg Burst on itself and is gone; the Splorg and the special teams the same" do
      fuse = spec(@bomber, abilities: [])
      fuse = update_in(fuse.extra["fuse"], &Map.merge(&1, %{"after_ms" => 150, "gone_ms" => 150}))
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [@bomber], Fuse, fuse}])
      _player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@bomber, {0.0, 0.0, 0.0}, 50}})
      assert eventually(fn -> 72_114 in casts(zone) end, 3_000)
      assert_action(zone, {:despawn, :self})

      for id <- [62_597, 63_032] do
        assert %{module: Fuse} = module_spec(id)
      end
    end
  end

  defp module_spec(creature_id) do
    [{module, _}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m in [Encounter | modules()] end)
    %{module: module}
  end

  # -- the dungeon's map script -------------------------------------------------------------------------------

  defp status_of(zone, objective) do
    case public_events(zone)[594] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, objective) do
    case public_events(zone)[594] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.count))
      _ -> nil
    end
  end

  defp lost?(zone, objective), do: status_of(zone, objective) == :failed
  defp points(zone), do: Enum.sum(for {id, :succeeded} <- statuses(zone), do: Definitions.get(594).points[id] || 0)

  defp statuses(zone) do
    case public_events(zone)[594] do
      %{objective_states: states} -> for s <- states, do: {s.id, s.status}
      _ -> []
    end
  end

  # `bound`: Creature2 ids whose shipped encounter script (and so its tuning) runs in the zone, as in the
  # game. The big crate needs it: retail gives creature 62549 a BaseHealth override of 10 billion, and the
  # script's tuning is what makes it breakable. `difficulty`: 0 normal, 1 veteran (what Prime, the only way the
  # group finder offers this dungeon, runs as).
  defp dungeon_zone(rooms, bound \\ [], difficulty \\ 0) do
    Application.put_env(:bezgelor_world, :protogames_event_rooms, rooms)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :protogames_event_rooms) end)

    zone =
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil}] ++ for(id <- bound, do: {:creature, [id], module_of(id), spec_for(id)}),
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[594] end, 3_000),
           "event 594 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    zone
  end

  defp dungeon(zone, hook, args), do: trigger(zone, "UltimateProtogames", hook, args)
  defp timer(zone, name), do: trigger(zone, "UltimateProtogames", :on_timer, [name, nil])
  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})
  defp run_state(zone), do: script_state(zone, "UltimateProtogames")

  # Start, go to room `i` and let it begin: the players step out of the starter ring.
  defp room(zone, i) do
    if run_state(zone).index == -1, do: signal(zone, "start", %{})
    if i > 0, do: timer(zone, {:next, i})
    [x, y, z] = Dungeon.routes()["rooms"][Enum.at(run_state(zone).rooms, i)]["start"]
    for guid <- Process.get(:joined, []), do: Instance.player_moved(zone, guid, {x + 15.0, y, z}, {0.0, 0.0, 0.0})
    timer(zone, {:arrive, i})
    assert eventually(fn -> (r = run_state(zone).room) && r.done == false end, 2_000), "room #{i} did not begin: #{inspect(script_errors(zone), limit: 3)}"
    run_state(zone).room
  end

  defp live_of(zone, id, centre, range), do: zone |> creatures_of(id, centre, range) |> Enum.filter(&(&1.ai.state != :dead))

  defp creature_died(zone, id), do: dungeon(zone, :on_unit_death, [%{type: :creature, creature_id: id, guid: 1}, nil])

  describe "the run" do
    test "the plan: one event room from each group between the boss rooms, Slimy Feast, Bev-O-Rage then Hut-Hut; the env fixes the draw" do
      Application.put_env(:bezgelor_world, :protogames_event_rooms, ["petting_zoo", "squirgnasium", "hms_phineas"])
      on_exit(fn -> Application.delete_env(:bezgelor_world, :protogames_event_rooms) end)
      assert Dungeon.plan() == ~w(petting_zoo slimy_feast squirgnasium bev_o_rage hms_phineas hut_hut)
      Application.delete_env(:bezgelor_world, :protogames_event_rooms)
      drawn = for _ <- 1..30, do: Dungeon.plan()
      assert Enum.all?(drawn, &(length(&1) == 6 and [Enum.at(&1, 1), Enum.at(&1, 3), Enum.at(&1, 5)] == ~w(slimy_feast bev_o_rage hut_hut))), "Bev-O-Rage always after Slimy Feast"
      # each event slot draws from its own group (Proto-Plunge, group 3's other room, is not built)
      [g1, g2, g3] = Dungeon.routes()["order"]["event_groups"]
      assert g1 == ~w(hms_phineas squirgnasium elemental_hospital) and g2 == ~w(lost_and_found prototentiary destruct_o_derby) and g3 == ~w(petting_zoo)
      assert Enum.all?(drawn, &(Enum.at(&1, 0) in g1 and Enum.at(&1, 2) in g2 and Enum.at(&1, 4) in g3)), "a room of group 1 is only ever the first event room"
      assert drawn |> Enum.flat_map(&[Enum.at(&1, 0), Enum.at(&1, 2), Enum.at(&1, 4)]) |> Enum.uniq() |> length() > 3, "the draw varies"
    end

    test "a room begins when a player steps out of the starter ring, not while the group stands in it" do
      zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
      [x, y, z] = Dungeon.routes()["rooms"]["petting_zoo"]["start"]
      player = join(zone, position: {x + 2.0, y, z})
      signal(zone, "start", %{})
      assert eventually(fn -> run_state(zone).index == 0 end, 2_000)
      timer(zone, {:arrive, 0})
      Process.sleep(300)
      assert run_state(zone).room.done == true, "the group is still in the ring"
      assert_action(zone, {:timer, {:arrive, 0}, 1_000})

      Instance.player_moved(zone, player, {x + 15.0, y, z}, {0.0, 0.0, 0.0})
      assert eventually(fn -> run_state(zone).room.done == false end, 3_000), "out of the ring, the room begins"
    end

    test "the lobby: the Start Button and an exit stand; nothing happens until the button is activated; the event starts" do
      zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
      assert status_of(zone, 3250) == :active
      assert run_state(zone).index == -1
      dungeon(zone, :on_activate, [%{name: "Scripted", guid: 1}, %{creature_id: 12_345, guid: 2}, :activate])
      assert run_state(zone).index == -1, "another unit does nothing"
      dungeon(zone, :on_activate, [%{name: "Scripted", guid: 1}, %{creature_id: 65_900, guid: 2}, :activate])
      assert eventually(fn -> run_state(zone).index == 0 end, 2_000)
      assert eventually(fn -> status_of(zone, 3250) == :succeeded end, 2_000)
      assert run_state(zone).rooms == ~w(petting_zoo slimy_feast squirgnasium bev_o_rage hms_phineas hut_hut)
      assert_action(zone, {:push, :players, {_, _, _}})
      assert_action(zone, {:despawn, {:creature_id, 65_900}})
      # (a second press starts nothing new)
      dungeon(zone, :on_activate, [%{name: "Scripted", guid: 1}, %{creature_id: 65_900, guid: 2}, :activate])
      assert run_state(zone).rooms |> length() == 6
    end

    # GitHub #2640: /c stuck put a player in the lobby, outside the run, with no way back into the room.
    test "during a run, /c stuck and the Holo-Crypt bring a player to the start of the room under way" do
      zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
      {world, instance} = zone
      zone_state = fn -> GenServer.call(Instance.via_tuple(world, instance), :get_state) end

      # Before the run: the instance's own start (the lobby).
      assert BezgelorWorld.Zone.TeleporterHooks.escape_checkpoint(zone_state.(), 1) == nil

      room(zone, 1)
      [x, y, z] = doc()["routes"]["rooms"]["slimy_feast"]["start"]

      assert {:ok, %{world_id: 2980, position: {^x, ^y, ^z}}, _label} =
               BezgelorWorld.Zone.TeleporterHooks.escape_checkpoint(zone_state.(), 1)

      checkpoint = BezgelorWorld.Zone.TeleporterHooks.escape_checkpoint(zone_state.(), 1)

      assert {:ok, %{position: {^x, ^y, ^z}}, :instance_start, _} =
               BezgelorWorld.Stuck.destination(%{
                 world_id: 2980,
                 checkpoint: checkpoint,
                 position: {0.0, 0.0, 0.0},
                 faction_id: 166,
                 bind: nil
               })

      # After the run: nil again (the exit portal stands in the last room).
      assert Dungeon.checkpoint(%{run_state(zone) | complete: true}) == nil
    end

    test "the Elemental Hospital: five waves, one after the other, then the Master; the rules resolve; the score" do
      zone = dungeon_zone(["elemental_hospital", "petting_zoo", "hms_phineas"])
      player = join(zone, position: {0.0, 0.0, 0.0})
      room = room(zone, 0)
      assert room.key == "elemental_hospital"
      assert status_of(zone, 2674) == :active
      for id <- [2887, 2891, 2892], do: assert(lost?(zone, id), "unbuilt #{id} is failed at the start")
      refute lost?(zone, 2885)
      refute lost?(zone, 2886)

      centre = {-24_991.94, -957.21, -11_038.58}

      waves = [[62_451, 62_452], [62_468, 62_469], [62_470, 62_471], [62_472, 62_473], [62_451, 62_469, 62_471, 62_473]]

      for {ids, wave} <- Enum.with_index(waves) do
        timer(zone, {:wave, 0, wave})
        assert eventually(fn -> Enum.all?(ids, fn id -> creatures_of(zone, id, centre, 60.0) != [] end) end, 3_000), "wave #{wave + 1}: #{inspect(script_errors(zone), limit: 2)}"
        for id <- ids, c <- creatures_of(zone, id, centre, 60.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
        assert eventually(fn -> count_of(zone, 2674) == wave + 1 end, 3_000), "wave #{wave + 1} cleared: #{inspect(count_of(zone, 2674))}"
      end

      assert status_of(zone, 2885) == :succeeded, "Panic Pronto: a wave in under 30 s"
      assert status_of(zone, 2886) == :succeeded, "Claustrophobic Skip: a wave without a telegraph hit"

      # the sixth step is the Master himself
      timer(zone, {:wave, 0, 5})
      assert eventually(fn -> creatures_of(zone, @master, centre, 10.0) != [] end, 3_000), "the Elemental Master appears with the last wave"
      signal(zone, "boss_engaged", %{"boss" => "elemental_master"})
      signal(zone, "boss_down", %{"boss" => "elemental_master"})
      assert eventually(fn -> status_of(zone, 2674) == :succeeded end, 3_000), "objective 2674"
      assert status_of(zone, 2888) == :succeeded and status_of(zone, 2890) == :succeeded
      assert points(zone) == 1000 + 250 + 250 + 250 + 500, inspect(statuses(zone))
      assert run_state(zone).room.done
      assert_action(zone, {:timer, {:next, 1}, 6_000})
    end

    test "a boss room: Bev-O-Rage appears, his events are the challenges, a Spark hit more than four times loses Coordination" do
      zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
      player = join(zone, position: {0.0, 0.0, 0.0})
      room = room(zone, 3)
      assert room.key == "bev_o_rage"
      assert eventually(fn -> creatures_of(zone, @bev, {-12_737.13, -797.09, 1_326.35}, 5.0) != [] end, 3_000), "Bev-O-Rage at his anchor"
      assert status_of(zone, 4669) in [:succeeded, :active]
      assert lost?(zone, 3209), "unbuilt"
      refute lost?(zone, 3208)

      signal(zone, "boss_engaged", %{"boss" => "bev_o_rage"})
      for _ <- 1..3, do: signal(zone, "mechanic", %{"event" => "carbonated_destruction", "boss" => "bev_o_rage"})
      assert eventually(fn -> status_of(zone, 3207) == :succeeded end, 2_000), "75 coins"
      signal(zone, "mechanic", %{"event" => "burst_20", "boss" => "bev_o_rage"})
      assert eventually(fn -> status_of(zone, 3210) == :succeeded end, 2_000)

      # four Spark hits are fine, the fifth loses the challenge
      for _ <- 1..4, do: dungeon(zone, :on_creature_spell, [%{guid: 1}, 71_110, [player]])
      refute lost?(zone, 3205)
      dungeon(zone, :on_creature_spell, [%{guid: 1}, 71_110, [player]])
      assert eventually(fn -> lost?(zone, 3205) end, 2_000)
      # a hit on nobody does not count
      dungeon(zone, :on_creature_spell, [%{guid: 1}, 71_182, [99_999]])

      signal(zone, "boss_down", %{"boss" => "bev_o_rage"})
      assert eventually(fn -> status_of(zone, 2680) == :succeeded end, 3_000)
      assert status_of(zone, 3206) == :succeeded, "Caffeinated: well within seven minutes"
      assert points(zone) == 1500 + 500 + 500 + 250 + 250 and Enum.all?([2680, 3206, 3207, 3208, 3210], &(status_of(zone, &1) == :succeeded)), inspect(statuses(zone))
      # a boss room gives the loot time before the next room
      assert_action(zone, {:timer, {:next, 4}, 20_000})
    end

    test "Happy Feet: thirty seconds from the pull with fewer than five Tri Burst hits; the fifth loses it; a wipe starts the time again" do
      fight = fn ->
        zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
        player = join(zone, position: {0.0, 0.0, 0.0})
        room(zone, 3)
        {zone, player, fn n -> for(_ <- 1..n, do: dungeon(zone, :on_creature_spell, [%{guid: 1}, 71_182, [player]])) end}
      end

      pull = fn zone ->
        signal(zone, "boss_engaged", %{"boss" => "bev_o_rage"})
        assert eventually(fn -> is_integer(run_state(zone).room.rules[3208].start) end, 2_000), "the pull starts the clock"
        run_state(zone).room.rules[3208].start
      end

      {zone, _player, hit} = fight.()
      # before the pull there is no clock, so nothing counts
      hit.(5)
      refute lost?(zone, 3208)
      start = pull.(zone)
      assert_action(zone, {:timer, {:hits_over, 3, 3208, ^start}, 30_000})
      hit.(4)
      refute status_of(zone, 3208) == :succeeded, "before the time is over"
      timer(zone, {:hits_over, 3, 3208, start})
      assert eventually(fn -> status_of(zone, 3208) == :succeeded end, 2_000), "four hits in thirty seconds"

      {zone, _player, hit} = fight.()
      pull.(zone)
      hit.(5)
      assert eventually(fn -> lost?(zone, 3208) end, 2_000), "the fifth hit"

      # a wipe: the old clock no longer decides, and the next pull begins with no hits
      {zone, _player, hit} = fight.()
      old = pull.(zone)
      hit.(4)
      signal(zone, "boss_reset", %{"boss" => "bev_o_rage"})
      assert eventually(fn -> run_state(zone).room.rules[3208].start == nil end, 2_000)
      timer(zone, {:hits_over, 3, 3208, old})
      refute status_of(zone, 3208) == :succeeded, "nobody fights him"
      start = pull.(zone)
      hit.(4)
      refute lost?(zone, 3208), "the hits before the wipe are forgotten"
      timer(zone, {:hits_over, 3, 3208, start})
      assert eventually(fn -> status_of(zone, 3208) == :succeeded end, 2_000)
      assert script_errors(zone) == []
    end

    test "Claustrophobic Skip: a wave with a telegraph hit does not count, the next one without does" do
      zone = dungeon_zone(["elemental_hospital", "petting_zoo", "hms_phineas"])
      player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      centre = {-24_991.94, -957.21, -11_038.58}

      clear = fn ids, wave ->
        for id <- ids, c <- creatures_of(zone, id, centre, 60.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
        assert eventually(fn -> count_of(zone, 2674) == wave + 1 end, 3_000), "wave #{wave + 1} cleared"
      end

      arrive = fn ids, wave ->
        timer(zone, {:wave, 0, wave})
        assert eventually(fn -> Enum.all?(ids, &(creatures_of(zone, &1, centre, 60.0) != [])) end, 3_000), "wave #{wave + 1}"
      end

      arrive.([62_451, 62_452], 0)
      # Growing Purge, a telegraph of the first wave's Smoldering Stumpkin
      dungeon(zone, :on_creature_spell, [%{guid: 1}, 72_947, [player]])
      clear.([62_451, 62_452], 0)
      refute status_of(zone, 2886) == :succeeded, "the first wave hit a player"
      refute lost?(zone, 2886), "there are more waves"

      arrive.([62_468, 62_469], 1)
      # its plain swing is no telegraph
      dungeon(zone, :on_creature_spell, [%{guid: 1}, 72_956, [player]])
      clear.([62_468, 62_469], 1)
      assert eventually(fn -> status_of(zone, 2886) == :succeeded end, 2_000)
      assert script_errors(zone) == []
    end

    test "Sixth Sense: twenty-five seconds from the first wave of marauders with at most five telegraph hits" do
      board = fn hits ->
        zone = dungeon_zone(["hms_phineas", "petting_zoo", "squirgnasium"])
        player = join(zone, position: {0.0, 0.0, 0.0})
        room(zone, 0)
        refute lost?(zone, 2953)
        timer(zone, {:wave, 0, 0})
        assert eventually(fn -> is_integer(run_state(zone).room.rules[2953].start) end, 3_000), "the first wave starts the clock"
        start = run_state(zone).room.rules[2953].start
        for _ <- 1..hits, do: dungeon(zone, :on_creature_spell, [%{guid: 1}, 72_478, [player]])
        # (the second wave does not start it again)
        timer(zone, {:wave, 0, 1})
        assert eventually(fn -> run_state(zone).room.waves_spawned == 2 end, 3_000)
        {zone, start}
      end

      {zone, start} = board.(5)
      timer(zone, {:hits_over, 0, 2953, start})
      assert eventually(fn -> status_of(zone, 2953) == :succeeded end, 2_000), "five hits"
      {zone, _start} = board.(6)
      assert eventually(fn -> lost?(zone, 2953) end, 2_000), "six hits"
    end

    test "a death loses No Deaths (an optional of the Prototentiary and the Derby) once; a wipe puts the group back at the room's start" do
      zone = dungeon_zone(["prototentiary", "destruct_o_derby", "petting_zoo"])
      _player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      room(zone, 0)
      refute lost?(zone, 2857)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 2857) end, 3_000), "No Deaths lost"
      assert eventually(fn -> run_state(zone).deaths == 1 end, 2_000)
      assert_action(zone, {:timer, {:regroup, 0}, 15_000})
      timer(zone, {:regroup, 0})
      assert_action(zone, {:push, :players, {_, _, _}})
    end

    test "the Prototentiary: the Gatekeeper, then the Warden four seconds after; drive-by and undetectable are clocks" do
      zone = dungeon_zone(["prototentiary", "petting_zoo", "hms_phineas"])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      room = room(zone, 0)
      assert room.key == "prototentiary"
      assert eventually(fn -> creatures_of(zone, @gatekeeper, {-20_819.11, -940.86, -7_005.36}, 5.0) != [] end, 3_000)
      assert creatures_of(zone, @warden, {-20_711.74, -945.68, -6_945.45}, 5.0) == [], "the Warden comes after"
      for id <- [2852, 2856, 2858, 2859], do: assert(lost?(zone, id), "unbuilt #{id}")

      signal(zone, "boss_down", %{"boss" => "gatekeeper"})
      assert eventually(fn -> status_of(zone, 2853) == :succeeded end, 2_000), "Drive-by"
      assert_action(zone, {:timer, {:next_boss, 0}, 4_000})
      timer(zone, {:next_boss, 0})
      assert eventually(fn -> creatures_of(zone, @warden, {-20_711.74, -945.68, -6_945.45}, 5.0) != [] end, 3_000)
      assert run_state(zone).room.done == false

      # Undetectable's 90 s start with the fight, not with the Warden's appearance
      assert run_state(zone).room.rules[2855].start == nil
      signal(zone, "boss_engaged", %{"boss" => "warden"})
      assert eventually(fn -> run_state(zone).room.rules[2855].start != nil end, 2_000)
      assert_action(zone, {:timer, {:within, 0, 2855}, 90_000})

      signal(zone, "boss_down", %{"boss" => "warden"})
      assert eventually(fn -> status_of(zone, 2678) == :succeeded end, 3_000)
      assert status_of(zone, 2855) == :succeeded and status_of(zone, 2857) == :succeeded and status_of(zone, 2863) == :succeeded
      assert status_of(zone, 2847) == :succeeded and status_of(zone, 2864) == :succeeded
    end

    test "Lost and Found: eighty crates in four waves, the big crate releases Mondo's Monstrosity, who must fall too" do
      zone = dungeon_zone(["lost_and_found", "petting_zoo", "hms_phineas"], [62_549])
      player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      centre = {-16_538.12, -907.6, -10_971.83}
      kill_all = fn ids -> for id <- ids, c <- creatures_of(zone, id, centre, 80.0), do: damage(zone, c.entity.guid, player, 1_000_000_000) end

      timer(zone, {:wave, 0, 0})
      assert eventually(fn -> length(live_of(zone, 62_548, centre, 80.0)) == 20 end, 3_000), "20 crates"
      kill_all.([62_548])
      assert eventually(fn -> count_of(zone, 2673) == 20 end, 3_000)
      assert eventually(fn -> status_of(zone, 2924) == :succeeded end, 2_000), "Dust Storm: 20 crates in 20 s"

      timer(zone, {:wave, 0, 1})
      assert eventually(fn -> length(live_of(zone, 62_548, centre, 80.0)) == 20 end, 3_000)
      kill_all.([62_548, 62_576])
      assert eventually(fn -> count_of(zone, 2673) == 40 end, 3_000)

      timer(zone, {:wave, 0, 2})
      assert eventually(fn -> creatures_of(zone, 62_549, centre, 80.0) != [] end, 3_000), "the big crate"
      assert creatures_of(zone, @mondo, centre, 80.0) == []
      kill_all.([62_549])
      assert eventually(fn -> creatures_of(zone, @mondo, centre, 80.0) != [] end, 3_000), "Mondo's Monstrosity comes out of the big crate"
      assert status_of(zone, 2920) == :succeeded, "Mondo's Crate within 60 s"
      kill_all.([62_548, 62_576])
      assert eventually(fn -> count_of(zone, 2673) == 60 end, 3_000)

      timer(zone, {:wave, 0, 3})
      assert eventually(fn -> length(live_of(zone, 62_548, centre, 80.0)) == 20 end, 3_000)
      kill_all.([62_548, 62_576])
      assert eventually(fn -> count_of(zone, 2673) == 80 or status_of(zone, 2673) == :succeeded end, 3_000)
      assert run_state(zone).room.done == false, "the Monstrosity is still up"

      signal(zone, "boss_down", %{"boss" => "mondos_monstrosity"})
      assert eventually(fn -> status_of(zone, 2673) == :succeeded end, 3_000)
      assert status_of(zone, 2926) == :succeeded and status_of(zone, 2941) == :succeeded and status_of(zone, 2921) == :succeeded
    end

    test "Lost and Found as players get it (Prime, a veteran instance): the big crate can be broken and the room played to its end" do
      # Every creature of the room with its shipped script. The test starts the waves and does the damage; what the
      # deaths set off (the Monstrosity, the end of the room) comes from the scripts.
      zone = dungeon_zone(["lost_and_found", "petting_zoo", "hms_phineas"], [62_548, 62_549, 62_576, @mondo], 1)
      player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      centre = {-16_538.12, -907.6, -10_971.83}
      kill_all = fn ids -> for id <- ids, c <- live_of(zone, id, centre, 80.0), do: damage(zone, c.entity.guid, player, c.entity.max_health) end

      for wave <- 0..3 do
        timer(zone, {:wave, 0, wave})
        # the third wave has the big crate in place of one of its twenty
        crates = if wave == 2, do: 19, else: 20
        assert eventually(fn -> length(live_of(zone, 62_548, centre, 80.0)) == crates end, 3_000), "#{crates} crates of wave #{wave + 1}"

        if wave == 2 do
          assert eventually(fn -> live_of(zone, 62_549, centre, 80.0) != [] end, 3_000), "the big crate"
          [crate] = live_of(zone, 62_549, centre, 80.0)
          # the health we give it; its own of 10 billion would outlast this
          damage(zone, crate.entity.guid, player, 40_000)
          assert eventually(fn -> live_of(zone, @mondo, centre, 80.0) != [] end, 3_000), "Mondo's Monstrosity comes out of the big crate"
        end

        kill_all.([62_548, 62_576])
        done = 20 * (wave + 1)
        assert eventually(fn -> count_of(zone, 2673) == done or status_of(zone, 2673) == :succeeded end, 3_000), "#{done} crates"
      end

      assert run_state(zone).room.done == false, "the Monstrosity is still up"
      kill_all.([@mondo])

      assert eventually(fn -> run_state(zone).room.done end, 3_000), "the Monstrosity's death ends the room"
      assert [{"lost_and_found", true, _}] = run_state(zone).results
      assert status_of(zone, 2673) == :succeeded
      assert script_errors(zone) == []
    end

    test "the Destruct-O-Derby: three tanks and the Incinerator; the tanks down end the room; the timer fails it" do
      zone = dungeon_zone(["destruct_o_derby", "petting_zoo", "hms_phineas"])
      player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      centre = {-29_034.0, -940.84, 1_574.81}
      timer(zone, {:wave, 0, 0})
      assert eventually(fn -> Enum.all?([62_542, 62_543, 62_546], fn id -> creatures_of(zone, id, centre, 60.0) != [] end) end, 3_000), "three tanks"
      assert creatures_of(zone, @incinerator, centre, 80.0) != [], "the Incinerator"
      refute status_of(zone, 2676) == :active, "the timed objective is not run by the event's clock"

      for id <- [62_542, 62_543, 62_546], c <- creatures_of(zone, id, centre, 60.0), do: damage(zone, c.entity.guid, player, 2_000_000_000)
      assert eventually(fn -> run_state(zone).room.done end, 4_000), "the room is done"
      assert status_of(zone, 2676) == :succeeded
      for id <- [2868, 2869, 2872], do: assert(status_of(zone, id) == :succeeded, "objective #{id}")
      assert lost?(zone, 2870), "Redemption Value with every tank destroyed at once"
      assert_action(zone, {:despawn, {:spawned, :phase_9}})

      zone = dungeon_zone(["destruct_o_derby", "petting_zoo", "hms_phineas"])
      _ = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      timer(zone, {:room_fail, 0})
      assert eventually(fn -> run_state(zone).results |> Enum.any?(&match?({"destruct_o_derby", false, _}, &1)) end, 3_000)
      refute status_of(zone, 2676) == :succeeded
      assert public_events(zone)[594].status == :active, "a failed room does not fail the event"
    end

    test "Redemption Value: the three tanks at half health, none destroyed; one destroyed before that loses it" do
      centre = {-29_034.0, -940.84, 1_574.81}
      tanks = [62_542, 62_543, 62_546]

      derby = fn ->
        zone = dungeon_zone(["destruct_o_derby", "petting_zoo", "hms_phineas"])
        # (among them: tanks whose foe is out of reach go home and heal)
        player = join(zone, position: {-29_034.0, -940.84, 1_570.0})
        room(zone, 0)
        timer(zone, {:wave, 0, 0})
        assert eventually(fn -> Enum.all?(tanks, &(creatures_of(zone, &1, centre, 60.0) != [])) end, 3_000), "three tanks"
        refute lost?(zone, 2870), "lost as the room begins"
        {zone, player, for(id <- tanks, do: creatures_of(zone, id, centre, 60.0) |> hd() |> Map.fetch!(:entity))}
      end

      half = fn zone, player, tank -> {:ok, :damaged, _} = damage(zone, tank.guid, player, div(tank.max_health, 2) + 1) end

      {zone, player, [red, blue, yellow]} = derby.()
      for tank <- [red, blue], do: half.(zone, player, tank)
      Process.sleep(1_200)
      refute status_of(zone, 2870) == :succeeded, "done with the third tank whole"
      half.(zone, player, yellow)
      assert eventually(fn -> status_of(zone, 2870) == :succeeded end, 3_000), "not done with all three at half health"
      # (destroyed after it, as the room asks: it stays done)
      for tank <- [red, blue, yellow], do: damage(zone, tank.guid, player, 2_000_000_000)
      assert eventually(fn -> status_of(zone, 2676) == :succeeded end, 4_000)
      assert status_of(zone, 2870) == :succeeded

      {zone, player, [red, blue, yellow]} = derby.()
      damage(zone, red.guid, player, 2_000_000_000)
      assert eventually(fn -> lost?(zone, 2870) end, 3_000), "kept with a tank destroyed"
      for tank <- [blue, yellow], do: half.(zone, player, tank)
      Process.sleep(1_200)
      assert lost?(zone, 2870)
      assert script_errors(zone) == []
    end

    test "Pest Control runs its 180 s and succeeds at the end; critters count for Slaughterhouse; Ruffles for Hunt Ruffles" do
      zone = dungeon_zone(["petting_zoo", "squirgnasium", "hms_phineas"])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      for _ <- 1..40, do: creature_died(zone, 62_595)
      assert eventually(fn -> status_of(zone, 2898) == :succeeded end, 3_000), "40 critters"
      for _ <- 1..6, do: creature_died(zone, 62_598)
      assert eventually(fn -> status_of(zone, 2927) == :succeeded end, 3_000)
      for _ <- 1..7, do: creature_died(zone, 62_597)
      assert eventually(fn -> status_of(zone, 2925) == :succeeded end, 3_000), "Splorg Spree"
      refute status_of(zone, 2672) == :succeeded, "not before the time"

      signal(zone, "boss_down", %{"boss" => "ruffles"})
      assert eventually(fn -> status_of(zone, 4561) == :succeeded end, 2_000)
      timer(zone, {:room_time, 0})
      assert eventually(fn -> status_of(zone, 2672) == :succeeded end, 3_000)
      assert run_state(zone).room.done
    end

    test "H.M.S. Phineas: a hundred marauders (and asteroids) in 300 s win; the kick counts are challenges" do
      zone = dungeon_zone(["hms_phineas", "petting_zoo", "squirgnasium"])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      for _ <- 1..99, do: creature_died(zone, @marauder)
      assert eventually(fn -> count_of(zone, 2700) == 99 end, 5_000)
      refute run_state(zone).room.done
      creature_died(zone, 62_081)
      assert eventually(fn -> run_state(zone).room.done end, 3_000)
      assert status_of(zone, 2677) == :succeeded and status_of(zone, 2700) == :succeeded
      for id <- [2922, 2923, 2954, 2955, 2956], do: assert(status_of(zone, id) == :succeeded, "kick challenge #{id}")
      assert lost?(zone, 2957), "unbuilt"
      assert status_of(zone, 2952) == :succeeded, "no marauder outlived 25 s"
    end

    test "H.M.S. Phineas: a marauder that goes overboard at its kick damage is one of the hundred, and both who hit it are credited" do
      Bezgelor.Events.TestHelpers.subscribe([:combat_kill])
      zone = dungeon_zone(["hms_phineas", "petting_zoo", "squirgnasium"], [62_266])
      {centre, ids} = {{-28_987.19, -895.82, -6_882.52}, [7_101, 7_102]}
      [first, second] = for id <- ids, do: join(zone, id: id, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      timer(zone, {:wave, 0, 0})
      assert eventually(fn -> live_of(zone, 62_266, centre, 60.0) != [] end, 3_000), "the first wave of marauders"
      [%{entity: %{guid: guid}} | _] = live_of(zone, 62_266, centre, 60.0)

      assert {:ok, :damaged, _} = damage(zone, guid, first, 45_000)
      assert {:ok, :damaged, _} = damage(zone, guid, second, 44_999)
      refute_receive {:event, :combat_kill, _}, 300
      assert run_state(zone).room.kills == 0 and count_of(zone, 2700) == 0

      assert {:ok, :damaged, _} = damage(zone, guid, second, 1)
      assert_receive {:event, :combat_kill, %{creature_id: 62_266, participant_character_ids: credited}}, 3_000
      assert Enum.sort(credited) == ids
      assert eventually(fn -> count_of(zone, 2700) == 1 end, 3_000), "it counts as a kick"
      assert run_state(zone).room.kills == 1, "once"
      refute_receive {:event, :combat_kill, _}, 300
    end

    test "H.M.S. Phineas: a marauder of a wave still alive 25 s after the wave arrived loses Accelerated Eradication" do
      zone = dungeon_zone(["hms_phineas", "petting_zoo", "squirgnasium"])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      refute lost?(zone, 2952)
      timer(zone, {:wave, 0, 0})
      centre = {-28_987.19, -895.82, -6_882.52}
      assert eventually(fn -> creatures_of(zone, @marauder, centre, 60.0) != [] end, 3_000), "the first wave of marauders"
      assert_action(zone, {:timer, {:lifetime, 0, 2952, 0}, 25_000})
      timer(zone, {:lifetime, 0, 2952, 0})
      assert eventually(fn -> lost?(zone, 2952) end, 3_000)
    end

    test "Squirgnasium: timed waves; a wave still up when the next arrives loses Clean Sweep" do
      zone = dungeon_zone(["squirgnasium", "petting_zoo", "hms_phineas"])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      room(zone, 0)
      timer(zone, {:wave, 0, 0})
      assert eventually(fn -> creatures_of(zone, 61_992, {-28_750.04, -22.31, -2_925.22}, 60.0) != [] end, 3_000), "zombies"
      refute lost?(zone, 2951)
      timer(zone, {:wave, 0, 1})
      assert eventually(fn -> lost?(zone, 2951) end, 3_000), "wave 1 was still up"
      for _ <- 1..3, do: signal(zone, "mechanic", %{"event" => "squirg_onslaught", "boss" => "x"})
      assert eventually(fn -> status_of(zone, 3198) == :succeeded end, 2_000), "Squirg Defuser"
      refute lost?(zone, 3199)
      dungeon(zone, :on_creature_spell, [%{guid: 1}, 72_114, [player_guid()]])
      assert eventually(fn -> lost?(zone, 3199) end, 2_000), "Twinkle Toes: a Squirg Burst hit a player"
    end

    test "the whole run: six rooms, the end completes the event, an exit portal stands by the last room, the medal carries the points" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone(["hms_phineas", "destruct_o_derby", "petting_zoo"])
      _player = join(zone, position: {0.0, 0.0, 0.0})

      room(zone, 0)
      for _ <- 1..100, do: creature_died(zone, @marauder)
      assert eventually(fn -> status_of(zone, 2677) == :succeeded end, 3_000)

      room(zone, 1)
      signal(zone, "boss_down", %{"boss" => "slimy_feast"})
      assert eventually(fn -> status_of(zone, 2671) == :succeeded end, 3_000)

      room(zone, 2)
      timer(zone, {:wave, 2, 0})
      timer(zone, {:room_fail, 2})
      assert eventually(fn -> length(run_state(zone).results) == 3 end, 3_000)

      room(zone, 3)
      signal(zone, "boss_down", %{"boss" => "bev_o_rage"})
      assert eventually(fn -> status_of(zone, 2680) == :succeeded end, 3_000)

      room(zone, 4)
      timer(zone, {:room_time, 4})
      assert eventually(fn -> status_of(zone, 2672) == :succeeded end, 3_000)

      assert public_events(zone)[594].status == :active
      room(zone, 5)
      assert run_state(zone).complete == false
      signal(zone, "boss_down", %{"boss" => "hut_hut"})
      assert eventually(fn -> public_events(zone)[594].status == :success end, 5_000), "the event did not complete"
      assert status_of(zone, 2675) == :succeeded
      assert run_state(zone).complete
      assert Enum.any?(actions(zone), &match?({_, {:spawn, 67_513, {_, _, _}, opts}} when is_list(opts), &1)), "the exit portal"

      assert_receive {:event, :instance_completed, %{medal: medal, medal_points: points, deaths: 0, outcome: "success"}}, 5_000
      assert points >= 1000 + 1500 + 1000 + 1500 + 1500 and medal in 0..3
      assert points == points(zone)
    end
  end
end
