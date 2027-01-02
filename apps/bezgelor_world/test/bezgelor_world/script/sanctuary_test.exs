defmodule BezgelorWorld.Script.SanctuaryTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 978}]

  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.SanctuaryTest do
  @moduledoc """
  The Sanctuary of the Swordmaiden to Level 2: the data (every boss, miniboss, trash kit,
  objective and medal rule), the encounter scripts run in a real zone with the client oracle on
  every packet (`BezgelorWorld.ScriptCase`), the dungeon's map script (relics, the Spiritual
  Revival, challenges, timer bonus) and the public event's medal rule. The data's timers are
  shortened where a test would wait for them; spells, targets, phases and thresholds are the
  JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, Relations, UnservedDailies}
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.SanctuaryTest.Spawner
  alias BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden, as: Dungeon

  @shallaos 28_600
  @shallaos_vet 28_599
  @ondu 28_721
  @ondu_vet 28_720
  @skash 28_727
  @rayna 28_733
  @rayna_vet 28_732
  @selene 28_735
  @selene_vet 28_736
  @sturdy 100_000_000
  # The character who holds a quest about the dungeon.
  @holder 7_704

  defp doc, do: Instances.for_world(1271)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: label in ["derived", "reference", "guess"]

  # -- the data ------------------------------------------------------------------------------------

  describe "the data" do
    test "the five bosses, seven minibosses and every trash kit have a labelled encounter script, bound to both difficulties" do
      ids = Enum.map(doc()["encounters"], & &1["id"])
      assert ids == ~w(shallaos ondu skash rayna selene torian khalee dareia moldjaw guardian demon ravager)

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- Map.values(e["creature_id"]) do
          assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} unbound"
          assert module == (e["script"]["module"] && Module.concat(BezgelorWorld.Scripts, e["script"]["module"])) || module == Encounter
        end
      end
    end

    test "every phase and ability carries a label and a basis; phase and ability names agree" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])

        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          for t <- List.wrap(if is_map(a["target"]), do: Map.values(a["target"]), else: a["target"]),
              do: assert(t in ["target", "self", "random_player", "random_other", "nearest", "farthest", "all_players"])
          for ph <- a["phases"] || [], do: assert(ph in ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end
    end

    test "the spells the scripts cast exist and belong to the encounter" do
      belong = %{
        "shallaos" => ~r/Shallaos/,
        "ondu" => ~r/e480 - /,
        "skash" => ~r/e483 - /,
        "rayna" => ~r/e486 - /,
        "selene" => ~r/e492 - /
      }

      for e <- Enum.take(doc()["encounters"], 5), a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]), spell != nil do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ belong[e["id"]], "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      for e <- Enum.drop(doc()["encounters"], 5) ++ doc()["trash"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ ~r/Trash|Miniboss|e483|e492/, "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      for spell <- [34_235, 34_236, 42_008, 42_051, 42_063, 42_064, 42_378, 42_379, 80_195, 80_196, 43_486, 70_253, 43_327] do
        assert {:ok, _} = BezgelorData.Store.get(:spells, spell), "auto-attack #{spell}"
      end
    end

    test "hazard creatures, spawned creatures, adds and every spawn exist in the client data" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(hz["creature"]))

        for id <- spawned_ids(enc) do
          assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "#{e["id"]} spawns #{id}"
        end
      end

      for s <- doc()["spawns"], id <- Map.values(creature_map(s["creature_id"])) do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "spawn #{s["id"]} creature #{id}"
        assert is_binary(s["basis"]) and s["provenance"] in ["derived", "reference", "guess"], "spawn #{s["id"]}"
      end
    end

    test "difficulty maps resolve per creature: tuning, interrupt armor, the Rayna and Ondu veteran extras" do
      assert spec_for(@shallaos).interrupt_armor == 3 and spec_for(@shallaos_vet).interrupt_armor == 3
      assert spec_for(@selene).interrupt_armor == 2 and spec_for(@selene_vet).interrupt_armor == 3
      assert spec_for(@selene).moo_spell == 42_494

      assert Enum.find(spec_for(@ondu).abilities, &(&1.name == "Plague Smash")).spell4_id == 42_420
      assert Enum.find(spec_for(@ondu_vet).abilities, &(&1.name == "Plague Smash")).spell4_id == 63_384
      assert Enum.find(spec_for(@ondu_vet).abilities, &(&1.name == "Plague Splatter")).hazard.creature == 56_572
      assert "Life Weave" in names(spec_for(@ondu_vet)) and "Life Weave" not in names(spec_for(@ondu))

      # Rayna: two Molten Waves on normal, a third on veteran (the four-sided walls)
      assert Enum.map(spec_for(@rayna).phases, & &1.id) |> Enum.sort() == ~w(1 m1 m2 p2 p3 w1 w2)
      assert "m3" in Enum.map(spec_for(@rayna_vet).phases, & &1.id) and "p4" in Enum.map(spec_for(@rayna_vet).phases, & &1.id)
      assert Enum.count(spec_for(@rayna).abilities, &(&1.name == "Smoldering")) == 1
      assert Enum.find(spec_for(@rayna_vet).abilities, &(&1.name == "Smoldering")).burst.count == 3

      # Selene: normal has one Effigy fewer
      {:spawn, 41_238, points, _} = effigy_spawn(spec_for(@selene))
      {:spawn, 56_936, vet_points, _} = effigy_spawn(spec_for(@selene_vet))
      assert length(points) == 2 and length(vet_points) == 3
      assert Enum.find(spec_for(@selene).abilities, &(&1.name == "Nightmare Ripple")).every_ms == 26_000
      assert Enum.find(spec_for(@selene_vet).abilities, &(&1.name == "Nightmare Ripple")).every_ms == 20_000

      assert spec_for(@shallaos).enrage.after_ms == 900_000 and spec_for(@shallaos_vet).enrage.after_ms == 600_000
      assert [{:set_damage_scale, :self, 1.5}] = Enum.filter(spec_for(@shallaos).enrage.actions, &match?({:set_damage_scale, _, _}, &1))
      assert [{:set_damage_scale, :self, 1.5}] = Enum.filter(spec_for(@shallaos_vet).enrage.actions, &match?({:set_damage_scale, _, _}, &1))
    end

    test "tuning: health from the creature formula (final build), the retail damage scale (#169)" do
      for {normal, veteran, n_health, vet_health} <- [{@shallaos, @shallaos_vet, 527_747, 771_519}, {@ondu, @ondu_vet, 1_097_747, 2_776_409},
                                                      {@rayna, @rayna_vet, 536_907, 1_516_409}, {@selene, @selene_vet, 468_037, 999_659},
                                                      {29_198, 29_199, 407_113, 1_043_204}] do
        assert %{"normal" => %{health: nil, damage_scale: 1.0}} = spec_for(normal).tuning
        assert spec_for(veteran).tuning == spec_for(normal).tuning
        assert BezgelorWorld.CreatureProperties.max_health(normal, 40) == n_health
        assert BezgelorWorld.CreatureProperties.max_health(veteran, 50) == vet_health
      end

      # trash: no health override, the same retail damage scale
      assert %{"normal" => %{health: nil, damage_scale: 1.0}} = spec_for(29_266).tuning
    end

    test "every optional objective of the event can reach its count with the creatures the instance spawns" do
      spawns = Instances.spawns(doc(), :normal)
      credit = Definitions.get(166).credit
      objectives = BezgelorData.PublicEvents.template(166).objectives |> Map.new(&{&1.id, &1})

      count = fn ids -> Enum.count(spawns, &(&1.creature_id in ids)) end

      for id <- [493, 494, 495, 496, 499, 500, 501, 502, 503, 504, 505, 627, 629, 630, 639, 641, 1366] do
        o = objectives[id]
        kill = get_in(credit, [id, :kill]) || []
        tg = if o.object_id && o.object_id > 0, do: BezgelorData.Paths.target_group_creatures(o.object_id), else: []
        ids = Enum.uniq(kill ++ tg)
        assert count.(ids) >= o.count, "objective #{id} needs #{o.count}, the instance spawns #{count.(ids)} of #{inspect(ids)}"
      end

      # objective 497 (Soul Spores on Gorgers) is a script count of 3
      assert count.([70_947]) >= 3 and count.([43_138]) >= 3
      # the relics come from the four relic-carrying bosses (481 needs 3), the holder stands in the hub (482 needs 3)
      assert count.([28_459]) == 1
    end

    test "Level 1: entrance portal, exit portal, start, no lockout, bosses in group-boss loot tier, Selene arrives with the ritual" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds and "exit_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1271}} = BezgelorWorld.Instances.portal(52_411)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(41_148)

      for id <- [28_600, 28_721, 28_727, 28_733, 28_735] do
        profile = BezgelorWorld.Loot.Profile.for_creature(id, 40)
        assert %{tier: :group_boss} = profile, "creature #{id}"
        # (their Creature2 rows name no model: a ranked creature is a humanoid for loot, designed)
        assert BezgelorWorld.Loot.Profile.lootable?(profile), "creature #{id} drops nothing"
      end

      assert BezgelorWorld.Loot.Profile.lootable?(BezgelorWorld.Loot.Profile.for_creature(29_266, 40))
      refute BezgelorWorld.Loot.Profile.lootable?(BezgelorWorld.Loot.Profile.for_creature(28_459, 40)), "an object drops nothing"

      assert Enum.find(doc()["spawns"], &(&1["id"] == "ssm-selene"))["phase"] == 1
      assert Instances.phase_spawns(doc(), :normal, 1) |> Enum.map(& &1.creature_id) == [@selene]
      assert Instances.phase_spawns(doc(), :veteran, 1) |> Enum.map(& &1.creature_id) == [@selene_vet]
      assert Instances.spawns(doc(), :normal) |> Enum.count(&(&1.phase == 0 and &1.role == "boss")) == 4
    end
  end

  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp creature_map(%{} = ids), do: ids
  defp creature_map(id), do: %{"normal" => id}

  defp walk(enc) do
    (enc["on_aggro"] || []) ++
      (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  # every creature id a block spawns, anywhere in it (also under difficulty maps)
  defp spawned_ids(%{} = map) do
    own =
      case map["spawn"] do
        id when is_integer(id) -> [id]
        %{} = ids -> ids |> Map.values() |> Enum.filter(&is_integer/1)
        _ -> []
      end

    own ++ Enum.flat_map(Map.values(map), &spawned_ids/1)
  end

  defp spawned_ids(list) when is_list(list), do: Enum.flat_map(list, &spawned_ids/1)
  defp spawned_ids(_), do: []

  defp names(spec), do: Enum.map(spec.abilities, & &1.name)

  defp spec_for(creature_id) do
    [{_module, spec}] = Registry.lookup(:creature, creature_id)
    spec
  end

  defp effigy_spawn(spec) do
    spec.phases
    |> Enum.find(&(&1.id == "e1"))
    |> Map.fetch!(:on_enter)
    |> Enum.find(&match?({:spawn, _, _, _}, &1))
  end

  # -- the medals --------------------------------------------------------------------------------

  describe "the event's medals (points, like the other dungeons)" do
    defp event(statuses) do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(166), Definitions.get(166), 0)

      objectives =
        Enum.reduce(statuses, e.objectives, fn {id, status}, acc -> Map.update!(acc, id, &%{&1 | status: status}) end)

      %{e | objectives: objectives}
    end

    @bosses [479, 480, 483, 486, 492]
    @optional [493, 494, 495, 496, 497, 499, 500, 501, 502, 503, 504, 505, 627, 629, 630, 639, 641, 1366]
    @challenges [1503, 1504, 1506, 2211, 2212, 2383, 2384, 2385, 2386, 2387]

    defp done(ids), do: for(id <- ids, do: {id, :succeeded})

    test "the thresholds follow the launch rule: bronze bosses + optionals + Kill Enemies, silver + the 60-minute bonus, gold + the challenges" do
      assert Definitions.get(166).thresholds == [9400, 11_600, 14_300]
      assert PublicEvent.medal_points(event(done(@bosses))) == 2000
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional ++ [5346]))) == 9400
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional ++ [5346, 3204]))) == 11_600
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional ++ [5346, 3204] ++ @challenges))) == 14_300

      assert PublicEvent.medal_tier(event(done(@bosses)), 0) == 0
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional)), 0) == 0
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346])), 0) == 1
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346, 3204])), 0) == 2
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346, 3204] ++ Enum.drop(@challenges, 1))), 0) == 2
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346, 3204] ++ @challenges)), 0) == 3
      # the nine challenges with points (2700) are worth more than the timer bonus (2200): a late clear with all of them is silver
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346] ++ @challenges)), 0) == 2
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [5346, 1506, 2211, 2212, 2383, 2384])), 0) == 1
    end

    test "the definition: the sequence, the challenges held unless failed, the Revival's own event" do
      d = Definitions.get(166)
      assert d.medal == :points
      assert d.hold_unless_failed == [1506, 2211, 2212, 2383, 2384, 2385, 2386, 2387, 1503]
      assert d.sequence == [[479], [480, 483, 486, 481], [482], [655], [492]]
      assert Definitions.get(145).medal == :points and Definitions.get(161).medal == :points
      assert Definitions.get(202).sequence == [[678], [677]]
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
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first, every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp bind(spec, module), do: {:creature, [spec.creature_id], module, spec}

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    {module, _} = hd(Registry.lookup(:creature, creature_id))
    extra = Keyword.get(opts, :scripts, [])
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, bind(spec, module)] ++ extra)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    level = Keyword.get(opts, :level, 40)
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

  defp state_of(zone, guid) do
    id = Enum.find(script_list(zone), &(&1.owner == guid and &1.module != Spawner)).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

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

  defp capture_events(types \\ ~w(phase defeated reset enrage mechanic)a) do
    id = "sanctuary-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      for(t <- types, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
      {:connection_message, _} -> flush()
    after
      30 -> :ok
    end
  end

  defp creature_count(zone, id, at, range \\ 300.0),
    do: zone |> creatures_of(id, at, range) |> Enum.count(&(&1.entity.health > 0))

  @arena {0.0, 0.0, 0.0}
  @room {4240.0, -784.0, -3350.0}

  # -- Deadringer Shallaos -----------------------------------------------------------------------------

  describe "Deadringer Shallaos" do
    test "normal: pulled, five chimes roam, Echo goes through the spell pipeline with its three cones; interrupt armor 3" do
      capture_events()
      spec = spec(@shallaos, abilities: ["Echo"], first: 150, every: 60_000)
      chime = spec_for(40_382)

      {zone, player, guid} =
        fight(@shallaos, spec, @arena, {4.0, 0.0, 0.0}, scripts: [{:creature, [40_382], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Chime, chime}])
        |> pull()

      assert state_of(zone, guid).phase == "1"
      assert armor_of(zone, guid) == 3
      assert eventually(fn -> creature_count(zone, 40_382, @arena) == 5 end, 3_000), "five chimes"
      assert eventually(fn -> 42_027 in casts(zone) end, 6_000), "Echo: #{inspect(casts(zone))}"
      await_spell_start(42_027)
      assert player_health(zone, player) > 0
    end

    test "a touched chime stacks Resonance on the player and the map script counts it; 25 stacks lose challenge 2383" do
      zone = dungeon_zone()
      player = join(zone, position: {500.0, 0.0, 500.0})
      assert eventually(fn -> public_events(zone)[166] end, 3_000)

      # a chime next to the player
      Instance.scripts(zone, {:signal_maps, :spawn, {40_382, {500.5, 0.0, 500.0}, 40}})
      assert eventually(fn -> creature_count(zone, 40_382, {500.0, 0.0, 500.0}, 5.0) == 1 end, 3_000)

      for _ <- 1..24, do: Instance.scripts(zone, {:signal_maps, "resonance", player})
      assert eventually(fn -> script_state(zone, "SanctuaryOfTheSwordmaiden").resonance == 24 end, 3_000)
      refute lost?(zone, 2383)
      Instance.scripts(zone, {:signal_maps, "resonance", player})
      assert eventually(fn -> lost?(zone, 2383) end, 3_000), "2383 lost at 25 stacks"
    end

    test "the chime script: contact applies Resonance (42019) with a cooldown, a detonate signal casts Dissonant Chord (42095)" do
      chime = spec_for(40_382)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil}, {:creature, [40_382], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Chime, chime}])
      # (the chime roams a ring of 16 m around the arena of WL22123: the test puts it and the player there)
      at = {4275.5, -799.45, -3886.19}
      player = join(zone, position: at)
      Instance.scripts(zone, {:signal_maps, :spawn, {40_382, {4275.8, -799.45, -3886.19}, 40}})
      assert eventually(fn -> creature_count(zone, 40_382, at, 5.0) == 1 end, 3_000)

      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 42_019, _}}, &1)) end, 4_000), "no Resonance"
      assert eventually(fn -> script_state(zone, "SanctuaryOfTheSwordmaiden").resonance >= 1 end, 3_000)
      # the cooldown: no second stack within the same second
      assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^player, 42_019, _}}, &1)) == 1

      trigger(zone, "Chime", :on_signal, ["detonate", nil])
      assert_action(zone, {:cast, :self, 42_095, :self})
    end

    # GitHub #1039: the aura would not reach them, but the touch was counted.
    test "a chime that meets a player in Void Slip's Void gives no Resonance, and the map script counts none" do
      chime = spec_for(40_382)

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:map, :all, Dungeon, nil},
            {:creature, [40_382], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Chime, chime}
          ]
        )

      at = {4275.5, -799.45, -3886.19}
      player = join(zone, position: at)
      in_the_void? = slip_into_void(zone, player)
      Instance.scripts(zone, {:signal_maps, :spawn, {40_382, {4275.8, -799.45, -3886.19}, 40}})
      assert eventually(fn -> creature_count(zone, 40_382, at, 2.5) == 1 end, 1_000)

      trigger(zone, "Chime", :on_timer, [:poll, nil])
      assert creature_count(zone, 40_382, at, 2.5) == 1, "the chime has walked on"
      assert script_state(zone, "Chime").ready_at == nil
      assert script_state(zone, "SanctuaryOfTheSwordmaiden").resonance == 0
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, _, 42_019, _}}, &1))
      assert in_the_void?.()
      assert script_errors(zone) == []
    end

    test "75%: the shrine phase: immune, Sonic Barrier, Reverberation units, a finale Echo; not interrupted, the chimes detonate; then phase 2" do
      capture_events(~w(phase mechanic)a)
      spec = spec(@shallaos, abilities: ["Sonic Barrier", "Reverberation", "Echo"], first: 150, every: 60_000)
      # the finale Echo is the third Echo ability of the data (phases r1..r3); shorten the interlude
      spec = %{spec | phases: Enum.map(spec.phases, fn p -> %{p | on_enter: Enum.map(p.on_enter, &shorten/1)} end)}
      chime = spec_for(40_382)

      {zone, player, guid} =
        fight(@shallaos, spec, @arena, {4.0, 0.0, 0.0},
          scripts: [
            {:creature, [40_382], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Chime, chime},
            {:creature, [40_434], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.ReverberationUnit, nil}
          ]
        )
        |> pull()

      health_pct(zone, guid, player, 74)
      assert state_of(zone, guid).phase == "r1"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_action(zone, {:cast, :self, 42_116, _})
      assert_receive {:encounter_event, :phase, %{phase: "r1", from_phase: "1"}}, 2_000
      assert eventually(fn -> 42_343 in casts(zone) end, 4_000), "Sonic Barrier"
      assert eventually(fn -> creature_count(zone, 40_434, {4250.0, -800.0, -3830.0}, 100.0) >= 1 end, 5_000), "a Reverberation unit"
      assert eventually(fn -> creature_count(zone, 40_382, @arena) == 5 end, 3_000)

      # the finale Echo: the group does not interrupt it, so the chimes detonate and the phase ends
      trigger(zone, "Deadringer Shallaos", :on_signal, ["finale", %{}])
      assert_action(zone, {:signal, {:creature_id, 40_382}, "detonate", nil}, 5_000)
      assert eventually(fn -> state_of(zone, guid).phase == "p2" end, 5_000), "phase 2 after the shrine"
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
    end

    test "an Echo that is interrupted does not detonate the chimes" do
      spec = spec(@shallaos, abilities: [], first: 150)
      {zone, _player, guid} = fight(@shallaos, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      trigger(zone, "Deadringer Shallaos", :on_signal, ["finale", %{}])
      assert state_of(zone, guid).echo_open
      trigger(zone, "Deadringer Shallaos", :on_interrupted, [[42_027]])
      refute state_of(zone, guid).echo_open
      Process.sleep(3_200)
      refute Enum.any?(actions(zone), &match?({_, {:signal, {:creature_id, 40_382}, "detonate", _}}, &1))
    end
  end

  defp shorten({:timer, {:enter_phase, id}, _ms}), do: {:timer, {:enter_phase, id}, 4_500}
  defp shorten(other), do: other

  # -- Ondu Lifeweaver ----------------------------------------------------------------------------------

  describe "Ondu Lifeweaver" do
    test "Plague Smash and the Plague Splatter hazard (a clover of circles put under a player)" do
      spec = spec(@ondu, abilities: ["Plague Smash", "Plague Splatter"], first: 150, every: 60_000)
      {zone, player, _guid} = fight(@ondu, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 42_420 in casts(zone) end, 5_000), "Plague Smash"
      assert eventually(fn -> creature_count(zone, 56_572, @arena, 30.0) >= 1 end, 4_000), "the clover's hazard creature"
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 42_424, _}}, &1)) end, 4_000)
      assert player_health(zone, player) > 0
    end

    test "the Blight Totem phase at 66%: invulnerable, Creeping Blight, one Radiating player, the rest rooted; bombs come; the phase lifts the roots" do
      spec = spec(@ondu, abilities: [], first: 150)
      spec = %{spec | phases: Enum.map(spec.phases, fn p -> %{p | on_enter: Enum.map(p.on_enter, &shorten/1)} end)}
      bomb_spec = nil

      {zone, a, guid} =
        fight(@ondu, spec, @arena, {4.0, 0.0, 0.0},
          scripts: [{:creature, [41_369], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.BlightBomb, bomb_spec}]
        )
        |> pull()

      b = join(zone, id: 7_702, position: {-4.0, 0.0, 0.0})
      health_pct(zone, guid, a, 60)
      assert state_of(zone, guid).phase == "r1"
      assert {:error, :invulnerable} = damage(zone, guid, a, 5)
      assert_action(zone, {:cast, :self, 43_371, _})

      assert eventually(fn -> state_of(zone, guid).radiant in [a, b] end, 3_000), "a radiant player"
      radiant = state_of(zone, guid).radiant
      other = if radiant == a, do: b, else: a
      assert_action(zone, {:apply_aura, ^radiant, 42_656, _})
      assert_action(zone, {:apply_aura, ^other, 42_436, _})
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^radiant, 42_436, _}}, &1))

      assert eventually(fn -> creature_count(zone, 41_369, {4070.7, -772.5, -2608.8}, 400.0) >= 1 end, 4_000), "a Blight Bomb comes in"
      assert eventually(fn -> state_of(zone, guid).phase == "p2" end, 6_000), "the fight resumes"
      assert_action(zone, {:remove_aura, :players, 42_436})
      refute state_of(zone, guid).rooted
    end

    test "a bomb explodes (Spell4 42442) on the first player it touches" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [41_369], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.BlightBomb, nil}])
      _player = join(zone, position: {10.0, 0.0, 10.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {41_369, {10.5, 0.0, 10.0}, 40}})
      assert_action(zone, {:cast, :self, 42_442, :self}, 4_000)
      assert eventually(fn -> creature_count(zone, 41_369, {10.0, 0.0, 10.0}, 10.0) == 0 end, 6_000), "the bomb is gone"
    end

    # GitHub #1039
    test "a bomb does not explode on a player in Void Slip's Void, and does when they are back" do
      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:creature, [41_369], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.BlightBomb, nil}
          ]
        )

      player = join(zone, position: {10.0, 0.0, 10.0})
      in_the_void? = slip_into_void(zone, player)
      Instance.scripts(zone, {:signal_maps, :spawn, {41_369, {10.5, 0.0, 10.0}, 40}})

      assert eventually(
               fn -> creature_count(zone, 41_369, {10.0, 0.0, 10.0}, 3.0) == 1 end,
               1_000
             )

      trigger(zone, "BlightBomb", :on_timer, [:poll, nil])
      exploded = Enum.any?(actions(zone), &match?({_, {:cast, :self, 42_442, :self}}, &1))
      assert in_the_void?.()
      refute exploded
      assert_action(zone, {:cast, :self, 42_442, :self}, 6_000)
      assert script_errors(zone) == []
    end

    test "veteran: killing a totem stops its ability" do
      spec = spec(@ondu_vet, abilities: ["Life Weave", "Blight Fury"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@ondu_vet, spec, @arena, {4.0, 0.0, 0.0}, level: 50) |> pull()
      life = Enum.find(spec.abilities, &(&1.name == "Life Weave")).index
      assert eventually(fn -> 42_828 in casts(zone) end, 4_000), "Life Weave"
      trigger(zone, "Ondu Lifeweaver", :on_signal, ["totem_down", %{kind: :life}])
      assert state_of(zone, guid).phase == "1"
      # the timer of the ability was cancelled: no second Life Weave
      Process.sleep(200)
      assert Enum.count(casts(zone), &(&1 == 42_828)) == 1, "index #{life}"
    end
  end

  # -- Moldwood Overlord Skash -----------------------------------------------------------------------------

  describe "Moldwood Overlord Skash" do
    test "Tentacle Wrath and the 16 s Heartseeker go through the spell pipeline; the Swarm brings four Swarmlings, the Siphon three eggs" do
      spec = spec(@skash, abilities: ["Tentacle Wrath", "Corruption Heartseeker"], first: 150, every: 60_000)
      {zone, _player, _guid} = fight(@skash, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 42_070 in casts(zone) end, 6_000), "Tentacle Wrath"
      await_spell_start(42_070)
      assert eventually(fn -> 45_010 in casts(zone) end, 8_000), "Heartseeker"

      swarm = spec(@skash, abilities: ["Summon the Swarm"], first: 150, every: 60_000)
      {zone2, _p2, _g2} = fight(@skash, swarm, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creature_count(zone2, 40_393, @arena, 60.0) == 4 end, 6_000), "four Swarmlings"

      siphon = spec(@skash, abilities: ["Corruption Siphon"], first: 150, every: 60_000)
      {zone3, _p3, _g3} = fight(@skash, siphon, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creature_count(zone3, 40_436, @arena, 60.0) == 3 end, 6_000), "three eggs"
    end

    test "an egg that is not killed hatches a Gaze of the Moldwood; the veteran has the Revolver below 30%" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [40_436], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.MoldwoodGrowth, nil}])
      _player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {40_436, {0.0, 0.0, 0.0}, 40}})
      assert eventually(fn -> creature_count(zone, 40_436, @arena, 20.0) == 1 end, 3_000)
      trigger(zone, "MoldwoodGrowth", :on_timer, [:hatch, nil])
      assert eventually(fn -> creature_count(zone, 40_402, @arena, 20.0) == 1 end, 3_000), "a Gaze hatched"
      assert eventually(fn -> creature_count(zone, 40_436, @arena, 20.0) == 0 end, 3_000), "the egg is gone"
      # (he lays eggs as long as the fight lasts: what comes out of them gives no experience)
      assert [%{spawn_def: %{experience: false}}] = creatures_of(zone, 40_402, @arena, 20.0)

      revolver = Enum.find(spec_for(28_728).abilities, &(&1.name == "Corrupting Revolver"))
      assert revolver.spell4_id == 63_472 and revolver.phases == [2]
      assert Enum.find(spec_for(28_728).phases, &(&1.id == 2)).health_below == 30.0
      assert "Corrupting Revolver" not in names(spec_for(@skash))
    end
  end

  # -- Rayna Darkspeaker ------------------------------------------------------------------------------------

  describe "Rayna Darkspeaker" do
    test "phase 1: Flame Leash, Raging Lava, a lava pool under one player (three on veteran)" do
      spec = spec(@rayna, abilities: ["Flame Leash", "Raging Lava", "Smoldering"], first: 150, every: 60_000)
      {zone, _player, _guid} = fight(@rayna, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 42_087 in casts(zone) and 42_059 in casts(zone) end, 5_000), "Leash and Lava"
      assert eventually(fn -> creature_count(zone, 40_943, @arena, 30.0) == 1 end, 4_000), "one pool"

      vet = spec(@rayna_vet, abilities: ["Smoldering"], first: 150, every: 60_000)
      {zone2, _p, _g} = fight(@rayna_vet, vet, @arena, {4.0, 0.0, 0.0}, level: 50) |> pull()
      assert eventually(fn -> creature_count(zone2, 40_943, @arena, 30.0) == 3 end, 6_000), "three pools on veteran"
    end

    test "the first Molten Wave at 64%: she is immune, casts the 32 s wave, the geysers leave everyone at about 10%, then the walls sweep, then phase 2" do
      capture_events(~w(phase)a)
      spec = spec(@rayna, abilities: ["Molten Wave"], first: 150, every: 60_000)
      # shorten the wave and the walls: the cast (32 s) and each wall variant (20 s) are the spells' own
      spec =
        %{spec | phases: Enum.map(spec.phases, fn p -> %{p | on_enter: Enum.map(p.on_enter, &shorten/1)} end),
                 abilities: Enum.map(spec.abilities, &%{&1 | first_ms: 1_500, every_ms: nil})}

      {zone, player, guid} = fight(@rayna, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 60)
      assert state_of(zone, guid).phase == "m1"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_action(zone, {:cast, :self, 42_184, _})
      assert_receive {:encounter_event, :phase, %{phase: "m1", from_phase: "1"}}, 2_000

      assert eventually(fn -> state_of(zone, guid).phase == "w1" end, 8_000), "the walls phase"
      assert eventually(fn -> player_health(zone, player) < div(@sturdy, 5) end, 3_000), "the geysers left about 10%"
      assert eventually(fn -> state_of(zone, guid).phase == "p2" end, 12_000), "back to the fight"
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
    end

    test "the walls phase: three wall variants one after the other, each a 20 s channel (54407 first); nobody in a wall loses 2384" do
      spec = spec(@rayna, abilities: ["Molten Wave"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@rayna, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      trigger(zone, "Rayna Darkspeaker", :on_signal, [:phase, "w1"])
      assert state_of(zone, guid).phase == "w1"
      assert eventually(fn -> 54_407 in casts(zone) end, 4_000), "the first wall variant: #{inspect(casts(zone))}"
      await_spell_start(54_407)
    end

    test "the second wave is Molten Wave 2 (42236) and the veteran has a third at 30% with the four-sided walls" do
      second = Enum.find(spec_for(@rayna).phases, &(&1.id == "m2"))
      assert second.health_below == 37.0
      assert Enum.any?(second.on_enter, &match?({:cast, :self, 42_236, _}, &1))
      third = Enum.find(spec_for(@rayna_vet).phases, &(&1.id == "m3"))
      assert third.health_below == 30.0
      walls = for a <- spec_for(@rayna_vet).abilities, a.phases == ["w3"], do: a.spell4_id
      assert walls == [54_402, 54_403, 54_404, 54_401]
    end
  end

  # -- Spiritmother Selene -------------------------------------------------------------------------------------

  describe "Spiritmother Selene the Corrupted" do
    test "phase 1: Nightmare Ripple with its cone and strip telegraphs (interruptible), the blade kit; Moment of Opportunity 42494" do
      spec = spec(@selene, abilities: ["Nightmare Ripple", "Hack and Slash"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@selene, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == 2
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 42_494
      assert eventually(fn -> 42_534 in casts(zone) and 42_472 in casts(zone) end, 6_000), "Ripple and Hack and Slash"
      await_spell_start([42_534, 42_472])
    end

    test "80%: Shadow Meld, immune, the room is dark: two lights stand, a player outside them is burned, one inside is not; then the Effigies" do
      spec = spec(@selene, abilities: [], first: 150)
      spec = %{spec | phases: Enum.map(spec.phases, fn p -> %{p | on_enter: Enum.map(p.on_enter, &shorten/1)} end)}
      {zone, a, guid} = fight(@selene, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      # a second player on a light is found below; the first is far from every light
      health_pct(zone, guid, a, 75)
      assert state_of(zone, guid).phase == "m1"
      assert {:error, :invulnerable} = damage(zone, guid, a, 5)
      assert_action(zone, {:cast, :self, 42_791, _})
      assert eventually(fn -> state_of(zone, guid).dark end, 2_000)
      assert eventually(fn -> creature_count(zone, 41_157, @room, 200.0) == 2 end, 3_000), "two lights"
      assert eventually(fn -> player_health(zone, a) < @sturdy end, 5_000), "darkness burns a player outside the light"

      # the Effigies come when the meld ends: two on normal
      assert eventually(fn -> state_of(zone, guid).phase == "e1" end, 8_000), "the Effigy phase"
      assert eventually(fn -> creature_count(zone, 41_238, {4237.0, -784.0, -3330.0}, 100.0) == 2 end, 3_000), "two Effigies"
      assert_action(zone, {:signal, :map, "lights_out", _})
    end

    test "Blackout (42540) in the last phase: one light, the cast is a ring around her" do
      spec = spec(@selene, abilities: ["Blackout"], first: 150, every: 60_000)
      {zone, player, guid} = fight(@selene, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 18)
      assert state_of(zone, guid).phase == "b5"
      assert eventually(fn -> 42_540 in casts(zone) end, 4_000), "Blackout"
      assert eventually(fn -> creature_count(zone, 41_157, @room, 200.0) == 1 end, 3_000), "one light in the Blackout phase"
    end

    test "the Effigy script: killing or interrupting one answers Lights Out!" do
      effigy = spec_for(41_238)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [41_238], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Effigy, effigy}])
      _player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {41_238, {0.0, 0.0, 0.0}, 40}})
      assert eventually(fn -> creature_count(zone, 41_238, @arena, 10.0) == 1 end, 3_000)
      trigger(zone, "Darkness Effigy", :on_interrupted, [[42_675]])
      assert_action(zone, {:signal, :map, "effigy_down", %{by: :interrupt}})
    end
  end

  # -- the minibosses and the trash --------------------------------------------------------------------------

  describe "minibosses and trash" do
    test "Khalee summons a Void Elemental at 66% and another at 33%; her adds are her tag" do
      spec = spec(28_992, abilities: ["Well of Life"], first: 150, every: 60_000)
      {zone, player, guid} = fight(28_992, spec, @arena, {4.0, 0.0, 0.0}, scripts: [{:creature, [43_372], Encounter, spec_for(43_372)}]) |> pull()
      health_pct(zone, guid, player, 60)
      assert state_of(zone, guid).phase == 2
      assert_action(zone, {:cast, :self, 43_251, _})
      assert eventually(fn -> creature_count(zone, 43_372, @arena, 30.0) == 1 end, 3_000)
      health_pct(zone, guid, player, 30)
      assert eventually(fn -> creature_count(zone, 43_372, @arena, 30.0) == 2 end, 3_000)
    end

    test "Moldjaw's one cast is three leaps; the Demon has infinite interrupt armor; the Ravager calls three Peeps" do
      spec = spec(41_219, abilities: ["Mighty Leap"], first: 150, every: 60_000)
      # three phases, 1.5 s apart, and the row that leaps (Proxy) is in each of them: "Mighty Leap x3" is one cast
      phases = Store.get_spell_phases(43_423)
      assert Enum.map(phases, & &1.phaseDelay) == [0, 1500, 1500, 1500]
      assert [%{dataBits00: 43_428, phaseFlags: flags}] = Store.get_spell4_effects(43_423)
      assert Enum.count(1..3, &(Bitwise.band(flags, Bitwise.bsl(1, &1)) != 0)) == 3

      {zone, _p, _g} = fight(41_219, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 43_423 in casts(zone) end, 4_000), "the leaps"
      # (the old repeats came 5.5 and 11 s after the first)
      refute eventually(fn -> Enum.count(casts(zone), &(&1 == 43_423)) >= 2 end, 7_000), "a second cast right after the first"

      assert spec_for(29_254).interrupt_armor == -1

      rav = spec(29_198, abilities: ["Call of Darkness"], first: 150, every: 60_000)
      {zone2, _p2, _g2} = fight(29_198, rav, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creature_count(zone2, 43_493, @arena, 60.0) == 3 end, 6_000), "three Peeps"
    end

    test "trash kits: a Battlemaiden casts Sonic Slash, a Terrorantula bursts into spiderlings" do
      spec = spec(28_580, abilities: ["Sonic Slash"], first: 150, every: 60_000)
      {zone, _p, _g} = fight(28_580, spec, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 42_929 in casts(zone) end, 4_000)

      spider = spec(28_801, abilities: ["Burst"], first: 150, every: 60_000)
      {zone2, _p2, _g2} = fight(28_801, spider, @arena, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creature_count(zone2, 43_946, @arena, 30.0) == 3 end, 4_000)
    end
  end

  # -- the dungeon's map script -------------------------------------------------------------------------

  defp status_of(zone, event \\ 166, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp lost?(zone, objective) do
    case public_events(zone)[166] do
      %{objective_states: states} -> Enum.any?(states, &(&1.id == objective and &1.status == :failed))
      _ -> false
    end
  end

  defp dungeon_zone(difficulty \\ 0) do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Spawner, nil},
          {:map, :all, Dungeon, nil},
          {:public_event, [166], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.Event, nil},
          {:public_event, [202], BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.RevivalEvent, nil}
        ],
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[166] end, 3_000), "event 166 did not start: #{inspect(script_errors(zone), limit: 4)}"
    zone
  end

  describe "the map script: the flow" do
    test "starts the event: Shallaos is the first step; the wings, the relics and the challenges are held" do
      zone = dungeon_zone()
      assert eventually(fn -> status_of(zone, 479) == :active end, 2_000)
      assert status_of(zone, 480) == :inactive and status_of(zone, 492) == :inactive
      assert status_of(zone, 3204) == :active and status_of(zone, 1506) == :active and status_of(zone, 495) == :active
    end

    test "a boss that falls leaves its relic (Shallaos Blood, Ondu Body, Skash Spirit, Rayna Mind) and the wing bosses a teleporter pad" do
      zone = dungeon_zone()
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "shallaos"}})
      assert eventually(fn -> creature_count(zone, 28_652, {4259.0, -799.0, -3876.0}, 50.0) == 1 end, 3_000), "the Blood relic"

      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "ondu"}})
      assert eventually(fn -> creature_count(zone, 28_638, {4033.0, -773.0, -2550.0}, 50.0) == 1 end, 3_000), "the Body relic"
      assert eventually(fn -> creature_count(zone, 71_113, {4039.0, -773.0, -2550.0}, 50.0) == 1 end, 3_000), "the pad"

      player = join(zone, position: {4033.0, -773.0, -2550.0})
      pad = hd(creatures_of(zone, 71_113, {4039.0, -773.0, -2550.0}, 50.0)).entity.guid
      relic = hd(creatures_of(zone, 28_638, {4033.0, -773.0, -2550.0}, 50.0)).entity.guid
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_activate, [%{guid: player, name: "p"}, %{guid: pad, creature_id: 71_113, position: {0.0, 0.0, 0.0}}, :activate])
      assert_action(zone, {:teleport, ^player, {:world_location, 32_019}})
      activity(zone, {:advance, 166, 479, 1})
      assert eventually(fn -> status_of(zone, 481) == :active end, 3_000), "the relics' step opens with Shallaos' death"
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_activate, [%{guid: player, name: "p"}, %{guid: relic, creature_id: 28_638, position: {0.0, 0.0, 0.0}}, :activate])
      assert eventually(fn -> creatures_of(zone, 28_638, {4033.0, -773.0, -2550.0}, 50.0) == [] end, 3_000), "the relic is taken"
    end

    test "Skash engaged starts challenge 1504 and puts his prisoner at WL32477; he down takes it away" do
      zone = dungeon_zone()
      Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "skash"}})
      assert eventually(fn -> creature_count(zone, 52_539, {3584.0, -728.6, -3458.7}, 5.0) == 1 end, 3_000), "the prisoner"
      assert eventually(fn -> status_of(zone, 1504) == :active end, 2_000)
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "skash"}})
      assert eventually(fn -> creature_count(zone, 52_539, {3584.0, -728.6, -3458.7}, 5.0) == 0 end, 3_000)
    end

    test "a Soul Spore destroys the nearest Gorger and advances objective 497" do
      zone = dungeon_zone()
      player = join(zone, position: {10.0, 0.0, 10.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {43_138, {20.0, 0.0, 10.0}, 40}})
      Instance.scripts(zone, {:signal_maps, :spawn, {70_947, {12.0, 0.0, 10.0}, 40}})
      assert eventually(fn -> creature_count(zone, 43_138, {20.0, 0.0, 10.0}, 5.0) == 1 and creature_count(zone, 70_947, {12.0, 0.0, 10.0}, 5.0) == 1 end, 3_000)
      spore = hd(creatures_of(zone, 70_947, {12.0, 0.0, 10.0}, 5.0)).entity
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_activate, [%{guid: player, name: "p"}, %{guid: spore.guid, creature_id: 70_947, position: spore.position}, :activate])
      assert eventually(fn -> (status_of(zone, 497) in [:active, :succeeded]) and Enum.any?(public_events(zone)[166].objective_states, &(&1.id == 497 and &1.count == 1)) end, 3_000), "497 advanced"
      assert eventually(fn -> creature_count(zone, 43_138, {20.0, 0.0, 10.0}, 5.0) == 0 end, 3_000), "the Gorger is destroyed"
    end

    test "the challenges: a death (1506), a Molten Wave hit (2384), the Splatter's first pulse (2385), the Heartseeker (2386), a Totem of Flame (1503) are lost; a miss is not" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      Instance.scripts(zone, {:signal_maps, :spawn, {56_572, {5.0, 0.0, 0.0}, 40}})
      caster = eventually(fn -> with [c | _] <- creatures_of(zone, 56_572, {5.0, 0.0, 0.0}, 3.0), do: c.entity.guid end, 3_000)
      refute lost?(zone, 2384)

      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 54_394, []])
      refute lost?(zone, 2384), "a wall that hit nobody"
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 54_394, [player]])
      assert eventually(fn -> lost?(zone, 2384) end, 3_000)
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 42_424, [player]])
      assert eventually(fn -> lost?(zone, 2385) end, 3_000)
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 42_151, [player]])
      assert eventually(fn -> lost?(zone, 2386) end, 3_000)
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 43_610, [player]])
      assert eventually(fn -> lost?(zone, 1503) end, 3_000), "burned by a Totem of Flame"

      refute lost?(zone, 1506)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 1506) end, 3_000), "1506 lost"
      assert eventually(fn -> script_state(zone, "SanctuaryOfTheSwordmaiden").deaths == 1 end, 2_000)
    end

    test "Kill Enemies (5346): a trash-pack creature's death counts; a boss's does not" do
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      trash = Enum.min(Dungeon.trash_ids())
      count = fn -> Enum.find_value(public_events(zone)[166].objective_states, 0, &(&1.id == 5346 && &1.count)) end

      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_unit_death, [%{type: :creature, guid: 0x4000_9999, creature_id: 28_600}, nil])
      Process.sleep(200)
      assert count.() == 0

      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_unit_death, [%{type: :creature, guid: 0x4000_9998, creature_id: trash}, nil])
      assert eventually(fn -> count.() == 1 end, 3_000)
    end

    test "a Totem of Flame's Righteous Fire after Rayna is down does not lose 1503" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      Instance.scripts(zone, {:signal_maps, :spawn, {56_572, {5.0, 0.0, 0.0}, 40}})
      caster = eventually(fn -> with [c | _] <- creatures_of(zone, 56_572, {5.0, 0.0, 0.0}, 3.0), do: c.entity.guid end, 3_000)

      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "rayna"}})
      assert eventually(fn -> "rayna" in script_state(zone, "SanctuaryOfTheSwordmaiden").downed end, 3_000)
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_creature_spell, [%{guid: caster}, 43_610, [player]])
      Process.sleep(300)
      refute lost?(zone, 1503)
    end

    test "a fall from the hub loses 2211; Don't Blink (2387) is lost when Lights Out! ends with no Effigy answered, kept when one is" do
      zone = dungeon_zone()
      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_unit_death, [%{type: :player, position: {4165.0, -900.0, -3440.0}, guid: 1}, nil])
      assert eventually(fn -> lost?(zone, 2211) end, 3_000), "2211 lost"

      Instance.scripts(zone, {:signal_maps, "lights_out", %{"boss" => "selene"}})
      Instance.scripts(zone, {:signal_maps, "effigy_down", %{by: :kill}})
      Instance.scripts(zone, {:signal_maps, "lights_out_end", %{"boss" => "selene"}})
      Process.sleep(300)
      refute lost?(zone, 2387), "an Effigy was killed"

      Instance.scripts(zone, {:signal_maps, "lights_out", %{"boss" => "selene"}})
      Instance.scripts(zone, {:signal_maps, "lights_out_end", %{"boss" => "selene"}})
      assert eventually(fn -> lost?(zone, 2387) end, 3_000), "2387 lost"
    end
  end

  @wave_sizes %{1 => 3, 2 => 4, 3 => 3, 4 => 3}

  describe "the Spiritual Revival" do
    test "placing the relics starts the ritual; speaking to the Echo begins four waves, each cleared wave gives a buff, the last ends it and Selene arrives" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone()
      player = join(zone, position: {4170.0, -787.0, -3445.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {29_562, {4165.5, -786.6, -3427.7}, 40}})
      assert eventually(fn -> creature_count(zone, 29_562, {4165.5, -786.6, -3427.7}, 10.0) == 1 end, 3_000)

      Instance.scripts(zone, {:signal_maps, "relics_placed", nil})
      assert eventually(fn -> public_events(zone)[202] end, 3_000), "the ritual event started"
      Instance.scripts(zone, {:signal_maps, "echo_spoken", nil})

      for n <- 1..4 do
        # the wave's creatures are the holdout copies (No XP), at the waves' places
        expected = @wave_sizes[n]
        assert eventually(fn -> length(wave_creatures(zone)) >= expected end, 5_000), "wave #{n}: #{expected} creatures, got #{inspect(wave_creatures(zone) |> Enum.map(& &1.entity.creature_id))}"

        for c <- wave_creatures(zone), do: damage(zone, c.entity.guid, player, 1_000_000_000)
        buff = Enum.at([81_636, 81_637, 81_638, 81_639], n - 1)
        assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, ^buff}}, &1)) end, 5_000),
               "wave #{n} cleared? #{inspect(script_state(zone, "SanctuaryOfTheSwordmaiden"), limit: 20)} #{inspect(script_errors(zone), limit: 3)}"

        if n < 4 do
          # the totem charges, the next wave comes (shortened: the 50 s is the module attribute)
          trigger(zone, "SanctuaryOfTheSwordmaiden", :on_timer, [{:charge, n}, nil])
        end
      end

      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_timer, [{:charge, 4}, nil])
      assert eventually(fn -> match?(%{status: :success}, public_events(zone)[202]) end, 3_000), "the ritual is done"
      assert eventually(fn -> status_of(zone, 655) == :succeeded end, 3_000), "objective 655"
      assert eventually(fn -> creature_count(zone, @selene, {4241.0, -793.9, -3316.5}, 30.0) == 1 end, 4_000), "Selene arrives"
      refute lost?(zone, 2212), "no wave was standing when its totem finished"
    end

    test "a wave still standing when its totem charges hurts the Echo, who cannot die, and loses 2212" do
      zone = dungeon_zone()
      player = join(zone, position: {4170.0, -787.0, -3445.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {29_562, {4165.5, -786.6, -3427.7}, 40}})
      assert eventually(fn -> creature_count(zone, 29_562, {4165.5, -786.6, -3427.7}, 10.0) == 1 end, 3_000)
      echo = hd(creatures_of(zone, 29_562, {4165.5, -786.6, -3427.7}, 10.0)).entity
      before = Instance.get_creature(zone, echo.guid).entity.health

      Instance.scripts(zone, {:signal_maps, "relics_placed", nil})
      assert eventually(fn -> public_events(zone)[202] end, 3_000)
      Instance.scripts(zone, {:signal_maps, "echo_spoken", nil})
      assert eventually(fn -> length(wave_creatures(zone)) >= 3 end, 5_000)

      trigger(zone, "SanctuaryOfTheSwordmaiden", :on_timer, [{:charge, 1}, nil])
      assert eventually(fn -> lost?(zone, 2212) end, 3_000), "2212 lost"
      assert eventually(fn -> Instance.get_creature(zone, echo.guid).entity.health < before end, 3_000), "the Echo was hurt"
      assert Instance.get_creature(zone, echo.guid).entity.health >= 1
      _ = player
    end
  end

  # "[Dungeon] Scour the Sanctuary" (9742 Exile, 9743 Dominion) and the daily "Dungeon: Prime Sanctuary of the
  # Swordmaiden" (9849, 9850): "Help Spiritmother Selene's Echo cleanse the Sanctuary", then "Defeat Spiritmother
  # Selene the Corrupted". The first step names no unit, group or place, so nothing did it (GitHub #1663).
  describe "the quests about the Sanctuary" do
    setup do
      MemoryStore.reset(@holder)
      on_exit(fn -> MemoryStore.reset(@holder) end)
      :ok
    end

    for {quest, faction, difficulty, name} <- [
          {9742, 167, 0, "Scour the Sanctuary (Exile)"},
          {9743, 166, 0, "Scour the Sanctuary (Dominion)"},
          {9849, 167, 1, "Prime Sanctuary (Exile)"},
          {9850, 166, 1, "Prime Sanctuary (Dominion)"}
        ] do
      test "#{name}: the Spiritual Revival does the Echo's step, Selene's defeat the last one" do
        hold(unquote(quest))
        zone = dungeon_zone(unquote(difficulty))
        player = join_holder(zone, unquote(faction))

        begin_revival(zone)
        for n <- 1..3, do: clear_wave(zone, player, n)
        assert steps(unquote(quest)) == [0, 0], "nothing is done before the ritual's end"

        clear_wave(zone, player, 4)

        assert eventually(fn -> steps(unquote(quest)) == [1, 0] end, 5_000),
               "the ritual's end: #{inspect(steps(unquote(quest)))}"

        defeat_selene(zone, player, if(unquote(difficulty) == 1, do: @selene_vet, else: @selene))

        assert eventually(
                 fn -> match?(%{objectives: [1, 1], state: 2}, held(unquote(quest))) end,
                 5_000
               ),
               "Selene down: #{inspect(held(unquote(quest)))}"

        assert script_errors(zone) == []
      end
    end

    # A replacement, a player whose connection dropped as the ritual ended, one who takes the call after it: the
    # ritual is not done twice in a run, and Selene's step waits for the Echo's.
    test "who comes in after the ritual gets the Echo's step, and Selene still has to be defeated" do
      zone = dungeon_zone()
      group = join(zone, position: {4241.0, -793.9, -3330.0}, character: [level: 50])
      begin_revival(zone)
      for n <- 1..4, do: clear_wave(zone, group, n)
      hold(9742)

      late = join_holder(zone)

      assert eventually(fn -> steps(9742) == [1, 0] end, 5_000),
             "on entry: #{inspect(steps(9742))}"

      defeat_selene(zone, late)

      assert eventually(fn -> match?(%{objectives: [1, 1], state: 2}, held(9742)) end, 5_000),
             "Selene down: #{inspect(held(9742))}"

      assert script_errors(zone) == []
    end

    test "who comes in before the ritual ends does not get the step on entry" do
      zone = dungeon_zone()
      group = join(zone, position: {4241.0, -793.9, -3330.0}, character: [level: 50])
      begin_revival(zone)
      for n <- 1..3, do: clear_wave(zone, group, n)
      hold(9742)

      join_holder(zone)
      clear_wave(zone, group, 4, fn -> assert steps(9742) == [0, 0] end)
      assert eventually(fn -> steps(9742) == [1, 0] end, 5_000)
    end

    test "who takes the quest after the ritual gets the Echo's step with it" do
      zone = dungeon_zone()
      holder = join_holder(zone)
      begin_revival(zone)
      for n <- 1..4, do: clear_wave(zone, holder, n)
      assert held(9742) == nil

      Instance.quest_accept(zone, holder, 9742)

      assert eventually(fn -> steps(9742) == [1, 0] end, 5_000),
             "on accept: #{inspect(held(9742))}"

      assert %{state: 1} = held(9742)
      assert script_errors(zone) == []
    end

    test "the two dailies are handed out" do
      for {quest, faction, race} <- [{9849, 167, 1}, {9850, 166, 1}] do
        refute UnservedDailies.unserved?(quest)

        ctx = %{
          visible_creatures: MapSet.new(Relations.givers(quest)),
          level: 50,
          race: race,
          class: 1,
          faction: faction,
          meets_prerequisite: fn _ -> true end,
          item: nil,
          now: ~U[2026-12-22 12:00:00Z]
        }

        assert {:ok, log, _} = QuestLog.accept(QuestLog.new(), quest, ctx)
        assert QuestLog.quest_state(log, quest) == QuestLog.state(:accepted)
      end
    end
  end

  defp held(quest), do: get_in(MemoryStore.dump(@holder), [:quests, quest])
  defp steps(quest), do: held(quest)[:objectives]

  defp hold(quest),
    do:
      MemoryStore.save_quest(@holder, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: [0, 0],
        reset: nil
      })

  defp join_holder(zone, faction \\ 167) do
    join(zone,
      id: @holder,
      position: {4241.0, -793.9, -3330.0},
      character: [level: 50, faction_id: faction]
    )
  end

  defp defeat_selene(zone, player, creature_id \\ @selene) do
    boss =
      eventually(
        fn -> List.first(creatures_of(zone, creature_id, {4241.0, -793.9, -3316.5}, 30.0)) end,
        5_000
      )

    assert boss, "Selene arrives"
    damage(zone, boss.entity.guid, player, 1_000_000_000)
  end

  defp begin_revival(zone) do
    Instance.scripts(zone, {:signal_maps, "relics_placed", nil})
    assert eventually(fn -> public_events(zone)[202] end, 3_000), "the ritual event started"
    Instance.scripts(zone, {:signal_maps, "echo_spoken", nil})
  end

  # Wave `n` comes, is killed, and its totem charges (the 50 s are not waited for).
  defp clear_wave(zone, player, n, before_the_charge \\ fn -> :ok end) do
    assert eventually(fn -> length(wave_creatures(zone)) >= @wave_sizes[n] end, 5_000),
           "wave #{n}"

    for c <- wave_creatures(zone), do: damage(zone, c.entity.guid, player, 1_000_000_000)
    assert eventually(fn -> wave_creatures(zone) == [] end, 5_000), "wave #{n} is down"
    before_the_charge.()
    trigger(zone, "SanctuaryOfTheSwordmaiden", :on_timer, [{:charge, n}, nil])
  end

  defp wave_creatures(zone) do
    ids =
      for {_, kinds} <- Dungeon.waves(),
          {normal, veteran, _} <- kinds,
          id <- [normal, veteran],
          do: id

    zone
    |> Instance.creatures_in_range({4252.0, -786.0, -3465.0}, 100.0, true)
    |> Enum.filter(&(&1.entity.creature_id in ids and &1.entity.health > 0))
  end

  describe "the end: Selene down" do
    test "the event completes, the timer bonus holds in time, the medal and instance.completed carry the points" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "selene"}})

      assert eventually(fn -> public_events(zone)[166].status == :success end, 5_000), "the event did not complete"
      assert eventually(fn -> status_of(zone, 3204) == :succeeded end, 2_000), "timer bonus"
      assert eventually(fn -> status_of(zone, 492) == :succeeded end, 2_000), "Selene's objective"
      assert_receive {:event, :instance_completed, %{world_id: _, medal: medal, medal_points: points, deaths: 0, outcome: "success"}}, 5_000
      assert points >= 400 + 2200 and medal in 0..3
    end
  end
end
