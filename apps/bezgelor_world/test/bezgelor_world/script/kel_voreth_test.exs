defmodule BezgelorWorld.Script.KelVorethTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(:act, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.KelVorethTest do
  @moduledoc """
  The Ruins of Kel Voreth to Level 2: the data (every boss, trash kit, objective and medal rule),
  the encounter scripts run in a real zone with the client oracle on every packet
  (`BezgelorWorld.ScriptCase`), the dungeon's map script (cages, challenges, timer bonus, doors)
  and the public event's medal rule. The data's timers are shortened where a test would wait
  for them; spells, targets, phases and thresholds are the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.KelVorethTest.Spawner
  alias BezgelorWorld.Scripts.RuinsOfKelVoreth, as: Dungeon
  alias BezgelorWorld.Zone.CreatureCombat

  @grond 32_534
  @grond_vet 32_535
  @gurka 33_049
  @drokk 32_536
  @drokk_vet 32_539
  @trogun 32_531
  @trogun_vet 32_533
  @sturdy 100_000_000
  # (the data of a timer of Trogun's first pull: the map script's `pull_timer/3`)
  @pull {:trogun_pull, 0}

  defp doc, do: Instances.for_world(1336)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)

  # -- the data ------------------------------------------------------------------------------------

  describe "the data" do
    test "the four bosses and every trash kit have a labelled encounter script, bound to both difficulties" do
      assert Enum.map(doc()["encounters"], & &1["id"]) == ["grond", "gurka", "drokk", "trogun"]

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- Map.values(e["creature_id"]) do
          assert [{Encounter, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} unbound"
        end
      end
    end

    test "every phase and ability carries a label and a basis; phase and ability names agree" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])

        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest", "all_players", "wounded_ally"]
          for ph <- a["phases"] || [], do: assert(ph in ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end
    end

    test "the spells the scripts cast exist and belong to the encounter the basis names" do
      belong = %{
        "grond" => ~r/e444 - Grond/,
        "gurka" => ~r/e453 - (\(V\) )?Darkwitch Gurka/,
        "drokk" => ~r/e446 - Drokk/,
        "trogun" => ~r/e449 - (Kel Voreth - )?(Forgemaster )?Trogun/
      }

      for e <- doc()["encounters"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]), spell != nil do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        # (Gurka's Afflicted Soil is the Osun darkwitches' trash spell: open question 3 of the doc)
        pattern = if spell in [44_303, 63_506], do: ~r/Afflicted Soil/, else: belong[e["id"]]
        assert row.description =~ pattern, "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      # (Dual Saw 44468 is the generic Eldan Augmentor row, not a Kel Voreth one: the Jabbithole archive saw the
      # Enslaved Augmentor cast it)
      for e <- doc()["trash"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell)
        pattern = if spell == 44_468, do: ~r/Eldan Augmentor .* Dual Saw/, else: ~r/Trash/
        assert row.description =~ pattern, "#{e["id"]} #{a["name"]}: #{row.description}"
      end
    end

    # (a community tester: the Augmentor's Rejuvenate healed no one; it heals the Slaver in the guides)
    test "the Enslaved Augmentor's Rejuvenate goes to the most wounded of its side" do
      for id <- [37_113, 37_114] do
        assert %{target: :wounded_ally} = Enum.find(spec_for(id).abilities, &(&1.name == "Rejuvenate"))
      end
    end

    # (a community tester, in game: the Slaver got Rejuvenate's icon, "Healed for 3710 every 1s", and no health)
    test "Rejuvenate (40740, a 7 s channel) heals the wounded Slaver it is cast at" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}])
      player = join(zone, position: {30.0, 0.0, 0.0}, health: @sturdy)
      Instance.scripts(zone, {:signal_maps, :spawn, {37_113, {0.0, 0.0, 0.0}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_547, {5.0, 0.0, 0.0}, 25}})
      [%{entity: %{guid: augmentor}}] = eventually(fn -> creatures_of(zone, 37_113, {0.0, 0.0, 0.0}, 1.0) end, 3_000)
      [%{entity: %{guid: slaver} = e}] = eventually(fn -> creatures_of(zone, 32_547, {5.0, 0.0, 0.0}, 1.0) end, 3_000)

      Instance.scripts(zone, {:signal_maps, :act, [
        {:set_flags, augmentor, %{passive: true, stationary: true}},
        {:set_flags, slaver, %{passive: true, stationary: true}},
        {:auto_attack, augmentor, false},
        {:auto_attack, slaver, false}
      ]})

      {:ok, :damaged, _} = damage(zone, slaver, player, div(e.max_health, 2))
      hurt = Instance.get_creature(zone, slaver).entity.health
      Instance.scripts(zone, {:signal_maps, :act, [{:cast, augmentor, 40_740, slaver}]})

      healed? = eventually(fn -> Instance.get_creature(zone, slaver).entity.health > hurt end, 6_000)

      unless healed? do
        caster = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).creature_casters[augmentor]
        unit = fn guid -> BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, guid)) end
        heal_row = Enum.find(BezgelorData.Store.get_spell4_effects(40_740), &(&1.effectType == 10))

        flunk("""
        no heal: slaver #{inspect(Map.take(Instance.get_creature(zone, slaver).entity, [:health, :max_health, :faction]))}
        augmentor #{inspect(Map.take(Instance.get_creature(zone, augmentor).entity, [:health, :max_health, :faction]))}
        pending #{inspect(caster && Enum.map(caster.pending, fn {id, c} -> {id, c.spell4.id, Map.get(c, :step), Map.get(c, :went)} end))}
        actions #{inspect(Enum.take(actions(zone), -6), limit: 30)}
        disposition 691 -> 691: #{inspect(BezgelorWorld.Faction.disposition(691, 691))}
        healable? #{inspect(BezgelorWorld.Spell.SupportEffects.healable?(unit.(slaver), unit.(augmentor)))}
        units #{inspect(Map.take(unit.(slaver), [:guid, :type, :faction, :alive?, :health]))} #{inspect(Map.take(unit.(augmentor), [:guid, :type, :faction]))}
        heal roll #{inspect(BezgelorWorld.Spell.DamageCalculator.heal(unit.(augmentor), unit.(slaver), heal_row) |> Map.take([:raw_damage, :adjusted_damage]))}
        """)
      end
    end

    test "text ids, hazard creatures, adds and doors exist in the client data" do
      for e <- doc()["encounters"], enc = script_of(e) do
        for a <- walk(enc), is_integer(a["yell"]) or is_list(a["yell"]), id <- List.wrap(a["yell"]) do
          assert {:ok, text} = BezgelorData.get_text(id)
          assert text != ""
        end

        for a <- enc["abilities"], hz = a["hazard"], id <- per_difficulty(hz["creature"]),
            do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id))
      end

      for d <- doc()["doors"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(d["creature_id"]))
    end

    test "difficulty maps resolve per creature: interrupt armor, Mutilate, thresholds, phases, enrage" do
      normal = spec_for(@grond)
      veteran = spec_for(@grond_vet)
      assert normal.difficulty == "normal" and veteran.difficulty == "veteran"
      assert normal.interrupt_armor == nil and veteran.interrupt_armor == 4
      assert normal.enrage == nil and veteran.enrage.after_ms == 420_000
      assert Enum.map(normal.phases, & &1.id) == [1, 2] and Enum.map(veteran.phases, & &1.id) == [1]
      assert "Bellow" in names(veteran)
      # (normal: he bellows from about a minute in, every 30 s, and on through his frenzy below 40%: a 2015 normal run
      # read from the cast bar)
      assert [[1], [2]] == for(a <- normal.abilities, a.name == "Bellow", do: a.phases)
      assert Enum.find(normal.abilities, &(&1.name == "Mutilate")).phases == [2]
      assert Enum.find(veteran.abilities, &(&1.name == "Mutilate")).phases == [1]

      assert spec_for(@drokk).interrupt_armor == 2 and spec_for(@drokk).moo_spell == 39_290
      # (sorted by threshold: the timed phases "3" and "5" at 0 are entered by their timers)
      assert Enum.map(spec_for(@drokk).phases, & &1.id) == ["1", "2", "4", "3", "5"]
      assert Enum.map(spec_for(@drokk_vet).phases, & &1.id) |> Enum.sort() == ["v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8"]
      assert Enum.map(spec_for(@drokk_vet).phases, & &1.health_below) |> Enum.take(2) == [100.0, 83.0]

      # Trogun's forge phase: 50% on normal (a community tester's retail videos; [KVW] had 60%) and veteran ([DU])
      assert Enum.find(spec_for(@trogun).phases, &(&1.id == 3)).health_below == 50.0
      assert Enum.find(spec_for(@trogun_vet).phases, &(&1.id == 3)).health_below == 50.0
      assert spec_for(@trogun).interrupt_armor == 2 and spec_for(@trogun_vet).interrupt_armor == 4
      assert spec_for(@trogun_vet).moo_spell == 51_596

      assert Enum.find(spec_for(@trogun).abilities, &(&1.name == "Volcanic Strike")).spell4_id == 51_970
      assert Enum.find(spec_for(@trogun_vet).abilities, &(&1.name == "Volcanic Strike")).spell4_id == 63_106
    end

    test "tuning: health from the creature formula (final build), no damage scale (retail: the bosses deal what the client's tables give)" do
      # Final-build health; Dulfy (2014) and Jabbithole (Drop 5) give 1.0M / 1.2M / 1.2M / 626k on veteran, an older era.
      for {normal, veteran, n_health, vet_health} <- [{@grond, @grond_vet, 341_284, 1_149_409}, {@drokk, @drokk_vet, 213_178, 1_396_409},
                                                      {@trogun, @trogun_vet, 248_048, 1_346_409}, {@gurka, 33_050, 170_642, 925_904}] do
        assert spec_for(normal).tuning == %{}
        assert spec_for(veteran).tuning == spec_for(normal).tuning
        assert BezgelorWorld.CreatureProperties.max_health(normal, 25) == n_health
        assert BezgelorWorld.CreatureProperties.max_health(veteran, 50) == vet_health
      end
    end

    test "every optional objective of the event can reach its count with the creatures the instance spawns" do
      spawns = Instances.spawns(doc(), :normal)
      veteran = Instances.spawns(doc(), :veteran)
      count = fn ids -> Enum.count(spawns, &(&1.creature_id in ids)) end
      objectives = BezgelorData.PublicEvents.template(161).objectives |> Map.new(&{&1.id, &1})
      credit = Definitions.get(161).credit

      # (846 is "as many as you can" in 10 minutes; 447 and 448 open on veteran only; their creatures stand on both)
      for {id, %{kill: kill}} <- credit, kill != [], id not in [444, 446, 445, 453, 846, 447, 448] do
        needed = objectives[id].count
        assert count.(normal_ids(kill)) >= needed, "objective #{id} needs #{needed}, the instance spawns #{count.(normal_ids(kill))}"
      end

      # (846, 15 Osun in 10 minutes: the forges hold more than that; a community tester, retail: the warhounds count)
      assert 32_727 in credit[846].kill and 32_726 in credit[846].kill
      forges = Enum.filter(spawns, &String.starts_with?(&1.id, "kv-forge-"))
      assert Enum.count(forges, &(&1.creature_id in credit[846].kill)) >= objectives[846].count

      # (the map script brings a Protector, 37111 on veteran, out of Drokk's room for each of its guard places)
      guards = %{447 => 0, 448 => length(Dungeon.drokk_guards())}
      assert 37_111 in credit[448].kill

      for id <- [447, 448] do
        n = Enum.count(veteran, &(&1.creature_id in credit[id].kill)) + guards[id]
        assert n >= objectives[id].count, "veteran objective #{id} needs #{objectives[id].count}, the instance spawns #{n}"
      end

      for {id, %{activate: act}} <- credit, act != [] do
        assert count.(act) >= objectives[id].count, "objective #{id}"
      end
    end

    # A community tester (in game): a forge sat half out of its frame, a map prop (PRP_Vent_Osun_HeatVent_000).
    test "the forges stand on their frames' middles, turned and scaled as the frames" do
      forges = Instances.spawns(doc(), :normal) |> Enum.filter(&(&1.creature_id == 33_302))
      assert length(forges) == 6
      forge = Enum.find(forges, &(&1.position == {77.21, -757.34, 842.35}))
      assert_in_delta forge.yaw, 83.84 * :math.pi() / 180, 1.0e-9
      assert forge.scale == 1.896
      assert BezgelorWorld.Zone.InstanceHooks.spawn_def(forge, 25).scale == 1.896
      refute Map.has_key?(BezgelorWorld.Zone.InstanceHooks.spawn_def(%{forge | scale: nil}, 25), :scale)
    end

    # A sighting of the Jabbithole archive is a cell of one metre (x and z cut toward zero). These units stood on their
    # cell's corner, there inside the walkway, wall, crate or tower they belong on, or under the ground
    # (tools/placement_check), or on such a prop without `keep_height`: the client lowers a unit without it by up to 2 m
    # toward the terrain, and so into the prop.
    test "the journals, the datacubes, the announcer, three data storages and three war supplies stand on the floor of their sighting" do
      spawns = Map.new(Instances.spawns(doc(), :normal), &{&1.id, &1})

      for {id, {x, y, z}, own_height} <- [
            {"kv-journal-exanite", {-21.5, -737.02, 1029.5}, true},
            {"kv-journal-explorer", {508.5, -871.14, 829.5}, true},
            {"kv-blood-pit-announcer", {298.5, -881.12, 225.5}, true},
            {"kv-obj-data-4", {721.5, -859.58, 667.0}, true},
            {"kv-obj-data-7", {713.5, -859.58, 777.5}, true},
            {"kv-obj-data-8", {713.5, -859.58, 782.5}, true},
            {"kv-obj-supplies-19", {-35.5, -738.5, 910.5}, true},
            {"kv-datacube-games", {128.5, -880.95, 152.5}, true},
            {"kv-datacube-knowledge", {615.5, -881.03, 976.5}, true},
            {"kv-datacube-advancement", {-33.5, -732.91, 1009.5}, true},
            {"kv-obj-supplies-18", {112.5, -757.38, 868.5}, false},
            {"kv-obj-supplies-23", {140.5, -772.12, 968.5}, false}
          ] do
        assert spawns[id].position == {x, y, z}, id
        sent = BezgelorWorld.Zone.InstanceHooks.spawn_def(spawns[id], 25)
        assert Map.get(sent, :keep_height, false) == own_height, id
      end
    end

    test "Level 1: entrance portal, exit portal, start, no lockout, bosses and loot tier" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds and "exit_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1336}} = BezgelorWorld.Instances.portal(33_528)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(40_771)

      for id <- [32_534, 32_536, 32_531] do
        assert %{tier: :group_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 25), "creature #{id}"
      end

      # Grond arrives with the event's phase 1, not at the start
      assert Enum.find(doc()["spawns"], &(&1["id"] == "kv-grond"))["phase"] == 1
      assert Instances.phase_spawns(doc(), :normal, 1) |> Enum.map(& &1.creature_id) == [@grond]
      assert Instances.phase_spawns(doc(), :veteran, 1) |> Enum.map(& &1.creature_id) == [@grond_vet]
    end
  end

  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp normal_ids(ids), do: ids

  defp walk(enc) do
    (enc["on_aggro"] || []) ++
      (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  defp names(spec), do: Enum.map(spec.abilities, & &1.name)

  defp spec_for(creature_id) do
    [{Encounter, spec}] = Registry.lookup(:creature, creature_id)
    spec
  end

  # -- the medals --------------------------------------------------------------------------------

  describe "the event's medals (points, like the other dungeons)" do
    defp event(statuses) do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(161), Definitions.get(161), 0)

      objectives =
        Enum.reduce(statuses, e.objectives, fn {id, status}, acc -> Map.update!(acc, id, &%{&1 | status: status}) end)

      %{e | objectives: objectives}
    end

    @bosses [444, 446, 449]
    @optional [447, 448, 450, 451, 453, 456, 459, 461]
    @challenges [847, 975, 976, 977]

    defp done(ids), do: for(id <- ids, do: {id, :succeeded})

    test "the thresholds follow the launch rule: bronze bosses + optionals, silver + the 40-minute bonus, gold + the challenges" do
      assert Definitions.get(161).thresholds == [4250, 6750, 8350]
      assert PublicEvent.medal_points(event(done(@bosses))) == 1500
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional))) == 4250
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional ++ [3202]))) == 6750
      assert PublicEvent.medal_points(event(done(@bosses ++ @optional ++ [3202] ++ @challenges))) == 8350

      assert PublicEvent.medal_tier(event(done(@bosses)), 0) == 0
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional)), 0) == 1
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [3202])), 0) == 2
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [3202] ++ Enum.drop(@challenges, 1))), 0) == 2
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ [3202] ++ @challenges)), 0) == 3
      # a late clear with every challenge is only bronze: the timer bonus is 2500 of the points
      assert PublicEvent.medal_tier(event(done(@bosses ++ @optional ++ @challenges)), 0) == 1
    end

    test "the hidden challenges are never opened and succeed with the event unless a script failed them" do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(161), Definitions.get(161), 0)
      for id <- [975, 976, 977], do: assert(e.objectives[id].status == :inactive, "#{id} not drawn")
      refute Map.has_key?(e.objectives, 5344), "Kill Enemies is not built"

      {e, _} = PublicEvent.fail(e, 976, 1_000)
      {e, _} = PublicEvent.finish(e, :success, 2_000)
      assert e.objectives[975].status == :succeeded
      assert e.objectives[976].status == :failed
      assert e.objectives[977].status == :succeeded
    end

    test "the definition holds the challenges unless a script fails them; the sequence and the phase" do
      d = Definitions.get(161)
      assert d.medal == :points
      assert d.hold_unless_failed == [845, 847]
      # (hidden in retail, a community tester: only Deathless and the timer bonus are drawn; Kill Enemies not at all)
      assert d.hidden_challenges == [975, 976, 977]
      assert 5344 in d.omit
      assert d.sequence == [[445], [444], [446], [449]]
      assert d.phase_on == [%{phase: 1, on: {:succeeded, 445}}]
      # the other dungeons' events are still there
      assert Definitions.get(145).medal == :points
    end
  end

  # -- the zone: shared helpers --------------------------------------------------------------------

  defp per_difficulty(%{} = by), do: Map.values(by)
  defp per_difficulty(v), do: [v]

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

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], Encounter, spec}])
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    level = Keyword.get(opts, :level, 25)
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
    id = Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Encounter)).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  defp flat({x, _, z}, {a, _, c}), do: :math.sqrt((x - a) ** 2 + (z - c) ** 2)

  defp player_health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp armor_of(zone, guid) do
    Instance.get_creature(zone, guid).spawn_def
    |> Map.get(:stat_overrides, [])
    |> Enum.find_value(&if(&1.stat_id == 21, do: &1.value))
  end

  # (a cast with options, `hold_facing:` and the like, is a 5-tuple)
  defp casts(zone),
    do: for({_, cast} <- actions(zone), elem(cast, 0) == :cast, elem(cast, 1) == :self, do: elem(cast, 2))

  defp capture_events(types \\ ~w(phase defeated reset enrage mechanic)a) do
    id = "kel-voreth-#{System.unique_integer([:positive])}"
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

  # -- Grond ---------------------------------------------------------------------------------------

  describe "Grond the Corpsemaker" do
    test "normal: pulled, his rotation goes through the spell pipeline with telegraphs; below 40% Mutilate and the frenzy cry" do
      capture_events()
      spec = spec(@grond, abilities: ["Buck", "Thrash", "Mutilate"])
      # (Thrash every 1.5 s here: its 8 s stand would hold every other ability; the stand has its own test. It goes on
      # below 40% too, where at that pace it would take every cast slot from Mutilate: here it stays in phase 1)
      spec = %{spec | abilities: Enum.map(spec.abilities, &%{&1 | stand_ms: nil, phases: if(&1.name == "Thrash", do: [1], else: &1.phases)})}
      {zone, player, guid} = fight(@grond, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1
      assert armor_of(zone, guid) == nil, "no interrupt armor on normal"

      assert eventually(fn -> 40_118 in casts(zone) and 37_315 in casts(zone) end, 8_000), "Buck and Thrash: #{inspect(casts(zone))}"
      assert 37_223 not in casts(zone), "Mutilate is the second phase"
      await_spell_start([40_118, 37_315])

      health_pct(zone, guid, player, 35)
      assert state_of(zone, guid).phase == 2
      assert_action(zone, {:yell, :self, {:text_id, 344_233}})
      assert eventually(fn -> 37_223 in casts(zone) end, 8_000), "Mutilate below 40%"

      assert_receive {:encounter_event, :phase, %{name: "Grond the Corpsemaker", phase: 2, from_phase: 1, creature_id: @grond}}, 3_000
    end

    test "veteran: 4 interrupt armor, no frenzy phase, Bellow and the fleas, the soft enrage" do
      capture_events(~w(enrage)a)
      spec = spec(@grond_vet, abilities: ["Bellow", "Scratch Itch"], first: 150, every: 3_000)
      spec = %{spec | enrage: %{spec.enrage | after_ms: 1_500}}
      {zone, player, guid} = fight(@grond_vet, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, level: 50)
      assert armor_of(zone, guid) == 4

      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      health_pct(zone, guid, player, 35)
      assert state_of(zone, guid).phase == 1, "veteran has no 40% phase"

      assert eventually(fn -> 37_585 in casts(zone) end, 6_000), "Bellow"
      assert_action(zone, {:yell, :self, {:text_id, 302_425}}, 8_000)

      # three fleas of the veteran run (56485, as on normal: a community tester, retail after F2P), when the 10.1 s
      # cast is done
      fleas = fn -> length(creatures_of(zone, 56_485, {0.0, 0.0, 0.0}, 60.0)) end
      assert eventually(fn -> fleas.() >= 3 end, 14_000), "fleas: #{fleas.()}"
      Process.sleep(300)
      assert fleas.() == 3

      assert_receive {:encounter_event, :enrage, %{name: "Grond the Corpsemaker", creature_id: @grond_vet}}, 4_000
      assert_action(zone, {:cast, :self, 38_051, _})
      assert_action(zone, {:signal, :map, "grond_enrage", _})
    end

    # Report 3000 (GitHub #2518): he followed his target through Thrash and turned to the tank in Scratch Itch.
    # 37315 holds a ForcedMove on its caster of 1.0 turn in 5500 ms from phase 1 (2000 ms); the kicks are the 11
    # phases of 500 ms of its proxy 40109. The test measures where he stands and which way he faces.
    test "Thrash: he stands for it and turns once round anticlockwise, a step per kick; Scratch Itch holds his facing" do
      spec = spec(@grond, abilities: ["Thrash"], first: 150, every: 60_000, stationary: false)
      boss_at = {0.0, 0.0, 0.0}
      {zone, player, guid} = fight(@grond, spec, boss_at, {4.0, 0.0, 0.0}) |> pull()

      assert_action(zone, {:cast, :self, 37_315, _, [hold_facing: true, stand_ms: 8_000]}, 3_000)
      {yaw0, _, _} = Instance.get_creature(zone, guid).entity.rotation
      # the player walks away: a boss that chased would follow
      Instance.player_moved(zone, player, {20.0, 0.0, 0.0}, {0.0, 0.0, 0.0})

      step = 2 * :math.pi() / 11
      # after the first kicks (2000 ms + three steps of 500 ms) he has turned left three steps
      Process.sleep(3_400)
      {yaw, _, _} = Instance.get_creature(zone, guid).entity.rotation
      turned = :math.atan2(:math.sin(yaw - yaw0), :math.cos(yaw - yaw0))
      # (positive: left; the steps fall at 2000, 2500, 3000, 3500 ms of the cast: two to four by now)
      assert turned > 1.5 * step and turned < 4.5 * step, "turned #{turned} rad, expected about #{3 * step}"

      {x, _, z} = Instance.get_creature(zone, guid).entity.position
      assert :math.sqrt(x * x + z * z) < 1.0, "he stood: at #{inspect({x, z})}"

      turns = Enum.count(actions(zone), &match?({_, {:turn, :self, _, _}}, &1))
      assert turns in 2..5, "#{turns} turn steps so far"
      assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:turn, :self, _, _}}, &1)) == 11 end, 5_000)

      spec = spec(@grond, abilities: ["Scratch Itch"], first: 150, every: 60_000)
      {zone, _player, _guid} = fight(@grond, spec, boss_at, {4.0, 0.0, 0.0}) |> pull()
      assert_action(zone, {:cast, :self, 58_769, _, [hold_facing: true]}, 3_000)
    end

    # A community tester: the fleas come only after Scratch Itch (its 10.1 s cast), not with it.
    test "normal Scratch Itch brings three fleas when its cast is done" do
      spec = spec(@grond, abilities: ["Scratch Itch"], first: 150, every: 60_000)
      {zone, player, _guid} = fight(@grond, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert_action(zone, {:cast, :self, 58_769, _, [hold_facing: true]}, 3_000)
      Process.sleep(8_000)
      assert creatures_of(zone, 33_837, {0.0, 0.0, 0.0}, 60.0) == [], "no flea while he scratches"
      assert eventually(fn -> length(creatures_of(zone, 33_837, {0.0, 0.0, 0.0}, 60.0)) == 3 end, 5_000)
      # each at its own point round him (a community tester saw one: the three stood on one point, one on another)
      wheres = for {_, {:spawn, 33_837, where, _}} <- actions(zone), do: where
      assert length(Enum.uniq(wheres)) == 3, "each flea at its own point: #{inspect(wheres)}"
      # they attack (each with its own threat list, no fixate: a community tester, retail)
      assert eventually(fn -> Enum.all?(creatures_of(zone, 33_837, {0.0, 0.0, 0.0}, 60.0), &(&1.ai.state == :combat)) end, 3_000),
             "the fleas fight"
      assert player_health(zone, player) > 0
    end
  end

  # -- Gurka ---------------------------------------------------------------------------------------

  describe "Darkwitch Gurka" do
    # A community tester's retail videos (two kills): Afflicted Soil every 15 to 20 s, Deadly Defilement right after it.
    test "normal: Afflicted Soil from 30 s every 17.5 s; Deadly Defilement on the same beat, so it follows the Soil" do
      by = fn name -> Enum.find(spec_for(@gurka).abilities, &(&1.name == name)) end
      assert %{first_ms: 30_000, every_ms: 17_500} = by.("Afflicted Soil")
      assert %{first_ms: 14_000, every_ms: 17_500} = by.("Deadly Defilement")
      assert %{first_ms: 60_000} = by.("Blinding Dark")
    end

    test "Deadly Defilement puts a circle under every player, five times; the circle hurts whoever stays" do
      spec = spec(@gurka, abilities: ["Deadly Defilement"], first: 150, every: 60_000)
      # (in an instance: the circle's damage rows are one for each difficulty, Prerequisite type 143)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [@gurka], Encounter, spec}], instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []})
      a = join(zone, id: 7_701, position: {10.0, 0.0, 0.0})
      _b = join(zone, id: 7_702, position: {-10.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@gurka, {0.0, 0.0, 0.0}, 25}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @gurka, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      assert guid
      {:ok, :damaged, _} = damage(zone, guid, a, 1)

      # a hazard on each of the two players at once
      assert eventually(fn -> length(creatures_of(zone, 56_572, {0.0, 0.0, 0.0}, 30.0)) >= 2 end, 4_000)
      assert eventually(fn -> player_health(zone, a) < @sturdy end, 6_000), "the circle did not hurt"
      # ... and it repeats: the burst casts again `every` 2 s
      assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:cast, {:spawned, _}, 44_304, _}}, &1)) >= 4 end, 9_000)
    end

    test "normal interrupt armor 2, veteran 4; veteran Blinding Dark only below 30%" do
      assert spec_for(@gurka).interrupt_armor == 2 and spec_for(33_050).interrupt_armor == 4
      vet = spec_for(33_050)
      dark = Enum.find(vet.abilities, &(&1.name == "Blinding Dark"))
      assert dark.spell4_id == 63_508 and dark.phases == [2]
      assert Enum.find(vet.phases, &(&1.id == 2)).health_below == 30.0
    end
  end

  # -- Drokk ---------------------------------------------------------------------------------------

  describe "Slavemaster Drokk" do
    # A community tester's report of retail: Enslave puts every player out of the Suppression Wave's reach (45 m)
    # yet inside the walls, each with a unit of their own; never two players within 9 m of one unit.
    test "Enslave: a place for each player, inside the walls, out of the waves' reach, far apart" do
      [drokk] = Enum.filter(doc()["encounters"], &(&1["id"] == "drokk"))
      [enslave] = Enum.filter(drokk["script"]["encounter"]["abilities"], &(&1["name"] == "Enslave"))
      # (when its 2 s cast is done: the cast shows first)
      assert enslave["after_cast"] == %{"after_ms" => 2000, "actions" => [%{"signal" => "map", "name" => "drokk_enslave", "data" => %{}}]}
      # (where he mostly stood: the archive's sightings of him)
      drokk_at = {590.0, -882.83, 955.0}
      spots = Dungeon.enslave_spots(drokk_at, 5)
      assert length(spots) == 5

      for {unit, player} <- spots do
        # (the units at the archive's places: 39 to 46 m from him; the player beyond, and on its tether)
        assert flat(unit, drokk_at) > 38.0 and flat(player, drokk_at) > flat(unit, drokk_at)
        assert flat(unit, player) < 9.0
        # (never two players within 9 m of one unit)
        for {other, _} <- spots, other != unit, do: assert(flat(other, player) > 9.0, "#{inspect(player)} near #{inspect(other)}")
      end
    end

    test "interrupt armor 2 and a Moment of Opportunity of his own (39290: Vulnerability 7 s)" do
      spec = spec(@drokk, abilities: [])
      {zone, _player, guid} = fight(@drokk, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0})
      assert armor_of(zone, guid) == 2
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 39_290
    end

    # (normal: a community tester's report of retail; veteran: video, 25.7 s after Reloaded)
    test "the Bombshell stage: on normal the map script runs it (he walks to his gate first); 26 s on veteran" do
      %{on_enter: normal} = Enum.find(spec_for(@drokk).phases, &(&1.id == "2"))
      assert Enum.any?(normal, &match?({:signal, :map, "drokk_away", %{"boss" => "bombs"}}, &1)), inspect(normal, limit: 4)
      refute Enum.any?(normal, &match?({:timer, {:enter_phase, _}, _}, &1)), "the last Bombshell ends it, not a timer"
      %{on_enter: veteran} = Enum.find(spec_for(@drokk_vet).phases, &(&1.id == "v2"))
      assert Enum.any?(veteran, &match?({:timer, {:enter_phase, _}, 26_000}, &1)), inspect(veteran, limit: 4)
    end

    # A community tester's retail videos (two normal kills): the cadence of each stage.
    test "normal: Homing Barrage every 5 s while he can be attacked, Enslave after it, the constructs' stage at 50 %, Bombshells every 12 s" do
      spec = spec_for(@drokk)
      by = fn name -> Enum.filter(spec.abilities, &(&1.name == name)) end

      assert [%{first_ms: 5_000, every_ms: 5_000, phases: ["1", "3", "5"]}] = by.("Homing Barrage")
      assert [%{first_ms: 12_000, phases: ["3"]}] = by.("Enslave")
      # (phase 3's and phase 5's waves are the map script's: the first goes on until a player is in melee range)
      waves = Map.new(by.("Suppression Wave"), &{&1.phases, {&1.first_ms, &1.every_ms}})
      assert waves[["3"]] == nil and waves[["5"]] == nil
      assert [%{first_ms: 37_000, every_ms: 12_000, actions: [{:signal, :map, "drokk_bombs", _}]}] = by.("Bombshells")

      four = Enum.find(spec.phases, &(&1.id == "4"))
      assert four.health_below == 50.0
      assert Enum.any?(four.on_enter, &match?({:signal, :map, "drokk_away", %{"boss" => "constructs"}}, &1))
      assert Enum.any?(four.on_enter, &match?({:timer, {:enter_phase, _}, 50_000}, &1))
      refute Enum.any?(by.("Reorient"), &("4" in &1.phases)), "he is gone: the constructs are called one by one"
    end

    test "Homing Barrage: a circle on a random player, four times; at 80% he is invulnerable and leaves for his gate" do
      capture_events()
      spec = spec(@drokk, abilities: ["Homing Barrage"], first: 150, every: 60_000)
      # (in an instance: the barrage's damage rows are one for each difficulty, Prerequisite type 143)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [@drokk], Encounter, spec}], instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []})
      player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, {0.0, 0.0, 0.0}, 25}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @drokk, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      {:ok, :damaged, _} = damage(zone, guid, player, 1)

      assert eventually(fn -> player_health(zone, player) < @sturdy end, 6_000), "Homing Barrage"

      health_pct(zone, guid, player, 78)
      assert state_of(zone, guid).phase == "2"
      # invulnerable while he is gone; the map script walks him to his gate and runs the stage (the map script's test)
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_action(zone, {:signal, :map, "drokk_away", %{"boss" => "bombs"}})
    end
  end

  # -- Trogun --------------------------------------------------------------------------------------

  describe "Forgemaster Trogun" do
    test "the opening: invulnerable at the forge channeling Exanite Weapon, his cry, then phase 1" do
      assert Enum.any?(Enum.find(spec_for(@trogun).phases, &(&1.id == 1)).on_enter, &match?({:set_flags, :self, %{cast_range: 90, vanished: true}}, &1)),
             "he keeps the players his knockback throws out"

      spec = spec(@trogun, abilities: [])

      # (out of his aggro reach, so the hit is the pull: at 6 m he could pull by himself first, and was then
      # invulnerable to it, as he should be)
      {zone, player, guid} = fight(@trogun, spec, {0.0, 0.0, 0.0}, {40.0, 0.0, 0.0})
      flush()
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      assert state_of(zone, guid).phase == 1
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      assert_action(zone, {:cast, :self, 38_802, _})
      assert_action(zone, {:yell, :self, {:text_id, 470_862}})
      await_spell_start(38_802)
      # (17.6 s: the cast time of Exanite Weapon)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 20_000), "phase 1 after the opening"
      assert {:ok, :damaged, _} = damage(zone, guid, player, 5)
    end

    # (his Fissures are the map script's now, at their places: see the map script's tests; this keeps the engine's
    # hazard path that his old Inferno ability used)
    test "a hazard ability's Inferno is cast by a Fissure unit on the player (the logs' damage source), not by Trogun" do
      refute Enum.any?(spec_for(@trogun).abilities, &(&1.name == "Inferno")), "the map script places his Fissures"

      spec = hazard_spec(51_991, 51_431, 180_000, 4_000)
      {zone, player, guid} = fight(@trogun, spec, {0.0, 0.0, 0.0}, {6.0, 0.0, 0.0})
      flush()
      # (the pull: he may already have aggroed on the player and be invulnerable)
      damage(zone, guid, player, 1)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 20_000)
      assert_action(zone, {:spawn, 51_431, {6.0, +0.0, +0.0}, _}, 3_000)
      assert 51_991 not in casts(zone), "Trogun cast Inferno himself"

      # Three Infernos, three Fissures standing (180 s each): each Fissure casts its own Inferno once, at itself.
      # (with one tag per ability, every standing Fissure recast each new Inferno at the oldest: 1 + 2 + 3 casts)
      fissures = fn -> Enum.count(actions(zone), &match?({_, {:spawn, 51_431, _, _}}, &1)) end
      assert eventually(fn -> fissures.() == 3 end, 10_000)
      starts = inferno_starts([], System.monotonic_time(:millisecond) + 2_500)
      assert fissures.() == 3
      assert length(starts) == 3, "Inferno casts: #{inspect(starts)}"
      assert Enum.all?(starts, &(&1.caster_id == &1.primary_target_id)), "a Fissure cast at another: #{inspect(starts)}"
      assert starts |> Enum.map(& &1.caster_id) |> Enum.uniq() |> length() == 3, "one Fissure cast twice"
    end

    test "a hazard stays its linger_ms, not the spell's length; gone hazards leave no tag behind" do
      # Wild Barrage 66359 (Crimelords, Hycrest) runs in phases; an earlier version stretched its hazard's 2300 ms
      # stay to every phase (twice the hits) in fights nobody checked. Its 2300 ms stand.
      spec = hazard_spec(66_359, 51_431, 2_300, 700)
      {zone, player, guid} = fight(@trogun, spec, {0.0, 0.0, 0.0}, {6.0, 0.0, 0.0})
      flush()
      damage(zone, guid, player, 1)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 20_000)
      assert_action(zone, {:timer, {:hazard, _}, 2_300}, 3_000)

      # Eight hazards in about 5.6 s, each gone 2.3 s after it came: at most four tags at any time.
      hazards = fn -> Enum.count(actions(zone), &match?({_, {:timer, {:hazard, _}, _}}, &1)) end
      assert eventually(fn -> hazards.() >= 8 end, 10_000)

      key = {:creature, guid, Encounter}
      tags = BezgelorWorld.Zone.Scripts.get(BezgelorWorld.Zone.ScriptHooks.scripts(BezgelorWorld.CombatCase.zone_state(zone)), key).spawned
      hazard_tags = for {{name, _}, _} <- tags, String.starts_with?(Atom.to_string(name), "hazard_"), do: name
      assert length(hazard_tags) <= 4, "#{hazards.()} hazards, #{length(hazard_tags)} tags kept"
    end

    test "Metal Maw Prime's Reckless Plasma Barrage (66608) stays long enough to land" do
      # Its hazard stayed 800 ms against the spell's 1500 ms: 0 of 10 missiles landed. Trogun's Inferno ability
      # carries it here, with the world boss's own hazard entry.
      plasma =
        Application.app_dir(:bezgelor_data, "priv/data/instances/world-bosses.json")
        |> File.read!()
        |> Jason.decode!()
        |> get_in(["instances", Access.all(), "encounters", Access.all(), "script", "encounter", "abilities"])
        |> List.flatten()
        |> Enum.filter(&(is_map(&1) and &1["spell4_id"] == 66_608 and is_map(&1["hazard"])))

      assert length(plasma) == 2
      [%{"hazard" => %{"creature" => creature, "linger_ms" => linger}} | _] = plasma

      spec = hazard_spec(66_608, creature, linger, 4_000)
      {zone, player, guid} = fight(@trogun, spec, {0.0, 0.0, 0.0}, {6.0, 0.0, 0.0})
      damage(zone, guid, player, 1)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 20_000)
      # Each missile's start, then its go (it landed) or nothing (its unit went first): count the goes.
      {starts, goes} = plasma_casts(MapSet.new(), [], System.monotonic_time(:millisecond) + 9_000)
      assert MapSet.size(starts) >= 2, "Plasma Barrage casts: #{MapSet.size(starts)}"
      assert Enum.count(goes, &MapSet.member?(starts, &1)) >= 1, "none of #{MapSet.size(starts)} landed (stay #{linger} ms)"
    end

    test "a pull that takes 1% does not skip the opening; phase 2 comes only from Exanite Weapon's end" do
      spec = spec(@trogun, abilities: ["Volcanic Strike"])
      # (out of his aggro reach: the 1% hit is the pull)
      {zone, player, guid} = fight(@trogun, spec, {0.0, 0.0, 0.0}, {40.0, 0.0, 0.0})
      flush()
      health_pct(zone, guid, player, 99)

      # (then beside him, inside Volcanic Strike's 5 m: what keeps him from it is the opening, not the distance)
      Instance.player_moved(zone, player, {4.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      assert state_of(zone, guid).phase == 1, "the pull's own hit entered phase 2"
      assert {:error, :invulnerable} = damage(zone, guid, player, 5)
      Process.sleep(1_000)
      assert 51_970 not in casts(zone), "Volcanic Strike during the opening"
    end

    test "Forgemaster's Call sends its spheres; they roll to Trogun, and one that reaches him fails challenge 977 (Trogun Man!)" do
      # (without the opening's 17.6 s channel: the first phase is the plain fight)
      base = spec(@trogun, abilities: ["Forgemaster's Call"], first: 150, every: 60_000)
      spec = %{base | phases: Enum.map(base.phases, &%{&1 | on_enter: []})}
      forge = {-24.77, -736.46, 990.32}

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:map, :all, Dungeon, nil},
            {:creature, [@trogun], Encounter, spec},
            {:creature, [53_854], BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire, nil}
          ]
        )

      # (off the spheres' ways: a player they pass catches them)
      player = join(zone, position: {-60.0, -736.46, 1_000.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 5.0), do: c.entity.guid end, 3_000)
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      trigger(zone, "Forgemaster Trogun", :on_signal, [:phase, 2])
      # (seven at their places; the three out of the farthest Fissures: none lie here, see the map script's test)
      assert eventually(fn -> length(creatures_of(zone, 53_854, forge, 200.0)) == 7 end, 8_000), "seven spheres"

      # the lanes are around his forge: they reach Trogun, and the map script loses challenge 977
      assert eventually(fn -> lost?(zone, 977) end, 40_000), "challenge 977 lost"
      # his own buff (60501 on normal; the player's 58770 takes only on players)
      assert_action(zone, {:apply_aura, ^guid, 60_501}, 3_000)
      # (the farthest place is some 70 m from him, at 7 m/s)
      assert eventually(fn -> creatures_of(zone, 53_854, forge, 200.0) == [] end, 25_000), "the spheres are gone"
    end

    # The player who filed report 3575 stood 1.9 m from Trogun's place at the forge. A sphere was spent on him 3 m away,
    # so one that came from the other side never got within the player's 2.5 m: four to six of the seven, with him there.
    test "a player who stands by Trogun at the forge catches the spheres from every side, the nearest of two players first" do
      forge = {-16.28, -737.08, 998.57}
      reporter = {-16.0, -737.1, 1000.5}

      # the seven places of Forgemaster's Call, each drawn in to 12 m from him on its own line
      starts =
        for {x, y, z} <- [
              {-2.58, -741.57, 1022.10},
              {54.36, -739.11, 1012.35},
              {61.09, -741.45, 977.37},
              {-7.53, -741.46, 909.39},
              {-38.24, -738.89, 918.66},
              {-48.38, -741.58, 978.30},
              {-26.76, -736.01, 1002.26}
            ] do
          {fx, fy, fz} = forge
          k = min(1.0, 12.0 / BezgelorWorld.Script.Context.distance({x, y, z}, forge))
          {fx + (x - fx) * k, fy + (y - fy) * k, fz + (z - fz) * k}
        end

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:creature, [53_854], BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire, nil}
          ]
        )

      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})

      guid =
        eventually(
          fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 5.0), do: c.entity.guid end,
          3_000
        )

      Instance.scripts(
        zone,
        {:signal_maps, :act,
         [{:set_flags, {:spawned, :boss}, %{passive: true, stationary: true}}]}
      )

      # (the farther one joins first: 2.3 m from Trogun, straight behind the reporter)
      farther = join(zone, id: 7_703, position: {-15.95, -737.1, 1000.85})
      nearer = join(zone, position: reporter)

      for at <- starts, do: Instance.scripts(zone, {:signal_maps, :spawn, {53_854, at, 25}})

      caught = fn player ->
        Enum.count(actions(zone), &match?({_, {:apply_aura, ^player, 58_770}}, &1))
      end

      assert eventually(fn -> caught.(nearer) + caught.(farther) == 7 end, 10_000),
             "caught: #{caught.(nearer)} and #{caught.(farther)} of 7"

      # Six come from the open floor or the side of him, past the nearer player or level with both. (The one that
      # starts behind them, at 1022, meets the farther player first.)
      assert caught.(nearer) >= 5, "the nearer player caught #{caught.(nearer)}"

      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^guid, 60_501}}, &1)),
             "one was spent on Trogun"

      assert script_errors(zone) == []
    end

    # A sphere goes in a straight line to Trogun at his forge (-737.08), and the floor before the forge is at -741.46
    # (WorldLocation2 40806, 40807), so it was over 3 m above the feet of a player there, and nobody caught it.
    test "a player on a sphere's way catches it also where the floor lies below its line to Trogun at the forge" do
      forge = {-16.28, -737.08, 998.57}

      # (one of the seven places a sphere starts from, and the floor under its way, 21 m before the forge)
      from = {61.09, -741.45, 977.37}
      stand = {4.75, -741.46, 992.81}

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:creature, [53_854], BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire, nil}
          ]
        )

      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})

      guid =
        eventually(
          fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 5.0), do: c.entity.guid end,
          3_000
        )

      # (he stays at the forge: the way's end does not move)
      Instance.scripts(
        zone,
        {:signal_maps, :act,
         [{:set_flags, {:spawned, :boss}, %{passive: true, stationary: true}}]}
      )

      player = join(zone, position: stand)
      Instance.scripts(zone, {:signal_maps, :spawn, {53_854, from, 25}})

      # (77 m to him, 58 m to the player, at 7 m/s)
      assert_action(zone, {:apply_aura, ^player, 58_770}, 15_000)

      assert eventually(fn -> creatures_of(zone, 53_854, forge, 200.0) == [] end, 3_000),
             "the caught sphere is gone"

      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^guid, 60_501}}, &1)),
             "it reached Trogun"

      assert script_errors(zone) == []
    end

    test "a sphere that reaches Trogun makes his next swing burst: Surge of Primal Fire 58767 (his Clobber / Smash proxy)" do
      # (no abilities: only his auto-attacks, Clobber 38793 / Smash 38794, whose proxy 58767 needs 60501 on him)
      base = spec(@trogun, abilities: [], every: 60_000, auto_attack: spec_for(@trogun).auto_attack)
      spec = %{base | phases: Enum.map(base.phases, &%{&1 | on_enter: []})}
      forge = {-24.77, -736.46, 990.32}
      {fx, fy, fz} = forge

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:map, :all, Dungeon, nil},
            {:creature, [@trogun], Encounter, spec},
            {:creature, [53_854], BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire, nil}
          ]
        )

      # (within his swing's 10 m, and out of the 2.5 m of him in which a player gets the sphere first)
      player = join(zone, position: {fx, fy, fz - 4.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 5.0), do: c.entity.guid end, 3_000)
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      # (on his other side, within its 3 m of him at once)
      Instance.scripts(zone, {:signal_maps, :spawn, {53_854, {fx, fy, fz + 2.9}, 25}})

      # (the sphere puts 60501 on him; his next swing's Surge 58767 takes it off again (its effect 80), so with the
      # player at his feet it may be gone before a look at his auras: the action and the burst are what count)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:apply_aura, ^guid, 60_501}}, &1)) end, 5_000),
             "the sphere gave no 60501: spheres #{inspect(for c <- creatures_of(zone, 53_854, forge, 50.0), do: c.entity.position)}, " <>
               "Trogun at #{inspect(Instance.get_creature(zone, guid).entity.position)}, the player at " <>
               "#{inspect(elem(Instance.get_entity(zone, player), 1).position)}, errors #{inspect(script_errors(zone), limit: 6)}, " <>
               "sphere actions #{inspect(for {"SphereOfPrimalFire", a} <- actions(zone), do: a)}"


      surges = spell_starts(58_767, [], System.monotonic_time(:millisecond) + 8_000)
      assert surges != [], "his swings did not burst (no Surge of Primal Fire 58767 in 8 s)"
    end
  end

  # Trogun's spec with one hazard ability (his JSON once had one, Inferno: a Fissure 51431 on a random player).
  defp hazard_spec(spell4_id, creature, linger_ms, every) do
    base = spec(@trogun, abilities: ["Volcanic Strike"], every: every)
    [a | _] = Enum.filter(base.abilities, &(2 in &1.phases))
    hazard = %{creature: creature, linger_ms: linger_ms, level: 25, faction: 691, damage_scale: nil, cast_at: :self}
    %{base | abilities: [%{a | index: 0, spell4_id: spell4_id, veteran_spell4_id: nil, target: :random_player, hazard: hazard, actions: []}]}
  end

  # The ServerSpellStart of Inferno (51991) the player has seen, and sees until `deadline`.
  defp plasma_casts(starts, goes, deadline) do
    receive do
      {:sent, :server_spell_start, data, _} ->
        start = BezgelorWorld.Test.SpellPacketDecode.start(data)
        plasma_casts(if(start.spell4_id == 66_608, do: MapSet.put(starts, start.server_unique_id), else: starts), goes, deadline)

      {:sent, :server_spell_go, data, _} ->
        plasma_casts(starts, [BezgelorWorld.Test.SpellPacketDecode.go(data).server_unique_id | goes], deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> {starts, goes}
    end
  end

  defp spell_starts(id, acc, deadline) do
    receive do
      {:sent, :server_spell_start, data, _} ->
        start = BezgelorWorld.Test.SpellPacketDecode.start(data)
        spell_starts(id, if(start.spell4_id == id, do: acc ++ [start], else: acc), deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> acc
    end
  end

  defp inferno_starts(acc, deadline) do
    receive do
      {:sent, :server_spell_start, data, _} ->
        start = BezgelorWorld.Test.SpellPacketDecode.start(data)
        inferno_starts(if(start.spell4_id == 51_991, do: acc ++ [start], else: acc), deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> acc
    end
  end

  defp status_of(zone, objective) do
    case public_events(zone)[161] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp lost?(zone, objective) do
    case public_events(zone)[161] do
      %{objective_states: states} -> Enum.any?(states, &(&1.id == objective and &1.status == :failed))
      _ -> false
    end
  end

  # -- the dungeon's map script -------------------------------------------------------------------

  describe "the map script" do
    defp dungeon_zone(difficulty \\ 0) do
      zone = dungeon_zone_start(difficulty)
      assert eventually(fn -> public_events(zone)[161] end, 3_000), "event 161 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"
      zone
    end

    defp dungeon_zone_start(difficulty) do
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil}, {:public_event, [161], BezgelorWorld.Scripts.RuinsOfKelVoreth.Event, nil}],
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )
    end

    test "starts the event with its briefing open; the doors stand (Act 2 closed, Drokk open, forcefield closed)" do
      zone = dungeon_zone()
      assert eventually(fn -> public_events(zone)[161] end, 3_000)
      assert eventually(fn -> Enum.any?(public_events(zone)[161].objective_states, &(&1.id == 1695 and &1.status == :active)) end, 3_000)
      doors = creatures_of(zone, 32_779, {268.81, -915.3, 296.38}, 5.0)
      assert length(doors) == 1
      assert Enum.any?(actions(zone), &match?({_, {:door, {:spawned, {:door, 34_155}}, :open}}, &1))
      assert creatures_of(zone, 54_221, {475.13, -859.40, 836.90}, 5.0) != []
      assert creatures_of(zone, 32_777, {116.54, -873.84, 94.87}, 5.0) == [], "the Blood Pit gate is not spawned"
    end

    # A community tester (retail): gold can always be had; on normal 447 and 448 (750 points) never open.
    test "the medal thresholds: 750 points lower on normal, the event's on veteran" do
      assert public_events(dungeon_zone(0))[161].thresholds == [3500, 6000, 7600]
      assert public_events(dungeon_zone(1))[161].thresholds == [4250, 6750, 8350]
    end

    # A community tester's report of retail: the optional objectives open as the dungeon goes.
    test "the optional objectives open after Grond, after Drokk and at the forges' entrance; 447 and 448 on veteran only" do
      zone = dungeon_zone()
      assert eventually(fn -> public_events(zone)[161] end, 3_000)
      status = fn id -> Enum.find_value(public_events(zone)[161].objective_states, &(&1.id == id && &1.status)) end

      for id <- [450, 456, 453, 847, 451, 461, 846, 447, 448], do: assert(status.(id) == :inactive, "#{id} waits")
      assert status.(975) == :inactive, "a hidden challenge (never drawn)"
      assert status.(845) == :active, "Deathless is drawn"

      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "grond"}})
      assert eventually(fn -> Enum.all?([450, 456, 453, 847], &(status.(&1) == :active)) end, 3_000)
      assert status.(447) == :inactive and status.(448) == :inactive and status.(451) == :inactive

      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "drokk"}})
      assert eventually(fn -> status.(451) == :active and status.(461) == :active end, 3_000)
      assert status.(846) == :inactive
      # (no Phase Blast hit until then: nobody has come near the forges' entrance)
      assert eventually(fn -> status.(847) == :succeeded end, 3_000), "Dodging the Defense is won as Drokk dies"
      assert script_state(zone, "RuinsOfKelVoreth").dodged

      player = join(zone, position: {457.0, -858.9, 815.0})
      assert eventually(fn -> status.(846) == :active end, 5_000), "the Osun elimination at the forges' entrance"
      # (a blast that hits on the way from Drokk to the forges takes nothing back)
      trigger(zone, "RuinsOfKelVoreth", :on_creature_spell, [%{guid: 1}, 36_864, [player]])
      refute MapSet.member?(script_state(zone, "RuinsOfKelVoreth").lost, 847)
      assert status.(847) == :succeeded
    end

    # A retail recording, and the client's text: "Defeat Slavemaster Drokk without anyone being hit by the exo-lab
    # defense systems".
    for {name, difficulty} <- [{"normal", 0}, {"veteran", 1}] do
      test "Dodging the Defense (847) on #{name}: a Phase Blast that hits before Drokk is dead loses it, and his death does not win it back" do
        zone = dungeon_zone(unquote(difficulty))
        player = join(zone, position: {0.0, 0.0, 0.0})
        assert eventually(fn -> public_events(zone)[161] end, 3_000)
        Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "grond"}})
        assert eventually(fn -> status_of(zone, 847) == :active end, 3_000)

        trigger(zone, "RuinsOfKelVoreth", :on_creature_spell, [%{guid: 1}, 36_864, [player]])
        assert eventually(fn -> lost?(zone, 847) end, 3_000)
        Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "drokk"}})
        assert eventually(fn -> status_of(zone, 451) == :active end, 3_000)
        assert lost?(zone, 847)
      end
    end

    # GitHub #1948: [Dungeon] Into the Flames (9446) could not be handed in. Its receiver, the Toric Antevian
    # hologram 47082, had no spawn at the receiver location (WorldLocation2 45073, in this world), only one in
    # Auroria, where its activation prerequisite (event 161's objective 1695 Active, value 1) keeps it from being used.
    test "the receiver of Into the Flames stands at its receiver location, with the briefing open" do
      {receiver, at} = Dungeon.flames_receiver()
      assert receiver in BezgelorWorld.Quest.Relations.receivers(9446)
      assert {:ok, %{worldId: 1336, position0: x, position2: z}} = BezgelorData.Store.get_world_location(45_073)
      assert_in_delta x, elem(at, 0), 0.01
      assert_in_delta z, elem(at, 2), 0.01

      zone = dungeon_zone()
      assert [_] = creatures_of(zone, receiver, at, 1.0)
      assert eventually(fn -> status_of(zone, 1695) == :active end, 3_000)
    end

    # The receiver's activation (spell 1817) is gated by prerequisite 19203: type 118, objective 1695, equal to
    # value 1 (PublicEventStatus Active, 0 Inactive, 1 Active, 2 Succeeded, 3 Failed). The briefing stays Active
    # on entry, so the activation holds; once the briefing is Succeeded it would not (designed-values.md).
    test "the briefing is Active on entry, and the receiver's activation prerequisite 19203 holds" do
      zone = dungeon_zone()
      assert eventually(fn -> status_of(zone, 1695) == :active end, 3_000), "briefing status: #{inspect(status_of(zone, 1695))}"
      assert BezgelorWorld.Spell.Prerequisite.met?(19_203, %{public_event_objectives: %{1695 => 1}})
      refute BezgelorWorld.Spell.Prerequisite.met?(19_203, %{public_event_objectives: %{1695 => 2}})
    end

    test "the cages stand in the pit from the start; one stepped into clamps (Bone Clamp 40784) and is spent; challenge 975 is lost only while Grond is engaged" do
      capture_events(~w(mechanic)a)
      zone = dungeon_zone()
      cages = Dungeon.cage_points()
      assert length(cages) == 79, "the 79 retail places of the instance data, not the fallback ring"
      [first, second | _] = cages
      # the arena's centre: 30 m and more from every cage
      player = join(zone, position: {195.4, -899.4, 225.7})
      assert eventually(fn -> public_events(zone)[161] end, 3_000)

      # before Grond: the cages are there, and one clamps without costing the challenge
      assert eventually(fn -> length(creatures_of(zone, 54_294, {195.4, -899.4, 225.7}, 120.0)) == 79 end, 3_000),
             "79 cages from the start"

      Instance.player_moved(zone, player, first, {0.0, 0.0, 0.0})
      assert_action(zone, {:apply_aura, ^player, 40_784, _}, 4_000)
      Process.sleep(1_000)
      refute lost?(zone, 975), "a cage before the fight does not lose 975"

      # (the first player is held by the clamp for 3.5 s: a second one walks into the next cage)
      other = join(zone, id: 7_702, position: {195.4, -899.4, 225.7})
      Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "grond"}})
      Instance.player_moved(zone, other, second, {0.0, 0.0, 0.0})
      assert eventually(fn -> lost?(zone, 975) end, 4_000), "975 Bone-Dancing lost"
      assert_receive {:encounter_event, :mechanic, %{mechanic: "bone_cage_player", name: "grond"}}, 2_000
      Process.sleep(1_000)
      assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^player, 40_784, _}}, &1)) == 1, "a spent cage does not clamp twice"
      assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^other, 40_784, _}}, &1)) == 1

      # the fight ends: the cages stay
      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "grond"}})
      Process.sleep(500)
      assert length(creatures_of(zone, 54_294, {195.4, -899.4, 225.7}, 120.0)) == 79
    end

    # A community tester: a Bone Cage killed them. Bone Clamp 40784's 1000% row is for fleas only (target
    # prerequisite 26328: IsCreature 33837/37200/56485 or 56485/56575 through OtherPrerequisite); a player takes the
    # 20% / 35% rows (33535, the NotEqual of the same).
    test "Bone Clamp's flea row holds for a flea, not for a player; the player rows hold for a player" do
      alias BezgelorWorld.Spell.Prerequisite
      assert Prerequisite.handled?(26_328) and Prerequisite.handled?(33_535)
      flea = %{creature_id: 33_837, type: :creature}
      player = %{type: :player}
      assert Prerequisite.met?(26_328, flea)
      refute Prerequisite.met?(26_328, player)
      # 33535 is NotEqual 16168 OR NotEqual 26327 (flags 1): a flea is in only one of the two lists, so it holds
      # for a flea as well; what matters is the player
      assert Prerequisite.met?(33_535, player)
    end

    # GitHub #2733: a flea led into a Bone Cage lived. The cage and the flea are both of faction 691, so the clamp's
    # 1000% row, meant for fleas alone, was refused as damage between friends.
    for {difficulty, flea} <- [{0, 33_837}, {1, 56_485}] do
      test "a flea (#{flea}) that gets into a Bone Cage dies" do
        zone = dungeon_zone(unquote(difficulty))
        [first | _] = Dungeon.cage_points()
        centre = {195.4, -899.4, 225.7}

        assert eventually(fn -> length(creatures_of(zone, 54_294, centre, 120.0)) == 79 end, 3_000)
        join(zone, position: centre)

        Instance.scripts(zone, {:signal_maps, :spawn, {unquote(flea), first, 25}})
        assert_action(zone, {:apply_aura, _, 40_784, _}, 4_000)

        dead? = fn -> Enum.any?(creatures_of(zone, unquote(flea), first, 20.0), &(&1.ai.state == :dead)) end
        assert eventually(dead?, 3_000), "the flea lives: #{inspect(creatures_of(zone, unquote(flea), first, 20.0), limit: 5)}"
        assert script_errors(zone) == []
      end
    end

    # GitHub #2733: kited round the pit, a flea ran home after the 40 m of an ordinary creature.
    test "a flea follows as far as Grond does" do
      zone = dungeon_zone()
      at = {195.4, -899.4, 225.7}

      for flea <- [33_837, 56_485] do
        Instance.scripts(zone, {:signal_maps, :spawn, {flea, at, 25}})
        assert eventually(fn -> creatures_of(zone, flea, at, 10.0) != [] end, 3_000)
        assert eventually(fn -> Enum.all?(creatures_of(zone, flea, at, 10.0), &(Map.get(&1, :leash_range) == 90.0)) end, 2_000)
      end

      grond = Enum.find(Instances.for_world(1336)["encounters"], &(&1["id"] == "grond"))
      assert script_of(grond)["leash_range"] == 90.0
      assert script_errors(zone) == []
    end

    # A community tester (retail): Grond comes after three of the ring's groups; the rest leave the arena over the
    # stairs and go. Their way out is the top of those stairs (a tester's /loc); one a player is fighting stays.
    test "the Blood Pit's ring stands 6 gladiators and 4 necromancers; when 445 is done the rest walk out and go" do
      # the data: the ring's spawns
      pit = for s <- Instances.for_world(1336)["spawns"], String.starts_with?(s["id"], "kv-pit-"), do: s
      count = fn name -> Enum.count(pit, &(&1["name"] == name)) end
      assert {count.("Blood Pit Gladiator"), count.("Blood Pit Necromancer"), count.("Blood Pit Slave")} == {6, 4, 18}

      # (the test zone has no instance spawns: the ring is put by the test's spawner)
      zone = dungeon_zone()
      player = join(zone, position: {195.4, -899.4, 225.7})

      for s <- pit,
          do: Instance.scripts(zone, {:signal_maps, :spawn, {s["creature_id"]["normal"], List.to_tuple(s["position"]), 25}})

      all = [51_068, 50_991 | Enum.to_list(37_119..37_127//2)]
      ring = fn ids -> Enum.flat_map(ids, &creatures_of(zone, &1, {215.0, -899.0, 230.0}, 120.0)) end
      assert eventually(fn -> length(ring.(all)) == 28 end, 3_000), "the ring: #{length(ring.(all))}"

      [fighter | _] = ring.([51_068])
      {:ok, :damaged, _} = damage(zone, fighter.entity.guid, player, 1)
      Process.sleep(300)
      calm = for c <- ring.(all), c.ai.state != :combat, do: c.entity.guid
      Instance.scripts(zone, {:signal_maps, "pit_cleared", %{}})
      Process.sleep(300)

      # (over the floor to the foot of the stairs, then up)
      walking = for {_, {:move_path, guid, [_foot, {264.21, -887.47, 292.66}], 7.0}} <- actions(zone), do: guid
      refute fighter.entity.guid in walking, "the one in a fight stays"
      assert Enum.sort(walking) == Enum.sort(calm), "all the others walk out"
      assert length(walking) >= 6 + 4 + 18 - 3
    end

    # A community tester (retail): about every 30 s a gladiator swings at his slaves; they fly back, lose health, have
    # it back at once and come in again.
    test "the show fight: a gladiator swings Mighty Swing at his slaves, they fly back and come in again" do
      # (spawned before the show starts, 3 s after the load)
      zone = dungeon_zone_start(0)
      at = {195.91, -898.33, 154.59}
      {gx, gy, gz} = at
      Instance.scripts(zone, {:signal_maps, :spawn, {51_068, at, 25}})
      for {dx, dz} <- [{0.0, 3.0}, {3.0, 0.0}, {-3.0, 0.0}],
          do: Instance.scripts(zone, {:signal_maps, :spawn, {37_119, {gx + dx, gy, gz + dz}, 25}})

      glad = eventually(fn -> with [c | _] <- creatures_of(zone, 51_068, at, 1.0), do: c.entity.guid end, 3_000)
      assert glad
      slaves = eventually(fn -> with [_, _, _] = l <- creatures_of(zone, 37_119, at, 4.0), do: Enum.map(l, & &1.entity.guid) end, 3_000)
      assert slaves

      # (the first swing comes at its own time within the first 30 s)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, ^glad, 49_913, :self, _}}, &1)) end, 32_000)
      {_, {:cast, _, _, _, opts}} = Enum.find(actions(zone), &match?({_, {:cast, ^glad, 49_913, :self, _}}, &1))
      assert Enum.sort(opts[:spared]) == Enum.sort(slaves), "the slaves are spared: only the animation"

      Process.sleep(2_300)
      flown = for {_, {:move_to, g, _, 15.0}} <- actions(zone), g in slaves, do: g
      assert Enum.sort(Enum.uniq(flown)) == Enum.sort(slaves), "they fly back"
      assert Enum.any?(actions(zone), &match?({_, {:set_health, _, {:pct, 80}}}, &1))

      Process.sleep(1_500)
      assert Enum.any?(actions(zone), &match?({_, {:set_health, _, {:pct, 100}}}, &1)), "health back at once"
      back = for {_, {:move_to, g, _, 3.0}} <- actions(zone), g in slaves, do: g
      assert Enum.sort(Enum.uniq(back)) == Enum.sort(slaves), "they come in again"
    end

    # A community tester (retail): Grond waits behind his gate from the start; when the three groups are down the gate
    # opens and he walks into the middle of the arena.
    test "Grond waits behind his gate, passive and invulnerable; when the pit is cleared the gate opens and he walks in" do
      zone = dungeon_zone()
      grond = eventually(fn -> List.first(creatures_of(zone, @grond, {271.56, -899.14, 144.38}, 5.0)) end, 3_000)
      assert grond, "Grond behind his gate: #{inspect(script_errors(zone), limit: 3)}"
      guid = grond.entity.guid
      assert %{passive: true, invulnerable: true} = Instance.get_creature(zone, guid).script_flags

      [gate] = creatures_of(zone, 32_778, {255.63, -925.33, 164.52}, 2.0)
      assert BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(gate).active_prop_id == 1_376_282
      open? = fn -> Instance.get_creature(zone, gate.entity.guid)[:door_open] == true end
      refute open?.(), "shut until the pit is cleared"

      Instance.scripts(zone, {:signal_maps, "pit_cleared", %{}})
      assert eventually(open?, 2_000), "the gate opens"
      assert Enum.any?(actions(zone), &match?({_, {:move_to, ^guid, {195.41, -899.36, 225.65}, _speed}}, &1))
      # in the middle he is an ordinary boss, 10 s later (a community tester)
      assert eventually(fn -> Instance.get_creature(zone, guid).script_flags[:passive] == false end, 13_000)
    end

    # A community tester: the cages glowed standing up; retail's lie in the ground until they spring. The model's
    # Default_Ready (151, emote 157) is the trap in the ground, Default_Birth (1334, emote 276) springs it up.
    test "a ready cage lies in the ground (held for later viewers); it springs up when it clamps, stands, and lies down again" do
      zone = dungeon_zone()
      [first | _] = Dungeon.cage_points()
      player = join(zone, position: {195.4, -899.4, 225.7})
      assert eventually(fn -> creatures_of(zone, 54_294, first, 1.0) != [] end, 3_000)
      [%{entity: %{guid: cage}}] = creatures_of(zone, 54_294, first, 1.0)
      held = fn -> Map.get(Instance.get_creature(zone, cage), :held_stand) end

      assert eventually(fn -> held.() == {7, 157} end, 2_000), "in the ground: #{inspect(held.())}"
      # a player's attacks pass it by (a community tester: player damage sprang the traps)
      refute BezgelorWorld.Spell.Unit.attackable?(BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, cage)))
      # a player who comes into view later is sent the pose with the unit
      packets = BezgelorProtocol.CreatureView.packets_for(Instance.get_creature(zone, cage))
      assert Enum.any?(packets, &match?({:server_entity_stand_state, _}, &1)), "late viewers: #{inspect(Enum.map(packets, &elem(&1, 0)))}"

      Instance.player_moved(zone, player, first, {0.0, 0.0, 0.0})
      assert_action(zone, {:apply_aura, ^player, 40_784, _}, 4_000)
      assert held.() == {7, 276}, "springs up: #{inspect(held.())}"
      assert eventually(fn -> held.() == {3, 0} end, 3_000), "stands: #{inspect(held.())}"

      # a reset makes it ready: back in the ground
      Instance.player_moved(zone, player, {195.4, -899.4, 225.7}, {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "grond"}})
      assert eventually(fn -> held.() == {7, 157} end, 2_000), "back in the ground: #{inspect(held.())}"
    end

    # The Act 2 gate (Creature2 32779, CreationType 4, display group 24113: no model) stands in for a door the
    # client draws itself: the PRP_Door_Osun_A_000 prop 1382663 of the map's area files, the arena's north-east
    # door, where the stairs up to the rest of the dungeon start. A door unit with no ActivePropId leaves that
    # prop in its own shut state whatever the unit says: the gate stayed shut after Grond (issue 1257).
    test "a real kill of Grond opens the Act 2 gate, which stands on the map's door prop" do
      act2_prop = 1_382_663
      act2_at = {268.81, -915.3, 296.38}

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:map, :all, Dungeon, nil},
            {:public_event, [161], BezgelorWorld.Scripts.RuinsOfKelVoreth.Event, nil},
            {:creature, [@grond], Encounter, spec(@grond, abilities: [])}
          ],
          instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
        )

      assert eventually(fn -> public_events(zone)[161] end, 3_000)
      player = join(zone, position: {199.0, -899.36, 225.65})

      gate = eventually(fn -> List.first(creatures_of(zone, 32_779, act2_at, 1.0)) end, 3_000)
      assert gate, "the Act 2 gate stands on its prop: #{inspect(Enum.map(creatures_of(zone, 32_779, act2_at, 2_000.0), & &1.entity.position))}"
      create = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(gate)
      assert create.entity_type == BezgelorProtocol.Packets.World.ServerEntityCreate.door_type()
      assert create.active_prop_id == act2_prop
      open? = fn -> Instance.get_creature(zone, gate.entity.guid)[:door_open] == true end
      refute open?.(), "shut until Grond is down"

      Instance.scripts(zone, {:signal_maps, :spawn, {@grond, {195.41, -899.36, 225.65}, 25}})
      grond = eventually(fn -> with [c | _] <- creatures_of(zone, @grond, {195.41, -899.36, 225.65}, 5.0), do: c.entity.guid end, 3_000)
      assert grond, "Grond did not spawn: #{inspect(script_errors(zone), limit: 3)}"
      {:ok, :damaged, _} = damage(zone, grond, player, 1)
      refute open?.()

      c = Instance.get_creature(zone, grond)
      {:ok, :killed, _} = damage(zone, grond, player, c.entity.health + 10)
      assert eventually(open?, 3_000), "the Act 2 gate did not open after Grond's death"
    end

    test "a player's death loses Deathless in the Dungeon (845), once" do
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      refute lost?(zone, 845)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 845) end, 3_000), "845 lost"
      assert eventually(fn -> script_state(zone, "RuinsOfKelVoreth").deaths == 1 end, 2_000)
    end

    test "Trogun down: the event completes, the timer bonus holds in time, the medal and instance.completed carry the points" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "trogun"}})

      assert eventually(fn -> public_events(zone)[161].status == :success end, 5_000), "the event did not complete"
      assert eventually(fn -> status_of(zone, 3_202) == :succeeded end, 2_000), "timer bonus"
      assert eventually(fn -> status_of(zone, 449) == :succeeded end, 2_000), "Trogun's objective"
      assert_receive {:event, :instance_completed, %{world_id: _, medal: medal, medal_points: points, deaths: 0, outcome: "success"}}, 5_000
      assert points >= 1500 + 2500 and medal in 0..3
    end

    test "Trogun's essence on the boss, a hit by the exo-lab defenses and by Homing Barrage lose their challenges" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})
      assert eventually(fn -> public_events(zone)[161] end, 3_000)

      Instance.scripts(zone, {:signal_maps, "trogun_stack", nil})
      assert eventually(fn -> lost?(zone, 977) end, 3_000)

      # Drokk engaged: the door behind the group closes; Homing Barrage (a hazard creature's hit) loses 976
      Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "drokk"}})
      assert_action(zone, {:door, {:spawned, {:door, 34_155}}, :close})
      # (the walls round his floor rise: a community tester, retail)
      assert_action(zone, {:door, {:spawned, :drokk_walls}, :close})
      Instance.scripts(zone, {:signal_maps, :spawn, {56_572, {5.0, 0.0, 0.0}, 25}})
      hazard = eventually(fn -> with [c | _] <- creatures_of(zone, 56_572, {5.0, 0.0, 0.0}, 3.0), do: c.entity.guid end, 3_000)
      refute lost?(zone, 976)
      trigger(zone, "RuinsOfKelVoreth", :on_creature_spell, [%{guid: hazard}, 39_342, [player]])
      assert eventually(fn -> lost?(zone, 976) end, 3_000), "976 lost"
      refute lost?(zone, 847)

      # a blast aimed by the map script hits: 847
      # (10 m up: a beam stays on the floor under its blaster)
      Instance.scripts(zone, {:signal_maps, :spawn, {33_090, {8.0, 10.0, 0.0}, 25}})
      [%{entity: %{guid: blaster}}] = eventually(fn -> creatures_of(zone, 33_090, {8.0, 10.0, 0.0}, 3.0) end, 3_000)
      # (each blaster on its own rhythm: one first seen waits its own pause; here it is ready at once)
      assert eventually(fn -> MapSet.member?(script_state(zone, "RuinsOfKelVoreth")[:blasters] || MapSet.new(), blaster) end, 3_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:blast_ready, blaster}, nil])
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:blast, nil])
      # (it falls within 8 m of the player, not always on him)
      blast = eventually(fn -> Enum.find(creatures_of(zone, 56_572, {0.0, 0.0, 0.0}, 9.0), &(&1.entity.guid != hazard)) end, 3_000)
      assert blast, "a blast was aimed at the player"
      # (while on, the beam goes after the player near it: a community tester's retail video)
      beam = blast.entity.guid
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:blast_follow, nil])
      assert_action(zone, {:move_to, ^beam, _, 3.0}, 2_000)
      # (the blaster casts Phase Blast at it: the telegraph lies on the beam, the client draws the beam from the orb)
      # (its telegraph follows the beam at each pulse: placed once, the later pulses struck the beam's first spot)
      assert_action(zone, {:cast, ^blaster, 36_864, ^beam, [follow_target: true, max_height: 5.0]}, 2_000)
      # (with the instance's difficulty on the blaster: Phase Blast's damage rows ask for it)
      assert_action(zone, {:set_flags, ^blaster, %{difficulty: 0}}, 2_000)
      trigger(zone, "RuinsOfKelVoreth", :on_creature_spell, [%{guid: blast.entity.guid}, 36_864, [player]])
      assert eventually(fn -> lost?(zone, 847) end, 3_000), "847 lost"

      # Drokk down: the forcefield opens
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "drokk"}})
      assert_action(zone, {:door, {:spawned, {:door, 54_221}}, :open})
    end

    # (a community tester, retail: Enslave's units tether the players; the tether's rows name the unit)
    test "an Enslavement Unit tethers the players nearest to it, itself the anchor" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [35_418], BezgelorWorld.Scripts.RuinsOfKelVoreth.EnslavementUnit, nil}])
      player = join(zone, position: {0.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {35_418, {2.0, 0.0, 0.0}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {35_418, {30.0, 0.0, 0.0}, 25}})
      assert eventually(fn -> length(creatures_of(zone, 35_418, {15.0, 0.0, 0.0}, 20.0)) == 2 end, 3_000)
      # (from an Enslave Invis Unit it places, anchored on itself: Proxy 39274 despawns its caster)
      assert_action(zone, {:spawn, 35_535, _, _}, 2_000)
      assert_action(zone, {:apply_aura, ^player, 39_274, {:spawned, {:enslaver, _}}, [origin: :self]}, 2_000)
      Process.sleep(500)
      # (only the nearer unit holds the player)
      assert Enum.count(actions(zone), &match?({_, {:apply_aura, ^player, 39_274, _, _}}, &1)) == 1
      # (killing the far unit frees nobody: a unit frees only whom it holds; a community tester, retail)
      [%{entity: %{guid: far} = e}] = creatures_of(zone, 35_418, {30.0, 0.0, 0.0}, 1.0)
      {:ok, :killed, _} = damage(zone, far, player, e.health + 10)
      Process.sleep(300)
      refute Enum.any?(actions(zone), &match?({_, {:remove_aura, ^player, 39_274}}, &1))
      # (killing the one that holds the player frees them)
      [%{entity: %{guid: near} = n}] = creatures_of(zone, 35_418, {2.0, 0.0, 0.0}, 1.0)
      {:ok, :killed, _} = damage(zone, near, player, n.health + 10)
      assert_action(zone, {:remove_aura, ^player, 39_274}, 2_000)
    end

    # (upstream review: a reset despawns the Enslavement Units, which do not die, so nothing freed the player they held
    # and the tether ran out its own 45 s)
    test "Drokk's reset frees the players his Enslavement Units still hold" do
      zone =
        start_zone(
          scripts: [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil},
                    {:creature, [35_418], BezgelorWorld.Scripts.RuinsOfKelVoreth.EnslavementUnit, nil}],
          instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
        )

      player = join(zone, position: {595.6, -882.83, 914.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {35_418, {597.6, -882.83, 914.0}, 25}})
      assert_action(zone, {:apply_aura, ^player, 39_274, {:spawned, {:enslaver, _}}, [origin: :self]}, 3_000)
      Process.sleep(300)

      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "drokk"}})
      assert_action(zone, {:remove_aura, ^player, 39_274}, 2_000)
    end

    # (a community tester, retail: the Augmentor and its Slaver are linked, about 38 m apart)
    test "an Enslaved Augmentor and its Mechano Slaver pull together" do
      zone = dungeon_zone()
      player = join(zone, position: {628.0, -863.0, 612.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {37_113, {647.55, -863.08, 612.79}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_547, {609.72, -863.09, 611.53}, 25}})
      [%{entity: %{guid: augmentor}}] = eventually(fn -> creatures_of(zone, 37_113, {647.55, -863.08, 612.79}, 1.0) end, 3_000)
      [%{entity: %{guid: slaver}}] = eventually(fn -> creatures_of(zone, 32_547, {609.72, -863.09, 611.53}, 1.0) end, 3_000)
      {:ok, :damaged, _} = damage(zone, augmentor, player, 1)
      assert_action(zone, {:engage, ^slaver, ^player}, 3_000)
      assert eventually(fn -> Instance.get_creature(zone, slaver).ai.state == :combat end, 2_000)
    end

    # A Tier 8 Geist (55895) takes 75% of its Esper's threat and the Augmentor turns to it.
    test "the linked Slaver joins on the tank, not on the Geist the Augmentor fights" do
      zone = dungeon_zone()
      player = join(zone, position: {640.0, -863.0, 612.0}, character: [level: 50, class: 3])
      Instance.scripts(zone, {:signal_maps, :spawn, {37_113, {647.55, -863.08, 612.79}, 25}})
      [%{entity: %{guid: augmentor}}] = eventually(fn -> creatures_of(zone, 37_113, {647.55, -863.08, 612.79}, 1.0) end, 3_000)
      :ok = Instance.update_creature(zone, augmentor, &put_in(&1.entity, %{&1.entity | health: 1_000_000_000, max_health: 1_000_000_000}))
      {:ok, :damaged, _} = damage(zone, augmentor, player, 200_000)
      :ok = BezgelorWorld.CombatCase.cast(zone, player, {:spell4, 55_895})
      target = fn -> Instance.get_creature(zone, augmentor).ai.target_guid end
      assert eventually(fn -> target.() not in [nil, player] end, 3_000), "the Augmentor does not turn to the Geist"
      geist = target.()
      assert %{spawn_def: %{pet: _}} = Instance.get_creature(zone, geist)

      # The pairs are found once both stand: the Slaver comes now, idle, and the next look links the two.
      Instance.scripts(zone, {:signal_maps, :spawn, {32_547, {609.72, -863.09, 611.53}, 25}})
      assert_action(zone, {:engage, _, _}, 3_000)
      engaged = for {_, {:engage, _, on}} <- actions(zone), uniq: true, do: on
      assert engaged == [player], "the Slaver joins on #{inspect(engaged)}, the Geist is #{geist}"
    end

    # (a community tester, retail: the Beastmaster and his hounds, the whole group, pull together)
    test "a pack of the instance data pulls together: the hounds join when their Beastmaster is attacked" do
      zone = dungeon_zone()
      player = join(zone, position: {280.0, -814.95, 760.0})
      # (kv-forge-12 at its places in the instance data)
      Instance.scripts(zone, {:signal_maps, :spawn, {32_606, {280.69, -814.96, 729.08}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_727, {279.0, -814.96, 730.15}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_727, {282.38, -814.96, 728.01}, 25}})
      [%{entity: %{guid: master}}] = eventually(fn -> creatures_of(zone, 32_606, {280.69, -814.96, 729.08}, 0.5) end, 3_000)
      hounds = eventually(fn -> with([_, _] = h <- creatures_of(zone, 32_727, {280.69, -814.96, 729.08}, 3.0), do: h) end, 3_000)
      {:ok, :damaged, _} = damage(zone, master, player, 1)

      for %{entity: %{guid: hound}} <- hounds do
        assert_action(zone, {:engage, ^hound, ^player}, 3_000)
        assert eventually(fn -> Instance.get_creature(zone, hound).ai.state == :combat end, 2_000)
      end
    end

    # (a community tester, retail: the Darkwitch and Battlesworn places are always the same, which of the two stands
    # on one is chance)
    test "a Darkwitch or Battlesworn place takes one of the two by lot, at the same place and facing" do
      zone = dungeon_zone()
      join(zone, position: {223.7, -799.23, 790.0})
      at = {223.7, -799.23, 747.69}
      Instance.scripts(zone, {:signal_maps, :spawn, {32_618, at, 25}})
      eventually(fn -> creatures_of(zone, 32_618, at, 0.5) end, 3_000)

      kinds =
        for _ <- 1..16 do
          trigger(zone, "RuinsOfKelVoreth", :on_timer, [:casters_roll, nil])
          Process.sleep(100)
          [%{entity: e}] = Enum.flat_map([32_618, 32_555], &creatures_of(zone, &1, at, 0.5))
          e.creature_id
        end

      assert Enum.sort(Enum.uniq(kinds)) == [32_555, 32_618], "both stood there: #{inspect(kinds)}"
    end

    # A community tester's report of retail (normal): at 80 % and at 50 % Drokk walks to his gate and is gone; the
    # Bombshells fly out of it to a grid with no free spot, he is back when the last is gone; the constructs come out
    # one by one, each called on a player; below 50 % three Bombshells fly to players; phase 3's first wave goes on
    # until a player is in melee range.
    test "Drokk's stages on normal: his gate, the Bombshell grid, the constructs one by one, the waves" do
      zone = dungeon_zone()
      gate = {596.75, -882.83, 986.50}
      player = join(zone, position: {596.0, -882.83, 930.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, {596.0, -882.83, 960.0}, 25}})
      assert eventually(fn -> creatures_of(zone, @drokk, {596.0, -882.83, 960.0}, 1.0) != [] end, 3_000)

      Instance.scripts(zone, {:signal_maps, "drokk_away", %{"boss" => "bombs"}})
      assert_action(zone, {:move_to, _, ^gate, 7.0}, 2_000)
      drokk = Enum.find_value(actions(zone), fn {_, {:move_to, guid, ^gate, 7.0}} -> guid; _ -> nil end)
      assert_action(zone, {:set_flags, ^drokk, %{stationary: false, vanished: true}})
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:drokk_gone, "bombs"}, nil])
      assert_action(zone, {:hide_from, :players, ^drokk}, 2_000)
      # (the grid: no gap once their 16 m circles are out)
      spots = Dungeon.bomb_spots()
      assert length(spots) > 10
      assert {596.4, -882.83, 973.97} in spots, "the tester's first Bombshell"

      for x <- 550..640//5, z <- 875..960//5, :math.sqrt((x - 595.6) ** 2 + (z - 914.0) ** 2) <= 50 do
        assert Enum.any?(spots, fn {sx, _, sz} -> :math.sqrt((sx - x) ** 2 + (sz - z) ** 2) <= 16.0 end), "#{x}/#{z} is covered"
      end

      bombs = fn -> Enum.count(actions(zone), &match?({_, {:spawn, 35_538, ^gate, _}}, &1)) end
      assert eventually(fn -> bombs.() == length(spots) end, 3_000), "one for each place, out of the gate"
      # (each of the grid gives experience, once in a run)
      grid = length(spots)
      assert Enum.all?(for({_, {:spawn, 35_538, ^gate, opts}} <- actions(zone), do: opts.experience == grid))
      # (and who fights one takes part in his fight, as with the constructs)
      assert Enum.all?(for({_, {:spawn, 35_538, ^gate, opts}} <- actions(zone), do: opts.fight_of == drokk))
      # he comes back when the last is gone: phase 3
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:drokk_bombs_done, nil])
      assert_action(zone, {:signal, {:creature_id, @drokk}, :phase, "3"}, 2_000)

      # phase 3: he is back; the first wave is cast through, then one after another until he takes damage, then one
      # every 25 s
      Instance.scripts(zone, {:signal_maps, "drokk_back", %{"boss" => "waves"}})
      assert_action(zone, {:show_to, :players, ^drokk}, 2_000)
      assert_action(zone, {:set_flags, ^drokk, %{vanished: false}})
      waves = fn -> Enum.count(actions(zone), &match?({_, {:cast, ^drokk, 59_041, ^drokk}}, &1)) end
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:drokk_wave, 0}, nil])
      assert eventually(fn -> waves.() == 1 end, 3_000), "the first wave"
      # (unhurt: the next one when it is over, not before: a wave he has begun he finishes)
      assert eventually(fn -> waves.() == 2 end, 6_000),
             "unhurt, he casts on: " <>
               inspect(%{
                 health: Instance.get_creature(zone, drokk).entity.health,
                 state: with(%{} = m <- script_state(zone, "RuinsOfKelVoreth"), do: Map.take(m, [:wave_health, :wave_chain, :drokk_stage])),
                 timers: for({_, {:timer, {:drokk_wave, _}, _} = t} <- actions(zone), do: t),
                 casts: for({_, {:cast, ^drokk, _, _} = c} <- actions(zone), do: c)
               })
      # (hurt: no wave more in the chain, the next in 25 s)
      {:ok, _, _} = damage(zone, drokk, player, 1)
      assert_action(zone, {:timer, {:drokk_wave, 1}, 25_000}, 6_000)
      # (by his caster's casts, not the script's action log: that keeps only the last 100 actions, and the polls of the
      # map script roll the older waves out of it within seconds)
      wave_casts = fn ->
        state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
        pending = (state.creature_casters[drokk] || %{pending: %{}}).pending
        for {key, %{spell4: %{id: 59_041}}} <- pending, into: MapSet.new(), do: key
      end

      before = wave_casts.()

      new_waves =
        Enum.reduce(1..20, MapSet.new(), fn _, seen ->
          Process.sleep(200)
          MapSet.union(seen, MapSet.difference(wave_casts.(), before))
        end)

      assert MapSet.size(new_waves) == 0, "hurt, he stops"
      # 50 %: gone again; the constructs come out one by one, each called on a player
      Instance.scripts(zone, {:signal_maps, "drokk_away", %{"boss" => "constructs"}})
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:drokk_gone, "constructs"}, nil])
      assert_action(zone, {:timer, {:drokk_construct, 9}, 45_000}, 2_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:drokk_construct, 0}, nil])
      assert eventually(fn -> creatures_of(zone, 35_424, gate, 5.0) != [] end, 3_000), "a construct out of the gate"
      assert [%{spawn_def: %{experience: 10, fight_of: ^drokk}} | _] = creatures_of(zone, 35_424, gate, 5.0)
      assert_action(zone, {:cast, {:spawned, {:drokk_construct, 0}}, 63_237, ^player}, 2_000)
      # (the warning with the player's name: "A tracking beacon has been attached to $(Beacon_Target.name)!")
      assert_action(
        zone,
        {:packet, :players, %BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow{text_id: 318_681, panel_type: 6, actors: [%{unit_id: ^player, token: "Beacon_Target"}]}},
        2_000
      )
      assert_action(zone, {:fixate, {:spawned, {:drokk_construct, 0}}, ^player, 120_000})

      # below 50 %: three Bombshells, each to a player
      Instance.scripts(zone, {:signal_maps, "drokk_back", %{"boss" => "bombs"}})
      # (and the waves again, as in phase 3: a community tester, in game)
      assert_action(zone, {:timer, {:drokk_wave, 0}, 500}, 2_000)
      Instance.scripts(zone, {:signal_maps, "drokk_bombs", %{}})
      # (the script log keeps the latest 100 actions, and the waves' timers have pushed the grid's out: these are
      # counted by where they fly)
      at_player = fn -> Enum.count(actions(zone), &match?({_, {:spawn, 35_538, ^gate, %{experience: false, script_data: %{to: {596.0, _, 930.0}}}}}, &1)) end
      assert eventually(fn -> at_player.() == 3 end, 3_000), "three Bombshells, to the player"

      # a reset takes it all away
      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "drokk"}})
      assert eventually(fn -> creatures_of(zone, 35_424, gate, 200.0) == [] end, 3_000)
    end

    # A community tester (in game): the Beastmaster walks about 10 m ahead of his hounds; with a delay on his path they
    # met him at each end of a back-and-forth walk and went along beside him.
    # A community tester's retail notes and /loc (2026-12-18/19): the opening's three waves (4 + 4 + 2), the four inner
    # Fissures gone after it, a Fissure where each Volcanic Strike lands, Forgemaster's Call's 7 + 3 spheres, the
    # forge stage with only the first wave.
    test "Trogun's floor: the opening's Fissure waves, Volcanic Strike's Fissure, the Call's spheres, the forge stage" do
      zone = dungeon_zone()
      forge = {-16.28, -737.08, 998.57}

      # (out of his aggro reach: he stands at the forge for the whole test, as its places are measured from there)
      _player = join(zone, position: {-60.0, -737.08, 1_040.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})
      trogun = eventually(fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 1.0), do: c.entity.guid end, 3_000)
      fissures = fn -> Map.get(script_state(zone, "RuinsOfKelVoreth"), :fissures, %{}) end
      spots = fn -> fissures.() |> Map.values() |> Enum.map(fn %{at: {x, _, z}} -> {x, z} end) |> Enum.sort() end
      standing = fn id -> length(creatures_of(zone, id, {12.0, -741.5, 960.0}, 200.0)) end

      # (the script's own waves and strike are held: this test fires them by hand, and on a slow machine a real one came
      # after the forge stage had cleared the floor)
      hold_timers(zone, script(zone, "RuinsOfKelVoreth").id, 1_500)

      # the opening: the waves break open 3.0, 7.4 and 11.5 s in, each Fissure's Inferno 1.5 s long
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert_action(zone, {:timer, {:trogun_wave, 1}, 1_500, _}, 2_000)
      assert_action(zone, {:timer, {:trogun_wave, 2}, 5_900, _})
      assert_action(zone, {:timer, {:trogun_wave, 3}, 10_000, _})
      assert_action(zone, {:timer, :trogun_weapon_done, 17_600, _})
      # Rock Show (52521, the 32 m knockback every 0.5 s) from an unseen unit at the forge, 700 ms in
      assert_action(zone, {:timer, :rock_show, 700, _})
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:rock_show, @pull])
      assert_action(zone, {:cast, {:spawned, :rock_show}, 52_521, :self}, 1_000)
      # the serpent heads breathe through it
      assert eventually(fn -> standing.(52_572) == 2 end, 2_000), "the serpent heads"

      for w <- 1..3, do: trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:trogun_wave, w}, @pull])
      assert_action(zone, {:timer, {:fissure_burn, _}, 1_700})

      all = [{-1.0, 921.0}, {-13.0, 972.0}, {49.0, 973.0}, {4.0, 990.0}, {-22.0, 925.0}, {32.0, 1004.0}, {-6.0, 946.0},
             {28.0, 981.0}, {21.0, 953.0}, {33.0, 940.0}]
      inner = [{-6.0, 946.0}, {28.0, 981.0}, {21.0, 953.0}, {33.0, 940.0}]
      assert eventually(fn -> spots.() == Enum.sort(all) end, 2_000), inspect(spots.())
      assert eventually(fn -> standing.(51_431) == 10 end, 2_000), "ten Fissures"
      assert_action(zone, {:cast, {:spawned, {:fissure, _}}, 51_991, :self, [skip_proxies: [52_014]]}, 1_000)
      # (a wave's Fissure burns on as a field once its eruption's cast is done, 1.7 s after it spawns; held, so fired here)
      {burning, _} = Enum.find(fissures.(), fn {_, %{at: {x, _, z}}} -> {x, z} == hd(all) end)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:fissure_burn, burning}, nil])
      assert_action(zone, {:cast, {:spawned, {:fissure, ^burning}}, 52_014, :self, [field: true]}, 1_000)

      # the opening is over: the inner four go, and so do the heads
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:trogun_weapon_done, @pull])
      outer = Enum.sort(all -- inner)
      assert eventually(fn -> spots.() == outer end, 2_000), inspect(spots.())
      assert eventually(fn -> standing.(51_431) == 6 and standing.(52_572) == 0 end, 2_000)

      # Volcanic Strike: its circle lies 7 m in front of him; it leaves a Fissure there
      Instance.scripts(zone, {:signal_maps, "trogun_volcanic", %{}})

      {^trogun, at} =
        eventually(fn -> Map.get(script_state(zone, "RuinsOfKelVoreth"), :volcanic) end, 2_000)

      assert_in_delta flat(at, forge), 7.0, 0.01
      # (another creature's cast, or another spell of his, does not land it)
      trigger(zone, "RuinsOfKelVoreth", :on_creature_cast_completed, [
        %{guid: trogun + 1},
        51_970,
        []
      ])

      trigger(zone, "RuinsOfKelVoreth", :on_creature_cast_completed, [%{guid: trogun}, 52_512, []])

      assert map_size(fissures.()) == 6

      trigger(zone, "RuinsOfKelVoreth", :on_creature_cast_completed, [%{guid: trogun}, 51_970, []])
      assert eventually(fn -> map_size(fissures.()) == 7 end, 2_000)
      assert flat_near?(spots.(), at)
      # (it burns as a field from the start: the strike was the eruption)
      struck = fissures.() |> Map.keys() |> Enum.max()
      assert_action(zone, {:cast, {:spawned, {:fissure, ^struck}}, 52_014, :self, [field: true]}, 3_000)

      # Forgemaster's Call: seven spheres at their places and three out of the Fissures farthest from him
      laid = Enum.map(fissures.(), fn {_, %{at: p}} -> p end)
      far = laid |> Enum.sort_by(&(-flat(&1, forge))) |> Enum.take(3)
      Instance.scripts(zone, {:signal_maps, "trogun_call", %{}})
      assert eventually(fn -> standing.(53_854) == 10 end, 2_000), "ten spheres"
      assert eventually(fn -> map_size(fissures.()) == 4 end, 2_000)
      left = Enum.map(fissures.(), fn {_, %{at: p}} -> p end)
      assert Enum.all?(far, &(&1 not in left)), "the farthest went: #{inspect(far)} / #{inspect(left)}"
      assert eventually(fn -> standing.(51_431) == 4 end, 2_000)

      # the forge stage: he walks back first and casts Exanite Weapon only there; every Fissure goes, only the first
      # wave breaks open again, and phase 4 comes when the cast is over
      # (he stands at the forge here: the timer comes at once; the fireballs fill the action log, so the cast is read
      # off the wire)
      flush()
      Instance.scripts(zone, {:signal_maps, "trogun_forge", %{}})
      await_spell_start(38_802)
      assert eventually(fn -> fissures.() == %{} end, 2_000)
      assert eventually(fn -> standing.(51_431) == 0 end, 2_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:trogun_wave, 1}, @pull])
      assert eventually(fn -> spots.() == Enum.sort(Enum.take(all, 4)) end, 2_000), inspect(spots.())

      # a reset clears his floor
      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "trogun"}})
      assert eventually(fn -> fissures.() == %{} and standing.(51_431) == 0 and standing.(53_854) == 0 end, 2_000)
      refute script_state(zone, "RuinsOfKelVoreth").trogun_on
    end

    # GitHub #3124: the Fissure came 2 s after the strike began, whether it landed or not.
    test "Volcanic Strike leaves its Fissure when it lands" do
      {zone, _player, trogun, at} = volcanic_strike()
      assert eventually(fn -> not striking?(zone, trogun) end, 5_000)

      assert eventually(fn -> flat_near?(fissure_spots(zone), at) end, 2_000),
             inspect(fissure_spots(zone))

      assert script_errors(zone) == []
    end

    test "an interrupted Volcanic Strike leaves no Fissure" do
      {zone, player, trogun, at} = volcanic_strike()

      # the Warrior's Kick (Knockdown), with no interrupt armor in its way
      Instance.cast_spell(zone, player, %{
        spell4_base_id: 38_017,
        target_id: trogun,
        client_cast_id: 1
      })

      assert eventually(fn -> not striking?(zone, trogun) end, 1_200),
             "the Kick did not stop the strike"

      # (past the moment it would have landed)
      collect_packets_for(3_000)
      refute flat_near?(fissure_spots(zone), at), inspect(fissure_spots(zone))
      assert script_errors(zone) == []
    end

    # Trogun begins a Volcanic Strike at a player three metres in front of him, in the first phase after the opening.
    defp volcanic_strike do
      base = spec(@trogun, abilities: ["Volcanic Strike"], first: 150, every: 60_000)
      spec = %{base | interrupt_armor: 0, phases: Enum.map(base.phases, &%{&1 | on_enter: []})}

      zone =
        start_zone(
          scripts: [
            {:map, :all, Spawner, nil},
            {:map, :all, Dungeon, nil},
            {:creature, [@trogun], Encounter, spec}
          ]
        )

      # (north of the opening's own Fissures; the player looks along -Z, at him)
      place = {200.0, -741.5, 700.0}
      player = join(zone, position: {200.0, -741.5, 703.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, place, 25}})

      trogun =
        eventually(
          fn -> with [c | _] <- creatures_of(zone, @trogun, place, 1.0), do: c.entity.guid end,
          3_000
        )

      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      pull({zone, player, trogun})
      trigger(zone, "Forgemaster Trogun", :on_signal, [:phase, 2])

      strike =
        eventually(fn -> Map.get(script_state(zone, "RuinsOfKelVoreth"), :volcanic) end, 4_000)

      assert {^trogun, at} = strike
      assert eventually(fn -> striking?(zone, trogun) end, 500)
      {zone, player, trogun, at}
    end

    defp striking?({world_id, instance_id}, guid) do
      case :sys.get_state(Instance.via_tuple(world_id, instance_id)).creature_casters[guid] do
        %{pending: pending} -> Enum.any?(pending, fn {_, cast} -> cast.spell4.id == 51_970 end)
        _ -> false
      end
    end

    defp fissure_spots(zone) do
      for {_, %{at: {x, _, z}}} <- Map.get(script_state(zone, "RuinsOfKelVoreth"), :fissures, %{}),
          do: {x, z}
    end

    defp flat_near?(spots, {x, _, z}),
      do: Enum.any?(spots, fn {a, b} -> :math.sqrt((a - x) ** 2 + (b - z) ** 2) < 1.0 end)

    # (upstream review: a wipe while he walked to the forge, and Exanite Weapon still came 2.5 s after the reset; a quick
    # second pull took the old pull's waves too)
    test "a reset ends Trogun's pull: the old pull's forge walk and waves do nothing in the next" do
      zone = dungeon_zone()
      away = {11.38, -741.46, 954.16}
      _player = join(zone, position: {-60.0, -737.08, 1_040.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, away, 25}})
      trogun = eventually(fn -> with [c | _] <- creatures_of(zone, @trogun, away, 1.0), do: c.entity.guid end, 3_000)
      fissures = fn -> Map.get(script_state(zone, "RuinsOfKelVoreth"), :fissures, %{}) end
      # (held, as above: the new pull's own waves would come between the old one's, fired by hand, and the look)
      hold_timers(zone, script(zone, "RuinsOfKelVoreth").id, 1_500)
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert eventually(fn -> script_state(zone, "RuinsOfKelVoreth")[:trogun_on] end, 2_000)

      # at 50 % he walks back to the forge; the group wipes on his way
      Instance.scripts(zone, {:signal_maps, "trogun_forge", %{}})
      assert_action(zone, {:timer, {:trogun_at_forge, ^trogun}, _, @pull}, 2_000)
      Instance.scripts(zone, {:signal_maps, "boss_reset", %{"boss" => "trogun"}})
      assert eventually(fn -> script_state(zone, "RuinsOfKelVoreth")[:trogun_on] == false end, 2_000)
      flush()

      # his arrival timer of the old pull: no Exanite Weapon, no blades, no phase 4
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:trogun_at_forge, trogun}, @pull])
      Process.sleep(300)
      refute Enum.any?(actions(zone), &match?({_, {:cast, ^trogun, 38_802, :self}}, &1)), "Exanite Weapon after the reset"
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:shard_wave, _}, _, _}}, &1)), "blades after the reset"

      # a fresh pull: the old pull's waves and its end of the opening do nothing, its own do
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert_action(zone, {:timer, {:trogun_wave, 1}, 1_500, {:trogun_pull, 1}}, 2_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:trogun_wave, 1}, @pull])
      Process.sleep(300)
      assert fissures.() == %{}, "an old wave broke open: #{inspect(fissures.())}"
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:trogun_wave, 1}, {:trogun_pull, 1}])
      assert eventually(fn -> map_size(fissures.()) == 4 end, 2_000), inspect(fissures.())
    end

    # (retail footage of a community tester: ten blades a wave, straight lanes from the forge, one wave every 0.45 s,
    # 75.5 m in 3.65 s; the whole wave turned by one random amount, the lanes evenly spaced)
    test "the forge stage's Exanite Shards: ten blades a wave in a fan from the forge, straight, 20.7 m/s, Trogun's numbers" do
      zone = dungeon_zone()
      forge = {-16.28, -737.08, 998.57}
      _player = join(zone, position: {-60.0, -737.08, 1_040.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {@trogun, forge, 25}})
      trogun = eventually(fn -> with [c | _] <- creatures_of(zone, @trogun, forge, 1.0), do: c.entity.guid end, 3_000)
      # (the opening starts his fight: the waves come only while it goes on)
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert_action(zone, {:timer, :trogun_weapon_done, 17_600, _}, 2_000)

      blades = fn w ->
        for {_, {:spawn, 51_370, _, %{tag: {:shard, ^w, i}} = opts}} <- actions(zone), into: %{}, do: {i, opts}
      end

      paths = fn w ->
        for {_, {:move_path, {:spawned, {:shard, ^w, i}}, path, speed}} <- actions(zone), into: %{}, do: {i, {path, speed}}
      end

      # (the script log keeps only the last 100 actions and a wave is 50: each wave is read as soon as it is out)
      waves =
        for w <- [0, 1], into: %{} do
          trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:shard_wave, w}, @pull])
          assert eventually(fn -> map_size(blades.(w)) == 10 and map_size(paths.(w)) == 10 end, 2_000), "wave #{w}: ten blades"
          {w, {blades.(w), paths.(w)}}
        end

      for {_w, {spawns, wave_paths}} <- waves do
        # they cast with Trogun's offense (spawn option stats_of), seen at 1.5 times
        assert Enum.all?(spawns, fn {_, o} -> o[:stats_of] == trogun and o[:scale] == 1.5 end), inspect(spawns)

        # evenly spaced: 18 degrees between lanes, the fan 180 degrees around 148 degrees (give or take half a lane)
        yaws = for i <- 0..9, do: spawns[i].yaw * 180 / :math.pi()
        for [a, b] <- Enum.chunk_every(yaws, 2, 1, :discard), do: assert_in_delta(b - a, 18.0, 0.01)
        assert_in_delta hd(yaws), 148.0 - 90.0 + 9.0, 9.0 + 0.01

        for {i, {path, speed}} <- wave_paths do
          assert speed == 20.7
          # out to the barriers, 85 m, along one straight line (no sway)
          last = List.last(path)
          assert_in_delta flat(last, forge), 85.0, 0.01
          heading = spawns[i].yaw

          for {x, _, z} = point <- path do
            r = flat(point, forge)
            assert_in_delta x, elem(forge, 0) + r * :math.sin(heading), 0.01
            assert_in_delta z, elem(forge, 2) + r * :math.cos(heading), 0.01
          end
        end
      end

      # each wave's turn is its own (random; two equal draws are next to impossible)
      {{first, _}, {second, _}} = {waves[0], waves[1]}
      refute first[0].yaw == second[0].yaw

      # the blade itself: Exanite Shards - Damage 51860 on itself, every 100 ms (a 20.7 m/s blade moves 2 m a pulse,
      # less than its 4 m across: no player slips between two pulses)
      shard = BezgelorWorld.Scripts.RuinsOfKelVoreth.ExaniteShard
      assert {:timer, :blade, 50} in shard.on_add_to_map(nil)
      assert shard.on_timer(:blade, nil, nil) == [{:cast, :self, 51_860, :self, [repeat_ms: 100, quiet_repeats: true]}]
    end

    # (a community tester, retail: thrown 20 m straight away from the forge, the flight's own animation the fall, no
    # knockdown; retail /loc -9.77/993.05 to 6.72/979.03, 21.6 m)
    test "the Rock Show throws a player in its circle 20 m away from the forge, once in 1.5 s, without a knockdown" do
      zone = dungeon_zone()
      forge = {-16.28, -737.08, 998.57}
      # (two players need two ids: a join without one is the same player again)
      inside = join(zone, id: 7_801, position: {-9.77, -739.11, 993.05})
      outside = join(zone, id: 7_802, position: {-60.0, -739.11, 1_045.0})
      # (the opening spawns the Rock Show's unseen unit and starts his fight)
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert_action(zone, {:timer, :rock_show, 700, _}, 2_000)

      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:rock_knock, 0}, @pull])

      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:push, ^inside, _, _}}, &1)) end, 2_000),
             "no throw: the player at #{inspect(elem(Instance.get_entity(zone, inside), 1).position)}, state " <>
               "#{inspect(Map.take(script_state(zone, "RuinsOfKelVoreth") || %{}, [:trogun_on, :rock_knocked]))}, " <>
               "errors #{inspect(script_errors(zone), limit: 6)}"

      assert_action(zone, {:push, ^inside, _, flight: %{ms: 750, height: 4.0}}, 2_000)
      to = Enum.find_value(actions(zone), fn {_, {:push, ^inside, to, _}} -> to; _ -> nil end)
      from = {-9.77, -739.11, 993.05}
      assert_in_delta flat(to, from), 20.0, 0.01
      assert_in_delta flat(to, forge), flat(from, forge) + 20.0, 0.01

      # the next pulse, 0.5 s on: still safe; the one outside the 32.1 m circle is never thrown
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:rock_knock, 1}, @pull])
      assert_action(zone, {:timer, {:rock_knock, 2}, 500, _}, 2_000)
      pushes = for {_, {:push, guid, _, _}} <- actions(zone), do: guid
      assert pushes == [inside], inspect(pushes)
      refute outside in pushes
      # no knockdown (Generic Knockdown 39590 was put on once; the flight is the fall)
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, _, 39_590, _}}, &1))
    end

    # GitHub #1039
    test "the Rock Show does not throw a player in Void Slip's Void" do
      zone = dungeon_zone()
      at = {-9.77, -739.11, 993.05}
      inside = join(zone, id: 7_801, position: at)
      slipped = join(zone, id: 7_802, position: at)
      in_the_void? = slip_into_void(zone, slipped)
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert_action(zone, {:timer, :rock_show, 700, _}, 2_000)

      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:rock_knock, 0}, @pull])
      assert_action(zone, {:push, ^inside, _, flight: _}, 2_000)
      pushed = for {_, {:push, guid, _, _}} <- actions(zone), do: guid
      assert in_the_void?.()
      assert pushed == [inside]
      assert script_errors(zone) == []
    end

    # (in game nothing of the Fissures was seen or felt: a player standing on one must see its Inferno and be hit)
    test "a Fissure of the opening erupts: Inferno at itself, and a player standing on it is hit" do
      zone = dungeon_zone()
      # (the wave-1 Fissure at (49, 973), outside the Rock Show's 32 m circle: at (4, 990) the opening's knockback threw
      # the player off it)
      # (no deflects: a player deflects 5% of the strikes, and the count below is of strikes that land)
      player = join(zone, position: {49.0, -741.5, 973.0}, luck: false)
      flush()
      Instance.scripts(zone, {:signal_maps, "trogun_opening", %{}})
      assert eventually(fn -> script_state(zone, "RuinsOfKelVoreth")[:trogun_on] end, 2_000)
      # (wave 1 comes by its own timer, 1.5 s in: a second one by hand put a second Fissure on the same spot, and two
      # Fissures' fireballs and ticks made the count below a matter of luck)
      assert_action(zone, {:timer, {:trogun_wave, 1}, 1_500, @pull}, 2_000)
      assert eventually(fn -> length(creatures_of(zone, 51_431, {49.0, -741.5, 973.0}, 3.0)) == 1 end, 4_000),
             "no Fissure at (49, 973): #{inspect(script_errors(zone), limit: 4)}"

      await_spell_start(51_991)
      assert eventually(fn -> player_health(zone, player) < @sturdy end, 5_000),
             "no hit from the Fissure: #{inspect(script_errors(zone), limit: 4)}"
      # then it burns on (Inferno's channel 52014)
      channel = await_spell_start(52_014, 3_000)
      # and keeps striking who stands in it, every 0.5 s (a field; cast plainly, as before, it struck twice on our server
      # and stopped): the hits the client is shown, the channel's ServerSpellGo results on the player, about 8 in 4 s.
      # (counted off the wire, not off the health: a hit the player's shield takes leaves the health as it was, and the
      # fireballs land on it too)
      before = player_health(zone, player)
      packets = [{:server_spell_start, channel} | collect_packets_for(4_000)]
      hits = for {_caster, ^player, 52_014, amount} <- BezgelorWorld.Test.SpellPacketDecode.go_hits(packets), amount > 0, do: amount

      assert length(hits) > 5,
             "the Fissure stopped striking: #{length(hits)} hits of its channel in 4 s (health #{before} -> " <>
               "#{player_health(zone, player)}); the player at " <>
               "#{inspect(elem(Instance.get_entity(zone, player), 1).position)}, Fissures there " <>
               "#{length(creatures_of(zone, 51_431, {49.0, -741.5, 973.0}, 3.0))}, Fissure casts " <>
               "#{inspect(for {_, {:cast, {:spawned, {:fissure, _}}, id, _, _} = a} <- actions(zone), id in [52_014, 51_991], do: a)}, " <>
               "errors #{inspect(script_errors(zone), limit: 6)}"

      # and its launcher throws a fireball every second, each one landing (Fireball - AE Proxy 53110); in game a throw
      # while the last one's channel still ran did not start: 350 throws, 11 landed (the same 4 s)
      landed = for {:server_spell_start, bin} <- packets, BezgelorWorld.Test.SpellPacketDecode.start(bin).spell4_id == 53_110, do: bin
      assert length(landed) >= 3, "fireballs landed in 4 s: #{length(landed)}"
    end

    test "a patrolling Beastmaster's hounds follow him about 10 m behind" do
      zone = dungeon_zone()
      join(zone, position: {280.0, -814.95, 760.0})
      start = {280.69, -814.95, 729.08}
      # (the test zone has no instance spawns: the pack of kv-forge-12, then the patrols started again)
      Instance.scripts(zone, {:signal_maps, :spawn, {32_606, start, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_727, {279.0, -814.96, 730.15}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {32_727, {282.38, -814.96, 728.01}, 25}})
      assert eventually(fn -> length(creatures_of(zone, 32_727, start, 5.0)) == 2 end, 3_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:patrols, nil])
      [%{entity: %{guid: master}}] = eventually(fn -> creatures_of(zone, 32_606, start, 3.0) end, 3_000)
      hounds = creatures_of(zone, 32_727, start, 5.0) |> Enum.map(& &1.entity.guid)
      assert length(hounds) == 2
      Process.sleep(11_000)
      at = fn guid -> Instance.get_creature(zone, guid).entity.position end
      {px, _, pz} = at.(master)
      Process.sleep(1_000)
      {mx, _, mz} = at.(master)
      # (his way: where he went in the last second)
      len = :math.sqrt((mx - px) ** 2 + (mz - pz) ** 2)
      assert len > 0.5, "he walks"
      {wx, wz} = {(mx - px) / len, (mz - pz) / len}

      [{ax, az}, {bx, bz}] =
        for h <- hounds do
          {hx, _, hz} = at.(h)
          d = :math.sqrt((hx - mx) ** 2 + (hz - mz) ** 2)
          assert d > 7.0 and d < 13.0, "a hound #{Float.round(d, 1)} m from him"
          ahead = (hx - mx) * wx + (hz - mz) * wz
          assert ahead < -6.0, "a hound #{Float.round(ahead, 1)} m ahead of him on his way (he must lead)"
          {hx, hz}
        end

      # (about 5 m: each moves on in its own legs toward a place it reaches half a second later, so a little less or
      # more while he walks)
      side = fn x, z -> Float.round((x - mx) * wz - (z - mz) * wx, 2) end
      {sa, sb} = {side.(ax, az), side.(bx, bz)}
      apart = :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

      assert apart > 3.0 and apart < 7.0,
             "the hounds #{Float.round(apart, 1)} m apart across his way (#{sa} and #{sb} m to his side; " <>
               "he at #{inspect({mx, mz})} going #{inspect({wx, wz})}, they at #{inspect([{ax, az}, {bx, bz}])})"
    end

    # A community tester (in game): a construct ran to its player, hit once and went back; one stood on after its
    # Self-Destruct. They swing at no one, go off when a player is inside the 7 m circle, and die of it.
    # A community tester (retail): a Destructo Construct blows up only by the player it is after, never by another one
    # who happens to stand near it.
    test "a Destructo Construct does not swing; it self-destructs within 7 m of its own target and dies" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [35_424], BezgelorWorld.Scripts.RuinsOfKelVoreth.DestructoConstruct, nil}])
      near = join(zone, id: 7_701, position: {596.0, -882.83, 930.0})
      far = join(zone, id: 7_702, position: {596.0, -882.83, 966.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {35_424, {596.0, -882.83, 936.0}, 25}})
      [%{entity: %{guid: construct}}] = eventually(fn -> creatures_of(zone, 35_424, {596.0, -882.83, 936.0}, 1.0) end, 3_000)
      assert_action(zone, {:auto_attack, :self, false}, 2_000)

      # after the far player, it stands 6 m from the near one: nothing happens
      Instance.scripts(zone, {:signal_maps, :act, [{:hold, construct, 60_000}, {:fixate, construct, far, 60_000}]})
      Process.sleep(1_500)
      refute Enum.any?(actions(zone), &match?({_, {:cast, :self, 39_202, :self}}, &1)), "it blew up by a player it is not after"

      # now after the near player, 6 m away: it blows up and dies
      Instance.scripts(zone, {:signal_maps, :act, [{:fixate, construct, near, 60_000}]})
      assert_action(zone, {:cast, :self, 39_202, :self}, 3_000)
      dead? = fn -> match?(%{entity: %{health: 0}}, Instance.get_creature(zone, construct)) or Instance.get_creature(zone, construct) == nil end
      assert eventually(dead?, 3_000), "it dies"
      assert {:ok, %{health: h}} = Instance.get_entity(zone, near)
      assert h > 0, "the player is alive"
    end

    # A community tester (in game): a beam hit once. Phase Blast (36864) is a 20 s channel, a pulse every 0.5 s, with
    # its telegraph on the beam (targetTypeFlags 0x2); a creature's telegraphs were placed once at the cast's start,
    # so once the beam followed the player away, the pulses struck its first spot. `follow_target` places them again.
    test "Phase Blast's pulses go with the beam that follows the player (cast option follow_target)" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}])
      player = join(zone, position: {0.0, 0.0, 0.0}, health: @sturdy)
      Instance.scripts(zone, {:signal_maps, :spawn, {33_090, {8.0, 0.0, 0.0}, 25}})
      Instance.scripts(zone, {:signal_maps, :spawn, {56_572, {0.0, 0.0, 0.0}, 25}})
      [%{entity: %{guid: blaster}}] = eventually(fn -> creatures_of(zone, 33_090, {8.0, 0.0, 0.0}, 1.0) end, 3_000)
      [%{entity: %{guid: beam}}] = eventually(fn -> creatures_of(zone, 56_572, {0.0, 0.0, 0.0}, 1.0) end, 3_000)

      Instance.scripts(zone, {:signal_maps, :act, [
        {:set_flags, blaster, %{passive: true, difficulty: 0}},
        # (held: it stands until a script moves it; left to itself it may wander off its spot, out of the 4 m circle)
        {:set_flags, beam, %{passive: true, invulnerable: true}},
        {:hold, beam, 60_000},
        {:auto_attack, blaster, false},
        {:auto_attack, beam, false},
        {:cast, blaster, 36_864, beam, [follow_target: true]}
      ]})

      # The hits the client is shown, the channel's ServerSpellGo results on the player. (Not the player's health: the
      # blaster is passive, so the player is out of combat and heals 0.5 % of their health every 250 ms, more than a
      # pulse takes. Pulses come every 500 ms, so all of them fall about equally long before a heal; when that is less
      # than the 50 ms between two looks, the looks miss it.)
      channel = await_spell_start(36_864)

      struck = fn ms ->
        packets = [{:server_spell_start, channel} | collect_packets_for(ms)]

        for {^blaster, ^player, 36_864, amount} <-
              BezgelorWorld.Test.SpellPacketDecode.go_hits(packets),
            amount > 0,
            do: amount
      end

      # (the first pulse after the channel's 2.5 s)
      assert eventually(fn -> struck.(500) != [] end, 8_000),
             "the first pulse (the beam at #{inspect(Instance.get_creature(zone, beam).entity.position)})"

      # the beam goes 20 m away: its pulses go on with it and miss the player (placed once, they kept striking here)
      step = fn ->
        state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
        state.creature_casters[blaster].pending |> Map.values() |> Enum.map(&Map.get(&1, :step, 0)) |> Enum.max(fn -> 0 end)
      end

      Instance.scripts(zone, {:signal_maps, :act, [{:move_to, beam, {20.0, 0.0, 0.0}, 100.0}]})
      struck.(800)
      before = step.()
      assert struck.(1_500) == [], "a pulse struck where the beam was"
      assert step.() >= before + 2, "the channel pulsed on"
    end

    test "Enslave: each player is put at a place of their own, with an Enslavement Unit that holds only them" do
      zone = dungeon_zone()
      one = join(zone, position: {596.0, -882.83, 930.0})
      two = join(zone, position: {600.0, -882.83, 930.0})
      Instance.scripts(zone, {:signal_maps, "drokk_enslave", %{}})
      assert_action(zone, {:push, ^one, _}, 2_000)
      assert_action(zone, {:push, ^two, _}, 2_000)
      assert_action(zone, {:spawn, 35_418, _, %{script_data: %{holds: ^one}}})
      assert_action(zone, {:spawn, 35_418, _, %{script_data: %{holds: ^two}}})
    end

    test "Enslave: who fights only an Enslavement Unit takes part in Drokk's fight" do
      zone = dungeon_zone()
      gate = {596.75, -882.83, 986.5}
      Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, gate, 25}})
      assert eventually(fn -> creatures_of(zone, @drokk, gate, 1.0) != [] end, 3_000)
      [%{entity: %{guid: drokk}}] = creatures_of(zone, @drokk, gate, 1.0)

      [one, two] =
        for {id, x} <- [{7_801, 596.0}, {7_802, 600.0}] do
          guid = join(zone, id: id, position: {x, -882.83, 930.0})
          :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
          guid
        end

      {:ok, :damaged, _} = damage(zone, drokk, one, 1)
      Instance.scripts(zone, {:signal_maps, "drokk_enslave", %{}})
      units = fn -> creatures_of(zone, 35_418, gate, 300.0) end
      assert eventually(fn -> units.() != [] end, 3_000)
      part? = fn -> CreatureCombat.shared_fight?(Instance.get_creature(zone, drokk), two) end
      refute part?.()
      {:ok, :damaged, _} = damage(zone, hd(units.()).entity.guid, two, 1)
      assert part?.()
    end

    # GitHub #1039
    test "Enslave: a player in Void Slip's Void is not moved, and no Enslavement Unit comes for them" do
      zone = dungeon_zone()
      gate = {596.75, -882.83, 986.5}
      Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, gate, 25}})
      assert eventually(fn -> creatures_of(zone, @drokk, gate, 1.0) != [] end, 3_000)
      one = join(zone, id: 7_801, position: {596.0, -882.83, 930.0})
      slipped = join(zone, id: 7_802, position: {600.0, -882.83, 930.0})

      in_the_void? = slip_into_void(zone, slipped)
      Instance.scripts(zone, {:signal_maps, "drokk_enslave", %{}})
      assert_action(zone, {:push, ^one, _}, 2_000)
      assert_action(zone, {:spawn, 35_418, _, %{script_data: %{holds: ^one}}})
      done = actions(zone)
      assert in_the_void?.()
      assert for({_, {:push, who, _}} <- done, do: who) == [one]

      assert for({_, {:spawn, 35_418, _, %{script_data: %{holds: who}}}} <- done, do: who) == [
               one
             ]

      assert script_errors(zone) == []
    end

    test "the Eldan Phase Monitors (459) disable the blasts" do
      zone = dungeon_zone()
      assert eventually(fn -> public_events(zone)[161] end, 3_000)
      trigger(zone, "Event", :on_objective_status, [459, 5])
      assert eventually(fn -> script_state(zone, "RuinsOfKelVoreth")[:defenses_down] end, 3_000)
    end

    # A community tester saw Drokk's walls standing from 210 m and more (in game): beyond the view range (200 m) the
    # client knew no door unit for the prop and drew the wall as the map has it. The walls are seen from afar.
    # A community tester's account of retail: Drokk's Protectors come out to their places and are ordinary creatures
    # there, fighting when attacked or when a player comes within reach. `{:settle, who}` attacked the nearest player
    # at any distance; the guards settle `:idle`.
    test "Drokk's Protectors walk to their places and attack no one out of reach" do
      zone = dungeon_zone()
      # (within the 120 m that brings them out, some 70 m from either place)
      player = join(zone, position: {596.0, -882.84, 860.0})

      assert_action(zone, {:settle, _, :idle}, 12_000)
      Process.sleep(1_500)

      for {place, _yaw} <- Dungeon.drokk_guards() do
        assert [%{entity: %{guid: guid}}] = eventually(fn -> creatures_of(zone, 37_110, place, 3.0) end, 2_000)
        c = Instance.get_creature(zone, guid)
        refute c.ai.state == :combat
        refute Map.get(c.ai, :target_guid) == player
      end
    end

    test "Drokk's walls are seen from afar: their door units come into view beyond the view range" do
      zone = dungeon_zone()
      wall = {594.9, -869.26, 880.7}
      assert [%{entity: %{guid: guid}} = c] = eventually(fn -> creatures_of(zone, 34_155, wall, 0.5) end, 3_000)
      assert c.spawn_def[:far_view] == true

      cs = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).zone_creatures
      now = System.monotonic_time(:millisecond)
      diff = fn at, known -> BezgelorWorld.Zone.Creatures.view_diff(cs, at, 200.0, 220.0, known, MapSet.new(), now) end

      # (300 m off: it enters, and once known it does not leave)
      {entering, _} = diff.({594.9, -869.26, 1180.7}, MapSet.new())
      assert List.keymember?(entering, guid, 0)
      {_, leaving} = diff.({594.9, -869.26, 1180.7}, MapSet.new([guid]))
      refute guid in leaving
      # (600 m off: out of it)
      {entering, _} = diff.({594.9, -869.26, 1480.7}, MapSet.new())
      refute List.keymember?(entering, guid, 0)
    end

    # A community tester's account of retail: a Monitoring Station raises the platforms by it, which lead up to a
    # Phase Monitor; using the monitor turns off the Phase Blaster over it.
    test "the exo-lab puzzle: a station raises its platforms (gone until then); a monitor turns its own blaster off" do
      zone = dungeon_zone()
      open? = fn guid -> Instance.get_creature(zone, guid)[:door_open] == true end

      platforms =
        for {{_station, group}, n} <- Enum.with_index(Dungeon.platform_groups()), {prop, at, _yaw} <- group do
          assert [c] = creatures_of(zone, 33_763, at, 0.5), "platform #{prop}: #{inspect(script_errors(zone), limit: 3)}"
          assert BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(c).active_prop_id == prop
          assert eventually(fn -> open?.(c.entity.guid) end, 2_000), "platform #{prop} open (not drawn) until its station is used"
          {n, c.entity.guid}
        end

      assert length(platforms) == 14
      player = %{guid: join(zone, position: {530.0, -873.5, 531.0})}

      # the station by 620/606 (its two platforms shut, drawn; the others stay open, not drawn)
      trigger(zone, "RuinsOfKelVoreth", :on_activate, [player, %{creature_id: 33_764, position: {620.76, -863.07, 606.18}}, :activate])
      assert eventually(fn -> not Enum.any?(for({1, g} <- platforms, do: g), open?) end, 3_000)
      assert Enum.all?(for({n, g} <- platforms, n != 1, do: g), open?)

      # the monitor by 634/593 turns off the blaster over it, not the one over 520/541
      for at <- [{628.0, -845.5, 592.0}, {525.0, -847.5, 543.0}],
          do: Instance.scripts(zone, {:signal_maps, :spawn, {33_090, at, 25}})

      assert eventually(fn -> creatures_of(zone, 33_090, {525.0, -847.5, 543.0}, 1.0) != [] end, 3_000)
      [%{entity: %{guid: over}}] = eventually(fn -> creatures_of(zone, 33_090, {628.0, -845.5, 592.0}, 1.0) end, 3_000)
      monitor = %{creature_id: 33_768, position: {634.2, -855.02, 593.26}}

      # (only while its beam is on: a community tester, retail)
      trigger(zone, "RuinsOfKelVoreth", :on_activate, [player, monitor, :activate])
      Process.sleep(300)
      assert creatures_of(zone, 33_090, {628.0, -845.5, 592.0}, 1.0) != [], "turned off while its beam was off"

      assert eventually(fn -> MapSet.member?(script_state(zone, "RuinsOfKelVoreth")[:blasters] || MapSet.new(), over) end, 3_000)
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:blast_ready, over}, nil])
      trigger(zone, "RuinsOfKelVoreth", :on_timer, [:blast, nil])
      assert eventually(fn -> creatures_of(zone, 56_572, {628.0, -855.5, 592.0}, 70.0) != [] end, 3_000), "its beam"
      trigger(zone, "RuinsOfKelVoreth", :on_activate, [player, monitor, :activate])
      assert eventually(fn -> creatures_of(zone, 33_090, {628.0, -845.5, 592.0}, 1.0) == [] end, 3_000)
      assert creatures_of(zone, 33_090, {525.0, -847.5, 543.0}, 1.0) != []
    end
  end
end
