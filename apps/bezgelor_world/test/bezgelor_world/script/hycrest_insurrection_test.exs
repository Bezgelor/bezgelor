defmodule BezgelorWorld.Script.HycrestInsurrectionTest do
  @moduledoc """
  The Hycrest Insurrection to Level 2: the data (every stage, boss and kit labelled, its objectives in the events, its creatures
  and anchors in the client data), the branches, the medal rule, the encounter scripts of the bosses run in a real zone with the client
  oracle on every packet (`BezgelorWorld.ScriptCase`), and the director (`Scripts.HycrestInsurrection`) through the intro, the
  votes, the stages and the finale.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, HeldHazards, Registry}
  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.{Mine, Stage}

  @stages [418, 420, 421, 422, 423, 424, 425, 426, 427, 428, 429, 430, 431, 432, 433, 434, 445]
  @bosses %{
    "arsenax" => 17_928,
    "arsenax_ambush" => 48_373,
    "rhadman" => 48_613,
    "feraakh" => 48_617,
    "groo" => 23_503,
    "twilo_pim" => 48_778,
    "field_intelligence_agent" => 18_445,
    "suppressionbot_mk_ii" => 50_758
  }

  defp doc, do: Instances.for_world(1149)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(p), do: p in ["derived", "reference", "guess"]

  defp spec_for(creature_id) do
    {_, spec} = Enum.find(BezgelorWorld.Script.EncounterSpec.load_instance_encounters(), fn {_, s} -> s.creature_id == creature_id end)
    spec
  end

  # -- the data ---------------------------------------------------------------------------------------------------------

  describe "the data" do
    test "the document is valid and level 15, Exile only, with no lockout" do
      assert Instances.validate(doc()) == []
      assert doc()["kind"] == "adventure" and doc()["faction"] == "Exile"
      assert doc()["level"]["creature_level"] == 15
      assert doc()["lockout"]["period"] == "none"
      assert Instances.lockout_period(doc()) == :none
    end

    test "Level 1: the start, the open-world portal, an exit beside the start, and the shared exit unit is a known portal" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds and "exit_portal" in kinds
      assert {:ok, %{direction: :enter, world_id: 1149}} = BezgelorWorld.Instances.portal(53_117)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(36_869)
      assert %{entity_type: 14} = Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "hyc-exit-start"))
    end

    test "the eight bosses and every kit have a labelled script bound to their creature" do
      assert Enum.map(doc()["encounters"], & &1["id"]) |> Enum.sort() == Map.keys(@bosses) |> Enum.sort()

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        id = e["creature_id"]["normal"]
        expected = if e["script"]["module"], do: Module.concat(BezgelorWorld.Scripts, e["script"]["module"]), else: Encounter
        bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter, Mine] end)
        assert [{^expected, %{creature_id: ^id}}] = bound, "creature #{id} unbound: #{inspect(bound)}"
      end

      for {key, id} <- @bosses, do: assert(Enum.find(doc()["encounters"], &(&1["id"] == key))["creature_id"]["normal"] == id)
    end

    test "every ability and phase carries a label and a basis; abilities name phases that exist; spells and creatures exist" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])
        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} #{a["name"]}"
          for ph <- a["phases"] || [], do: assert(ph in ids)
          if a["spell4_id"], do: assert({:ok, _} = BezgelorData.Store.get(:spells, a["spell4_id"]), "spell #{a["spell4_id"]}")
          if a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(a["hazard"]["creature"]))

          for act <- a["actions"] || [], id = act["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id))
        end
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(s["creature_id"]["normal"]), s["id"])
    end

    test "the spells of the Hycrest rows belong to the encounter the basis names" do
      belong = %{26_839 => ~r/Severus/, 26_842 => ~r/Severus/, 48_823 => ~r/Rhadmina/, 48_844 => ~r/Rhadmina/, 48_846 => ~r/Rhadmina/, 49_293 => ~r/Shadow Dart/, 27_539 => ~r/Hycrest/, 32_258 => ~r/Hycrest/, 50_198 => ~r/Hycrest/, 29_061 => ~r/Hycrest/}

      for {spell, rx} <- belong do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell)
        assert row.description =~ rx, "#{spell}: #{row.description}"
      end
    end

    test "health follows the corrected formula and equals the archived Jabbithole figure: no boss needs a health tuning" do
      expected = %{17_928 => 58_900, 48_373 => 58_900, 48_613 => 108_900, 48_617 => 61_020, 23_503 => 60_383, 48_778 => 60_383, 18_445 => 28_076, 50_758 => 63_569}

      for {id, hp} <- expected do
        assert BezgelorWorld.CreatureProperties.max_health(id, 15) == hp, "creature #{id}"
        assert Map.get(spec_for(id).tuning[:normal] || spec_for(id).tuning["normal"] || %{}, :health) in [nil, hp]
      end

      # the props the stages use are far below an override of billions
      for id <- [48_141, 18_235, 48_597, 17_939, 49_485, 48_457, 48_056, 17_955, 21_913], do: assert(BezgelorWorld.CreatureProperties.max_health(id, 15) < 1_000_000, "prop #{id}")
    end

    test "the bosses' scripts: damage scale, the soft enrage, the seals and razordisks as hazards, the mines as actions" do
      for id <- Map.values(@bosses), do: assert(spec_for(id).tuning["normal"].damage_scale == HeldHazards.place(1149, "normal"))
      assert spec_for(17_928).enrage && spec_for(48_613).enrage && spec_for(50_758).enrage

      seals = for a <- spec_for(48_613).abilities, a.hazard, a.spell4_id in [48_823, 48_844, 48_846], do: {a.spell4_id, a.hazard.creature}
      assert Enum.sort(seals) == [{48_823, 50_571}, {48_844, 50_574}, {48_846, 50_575}]
      assert Enum.any?(spec_for(48_617).abilities, &(&1.spell4_id == 49_293 and &1.hazard.creature == 51_200))
      assert Enum.any?(spec_for(17_928).abilities, &(&1.spell4_id == 26_839))
      assert Enum.map(spec_for(48_373).phases, & &1.id) == [1, 2, 3]
      assert Enum.map(spec_for(50_758).phases, & &1.id) == [1]
    end

    test "stages: every trigger, objective, creature and anchor is in the client data; every event is defined" do
      for ev <- @stages do
        stage = Stage.stage(ev)
        assert is_binary(stage["name"]), "stage #{ev}"
        template = BezgelorData.PublicEvents.template(ev)
        assert template.world_id == 1149
        ids = MapSet.new(template.objectives, & &1.id)
        d = Definitions.get(ev)
        assert d.scope == :instance

        for step <- d.sequence, o <- step, do: assert(o in ids, "#{ev}: sequence objective #{o}")
        for {o, _} <- d.counts, do: assert(o in ids)
        for {o, _} <- d.credit, do: assert(o in ids)

        for t <- stage["triggers"] do
          assert is_binary(t["id"]) and is_list(t["do"])
          assert t["on"] =~ ~r/^(start|active:\d+|done:\d+|failed:\d+|retry:\d+|count:\d+:\d+|cleared:\w+|fell:\w+|killed:\d+|activated:\d+|scanned:\d+|timer:\w+|walked:\w+|signal:\w+)$/, "#{ev} #{t["id"]}: #{t["on"]}"

          case Regex.run(~r/^(?:active|done|failed|retry|count):(\d+)/, t["on"]) do
            [_, o] -> assert String.to_integer(o) in ids, "#{ev} #{t["id"]} names objective #{o}"
            _ -> :ok
          end

          for v <- t["do"] do
            for id <- List.wrap(v["spawn"]), do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id), "#{ev} #{t["id"]} creature #{id}")
            if v["wl"], do: assert(Stage.anchor(v["wl"]), "#{ev} #{t["id"]} anchor #{v["wl"]}")
            if v["advance"], do: assert(v["advance"] in ids or v["event"], "#{ev} #{t["id"]} advances #{v["advance"]}")
            for %{"wl" => wl} <- v["path"] || [], do: assert(Stage.anchor(wl))
          end

          # every group a trigger names is spawned by the stage
          for c <- [t["on"]], [on, g] <- [String.split(c, ":")], on in ["cleared", "fell"], do: assert(g in Stage.groups(ev), "#{ev}: group #{g}")
        end

        for {_, h} <- stage["hazards"] || %{} do
          assert Stage.anchor(h["wl"])
          assert {:ok, _} = BezgelorData.Store.get(:spells, h["spell"])
        end

        if ev not in [418, 445] and ev not in [432, 433, 434], do: assert(stage["rally"] in [1772, 1773, 1774, 1775, 1776], "#{ev} rally")
      end
    end

    test "event 419: the medal carriers, the points and the thresholds are defined; every client medal point is 0" do
      d = Definitions.get(419)
      assert d.medal == :points and d.thresholds == [5000, 7500, 10_000]
      assert d.points == %{1708 => 5000, 5237 => 2500, 5238 => 2500}
      assert Enum.sort(d.hold_unless_failed) == [5237, 5238, 5239]
      assert Enum.all?(BezgelorData.PublicEvents.template(419).objectives, &(&1.medal_points == 0))
    end
  end

  describe "the achievements" do
    test "each is the client's row for it: a scripted one of the Hycrest category" do
      a = Stage.routes()["achievements"]
      ids = Map.values(a["medals"]) ++ Map.values(a["finales"]) ++ [a["speedster"], a["survivalist"], a["master"]]
      assert length(Enum.uniq(ids)) == 9

      for id <- ids do
        assert {:ok, row} = BezgelorData.Store.get(:achievements, id)
        assert row[:achievementTypeId] == 12 and row[:achievementCategoryId] == 95, inspect(row)
      end
    end

    test "the medal and those below it, the finale, the time and the deaths" do
      run = %{path: [432, 429, 426, 424, 420], deaths: 0}
      assert Adventure.achievements(run, 3, 1499) == [3347, 3348, 3349, 3350, 4684, 4685, 4686]
      assert Adventure.achievements(%{run | deaths: 1}, 3, 1499) == [3347, 3348, 3349, 3350, 4684]
      assert Adventure.achievements(run, 2, 1500) == [3347, 3348, 3350, 4685]
      assert Adventure.achievements(%{run | path: [434 | run.path], deaths: 2}, 1, 2400) == [3347, 3352]
    end
  end

  describe "the map's population" do
    test "stands clear of the start, the stages' own spawns and the bosses, and holds no creature an objective counts" do
      {population, others} = Enum.split_with(doc()["spawns"], &String.starts_with?(&1["id"], "hyc-map-"))
      hostile = Enum.filter(population, &(&1["role"] == "trash"))
      assert length(population) > 80 and length(hostile) > 60
      far = fn %{"position" => [x, _, z]}, {px, _, pz} -> :math.sqrt((x - px) ** 2 + (z - pz) ** 2) end
      bosses = for %{"role" => "boss", "position" => [x, y, z]} <- others, do: {x, y, z}
      stage_spawns = for {_, s} <- Stage.routes()["stages"], t <- s["triggers"], %{"spawn" => _} = v <- t["do"], not Map.has_key?(v, "ring"), pos <- Stage.positions(v), do: {pos, if(v["no_attack"], do: 12, else: 18)}

      for s <- hostile do
        assert far.(s, Stage.anchor(13_091)) >= 60, "#{s["id"]} at the start"
        for b <- bosses, do: assert(far.(s, b) >= 30, "#{s["id"]} beside a boss")
        # (the stabilizers' deck is 54 m above the ground)
        # (nearer to a unit nobody fights: retail trackers were seen 16 m from the Rebel Farmers' silo)
        for {{_, y, _} = p, clear} <- stage_spawns, abs(y - Enum.at(s["position"], 1)) < 30, do: assert(far.(s, p) >= clear, "#{s["id"]} on a stage's spawn")
      end

      # the town is full of people, some of them sitting on its square (StandState 1), and its guards are ones a crowd hides from
      citizens = for %{"name" => "Hycrest Citizen"} = s <- population, do: s
      assert length(citizens) >= 50 and Enum.count(citizens, &(&1["stand_state"] == 1)) >= 10
      town_guards = for %{"name" => name} = s <- hostile, name in ["Shatterforce Trooper", "Elite Shatterforce Enforcer", "Hycrest Watchman"], do: s["creature_id"]["normal"]
      assert length(town_guards) >= 25 and Enum.all?(town_guards, &(&1 in Stage.routes()["crowd"]["guards"]))

      ids = MapSet.new(population, & &1["creature_id"]["normal"])
      counted = for ev <- 420..434, id <- Stage.kill_ids(ev), do: id
      credited = for ev <- 420..434, {_, %{kill: kill}} <- Definitions.get(ev)[:credit] || %{}, id <- kill, do: id
      assert credited != []
      assert MapSet.disjoint?(ids, MapSet.new(counted ++ credited))
    end
  end

  describe "the stage data" do
    test "a way ends short of its end, past corners, and at its start when it is shorter than that" do
      way = [{0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}, {10.0, 0.0, 2.0}]
      assert Stage.way_length(way) == 12.0
      assert Stage.short_of(way, 0.0) == tl(way)
      assert Stage.short_of(way, 1.0) == [{10.0, 0.0, 0.0}, {10.0, 0.0, 1.0}]
      assert Stage.short_of(way, 4.0) == [{8.0, 0.0, 0.0}]
      assert Stage.short_of(way, 20.0) == [{0.0, 0.0, 0.0}]
    end

    test "`spots` puts the ids out in equal shares, and one more of a unit stands where it stood" do
      assert length(Stage.positions(%{"spawn" => 1, "spots" => [[1, 2, 3], [4, 5, 6]]})) == 2
      verb = Stage.respawn(422, 48_056, {1.0, 2.0, 3.0})
      assert Stage.positions(verb) == [{1.0, 2.0, 3.0}]
      assert verb["group"] == "s422_parts" and verb["passive"] and verb["invulnerable"]
      assert Stage.respawn(422, 1, {1.0, 2.0, 3.0}) == nil
    end

    test "every finale has its exit" do
      for finale <- [432, 433, 434], do: assert({_, _, _} = Stage.position(Stage.routes()["exit"]["by_finale"][to_string(finale)]))
    end
  end

  # -- the branches (pure) ---------------------------------------------------------------------------------------------------

  describe "the branches" do
    test "the votes' options are the stages of PublicEventVote 45-49 in the client's option order" do
      names = fn vote -> Enum.map(Adventure.vote_options(vote), &Stage.stage(&1)["name"]) end
      assert names.(45) == ["The Farmer's Daughter", "The Science of Revenge", "Leveling the Field"]
      assert names.(46) == ["The Great Escape", "The Keymaster", "Jailbreak"]
      assert names.(47) == ["Clearance", "Raid Warning", "The Underground"]
      assert names.(48) == ["Clearance", "Raid Warning"]
      assert names.(49) == ["The Underground", "Raid Warning"]

      for vote <- [45, 46, 47, 48, 49] do
        {:ok, v} = BezgelorData.Store.get(:public_event_votes, vote)
        n = Enum.count(0..4, &(Map.get(v, String.to_atom("localizedTextIdOption0#{&1}"), 0) != 0))
        assert n == length(Adventure.vote_options(vote)), "vote #{vote}"
        assert BezgelorData.PublicEvents.vote(vote).options == Enum.to_list(0..(n - 1))
      end
    end

    test "stage 3 follows the table for all nine pairs; a pair outside it draws one of the three; the env fixes it" do
      # reported: the guide and retail videos (seven pairs); the last two follow the missions' kinds (guess)
      assert Adventure.third(420, 424) == 426
      assert Adventure.third(421, 424) == 427
      assert Adventure.third(420, 425) == 427
      assert Adventure.third(421, 425) == 428
      assert Adventure.third(420, 423) == 426
      assert Adventure.third(422, 423) == 427
      assert Adventure.third(422, 424) == 428
      assert Adventure.third(421, 423) == 426
      assert Adventure.third(422, 425) == 428

      # every stage 3 comes from three of the nine pairs
      thirds = for first <- [420, 421, 422], second <- [423, 424, 425], do: Adventure.third(first, second)
      assert Enum.frequencies(thirds) == %{426 => 3, 427 => 3, 428 => 3}

      drawn = for _ <- 1..60, do: Adventure.third(420, 0)
      assert Enum.all?(drawn, &(&1 in [426, 427, 428])) and length(Enum.uniq(drawn)) > 1

      Application.put_env(:bezgelor_world, :hycrest_third, 428)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :hycrest_third) end)
      assert Adventure.third(420, 424) == 428
    end

    test "stage 4's vote follows stage 3 and the finale follows stage 4" do
      assert Adventure.fourth_vote(427) == 47 and Adventure.fourth_vote(426) == 48 and Adventure.fourth_vote(428) == 49
      assert Adventure.finale(430) == 433 and Adventure.finale(431) == 434 and Adventure.finale(429) == 432

      # every path reaches a finale, and the finales are all reachable
      finales =
        for first <- [420, 421, 422], second <- [423, 424, 425], third <- Enum.uniq([Adventure.third(first, second)]), vote <- [Adventure.fourth_vote(third)], fourth <- Adventure.vote_options(vote), do: Adventure.finale(fourth)

      assert Enum.sort(Enum.uniq(finales)) == [432, 433, 434]
    end
  end

  # -- the medal rule -----------------------------------------------------------------------------------------------------------

  describe "the medal" do
    defp medal_event(statuses) do
      {event, _} = PublicEvent.new(BezgelorData.PublicEvents.template(419), Definitions.get(419), 0)
      objectives = for {id, status} <- statuses, into: event.objectives, do: {id, %{event.objectives[id] | status: status}}
      %{event | objectives: objectives}
    end

    test "bronze for the adventure won, silver within 30 minutes, gold within 25 without a wipe" do
      assert PublicEvent.medal_tier(medal_event([{1708, :succeeded}]), 0) == 1
      assert PublicEvent.medal_tier(medal_event([{1708, :succeeded}, {5237, :succeeded}]), 0) == 2
      assert PublicEvent.medal_tier(medal_event([{1708, :succeeded}, {5237, :succeeded}, {5238, :succeeded}]), 0) == 3
      assert PublicEvent.medal_tier(medal_event([{1708, :succeeded}, {5237, :succeeded}, {5238, :failed}]), 0) == 2
      assert PublicEvent.medal_tier(medal_event([{1708, :succeeded}, {5237, :failed}, {5238, :failed}]), 0) == 1
      assert PublicEvent.medal_tier(medal_event([]), 0) == 0
    end
  end
end
