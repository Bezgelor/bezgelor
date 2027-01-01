defmodule BezgelorWorld.Script.BayTest do
  @moduledoc """
  The Bay of Betrayal to Level 2: the data (every boss, rival and kit labelled and bound once, the spells and creatures exist, the events against the client's
  objectives and the credit rules that make each objective reachable, the places against the client's anchors) and the pure parts (the charge of
  Technopathy, the corridors, the rival teams and the medal rules).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.BayOfBetrayal.{Calidor, Canimid, Corridor, Rivals, Technopathy}

  @events [672, 673, 674, 675, 676, 695]

  defp doc, do: Instances.for_world(3176)
  defp adv, do: doc()["adventure"]
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)
  defp blocks, do: doc()["encounters"] ++ doc()["units"] ++ doc()["trash"]
  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id
  defp anchors, do: Map.new(doc()["anchors"], &{&1["world_location_id"], &1["position"]})

  describe "the data: bosses, rivals and kits" do
    test "every block has a labelled encounter script, bound once to its creature" do
      assert length(doc()["encounters"]) == 3
      assert length(doc()["units"]) == 20
      assert length(doc()["trash"]) >= 24

      for e <- blocks() do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- Map.values(e["creature_id"]) do
          bound = Registry.lookup(:creature, id)
          assert [{module, %{creature_id: ^id}}] = bound, "creature #{id} (#{e["id"]}) unbound or bound twice: #{inspect(bound)}"
          assert module in [Encounter, Calidor, Canimid, BezgelorWorld.Scripts.HycrestInsurrection.Mine], "#{e["id"]}: #{inspect(module)}"
        end
      end
    end

    test "Calidor and the canimids run their own modules; the rest run the generic runner" do
      assert [{Calidor, _}] = Registry.lookup(:creature, 67_701)
      assert [{Canimid, _}] = Registry.lookup(:creature, 68_206)
      assert [{Canimid, _}] = Registry.lookup(:creature, 68_207)
      assert [{Encounter, _}] = Registry.lookup(:creature, 67_574)
    end

    test "every phase and ability carries a label and a basis; an ability with no spell does something" do
      for e <- blocks(), enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])
        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest", "all_players"]
          for ph <- a["phases"] || [], do: assert(ph in ids)
          if a["spell4_id"] == nil, do: assert(a["actions"] != nil and a["actions"] != [], "#{e["id"]} #{a["name"]}")
        end
      end
    end

    test "the spells exist: the abilities, the auto-attacks, the module data, the interactables, the corridors, the flood and the fracture" do
      auto = fn enc -> for id <- List.wrap(enc["auto_attack"]), is_integer(id), do: %{"spell4_id" => id, "name" => "auto"} end

      missing =
        for e <- blocks(), a <- script_of(e)["abilities"] ++ auto.(script_of(e)), spell = a["spell4_id"], is_integer(spell), BezgelorData.Store.get(:spells, spell) == :error,
            do: {e["id"], a["name"], spell}

      assert missing == []

      c = Enum.find(doc()["encounters"], &(&1["id"] == "calidor")) |> script_of() |> get_in(["extra", "calidor"])
      m = Enum.find(doc()["encounters"], &(&1["id"] == "varmintron")) |> script_of() |> get_in(["extra", "canimid"])

      calidor =
        [c["point"]["spell"], c["siphon"]["spell"], c["blast"]["cast"], c["fracture_end"]] ++ c["blast"]["by_undrained"] |> Enum.map(&to_int/1)

      fracture = for {_t, f} <- c["fracture"], x <- [f["cast"], f["strike"]], do: x
      canimid = [m["susceptible"], m["recuperate"], m["dig"]]
      interact = for {_id, i} <- adv()["interactables"], k <- ["spell", "aura", "expend"], spell = i[k], do: spell
      corridors = for cr <- adv()["corridors"], k <- ["warn", "spell"], do: cr[k]
      flood = adv()["canimids"]["battery"]["flood_spells"]
      tech = for k <- ["aura", "after_drain", "after_expend"], do: adv()["technopathy"][k]

      for spell <- calidor ++ fracture ++ canimid ++ interact ++ corridors ++ flood ++ tech, do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
    end

    test "the creatures exist: every spawn, every unit, every add, hazard and drop" do
      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")
      for {id, _} <- adv()["interactables"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(String.to_integer(id)), "interactable #{id}")
      for id <- adv()["hostile"] ++ adv()["bosses"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id), "creature #{id}")
      assert {:ok, _} = BezgelorData.Store.get_creature_full(adv()["hazard"]["creature"])
      kit = Enum.find(doc()["trash"], &(&1["id"] == "bay-security-sentinel"))
      assert [%{"spawn" => 67_933}] = script_of(kit)["on_death"], "a Security Sentinel leaves a Battery Pack"
    end

    test "the figures of the archived pages: Calidor 1,175,000, the rivals' own, the trash of the zone's pages" do
      by_id = Map.new(blocks(), &{&1["id"], &1})
      assert script_of(by_id["calidor"])["tuning"]["veteran"]["health"] == 1_175_000
      assert script_of(by_id["calidor"])["tuning"]["normal"]["health"] == 1_175_000

      for {id, hp} <- %{"bay-rival-barek" => 284_060, "bay-rival-zekoza" => 405_880, "bay-rival-lonia" => 353_520, "bay-rival-jeck" => 338_840, "bay-hill-runner" => 329_980, "bay-security-sentinel" => 171_000} do
        assert script_of(by_id[id])["tuning"]["veteran"]["health"] == hp, id
        assert script_of(by_id[id])["tuning"]["normal"]["damage_scale"] == 1.0
      end
    end

    test "the twenty acolytes are four teams of five: a tank, a healer and three damage dealers; each is a Group Prime of the client" do
      teams = adv()["rivals"]["teams"]
      assert Enum.sort(Map.keys(teams)) == ["1", "2", "3", "4"]

      for {_k, members} <- teams do
        assert length(members) == 5
        assert Enum.frequencies_by(members, & &1["role"]) == %{"tank" => 1, "healer" => 1, "dps" => 3}
      end

      ids = for {_k, ms} <- teams, m <- ms, do: m["creature"]
      assert length(Enum.uniq(ids)) == 20
      assert Enum.sort(ids) == Enum.to_list(67_574..67_593)
      assert Enum.sort(for(u <- doc()["units"], do: u["creature_id"]["normal"])) == Enum.to_list(67_574..67_593)
    end
  end

  describe "the data: events and places" do
    test "every event has a definition and a template in world 3176; its chain and credit name its own objectives" do
      for id <- @events do
        template = BezgelorData.PublicEvents.template(id)
        assert %{world_id: 3176} = template, "event #{id}"
        defn = Definitions.get(id)
        assert defn.scope == :instance and defn.start.kind == :script, "event #{id}"
        objectives = Enum.map(template.objectives, & &1.id)

        if spec = adv()["events"][to_string(id)] do
          for v <- spec["variants"], step <- v["chain"], o <- step, do: assert(o in objectives, "event #{id} chain objective #{o}")
          chain_objectives = spec["variants"] |> hd() |> Map.get("chain") |> List.flatten() |> Enum.sort()
          # every objective of a sub-event is a step of its chain
          assert chain_objectives == Enum.sort(objectives), "event #{id}: #{inspect(chain_objectives)} against #{inspect(Enum.sort(objectives))}"
        end

        for {o, _} <- defn.credit, do: assert(o in objectives, "event #{id} credit objective #{o}")
        for {o, _} <- defn.counts, do: assert(o in objectives, "event #{id} count objective #{o}")
      end
    end

    test "the sub-events are bound to the event script; the adventure's map script to the world" do
      bound = Registry.ids(:public_event)
      for id <- [672, 674, 675, 676, 695], do: assert(MapSet.member?(bound, id), "event #{id} has a script")
      assert [{BezgelorWorld.Scripts.BayOfBetrayal, _}] = Registry.lookup(:map, 3176)
    end

    test "the main event: the three medals are held objectives worth 1000 points each; every objective the map script drives is the client's" do
      defn = Definitions.get(673)
      assert defn.medal == :points and defn.bonus == [5243, 5244, 5245] and defn.thresholds == [1000, 2000, 3000]
      template = BezgelorData.PublicEvents.template(673)
      objectives = Enum.map(template.objectives, & &1.id)
      for {_k, o} <- adv()["objectives"], do: assert(o in objectives, "objective #{o}")
      for {_k, w} <- adv()["watch"], do: assert(w["objective"] in Enum.map(BezgelorData.PublicEvents.template(w["event"]).objectives, & &1.id), "watched #{inspect(w)}")
      for o <- Map.values(adv()["rivals"]["objectives"]) ++ Map.values(adv()["medals"]["carriers"]), do: assert(o in objectives, "objective #{o}")
      assert adv()["medals"]["carriers"] == %{"bronze" => 5243, "silver" => 5244, "gold" => 5245}
      assert Enum.map(adv()["rivals"]["objectives"] |> Map.take(["window", "race"]) |> Map.values(), &Enum.find(template.objectives, fn o -> o.id == &1 end).failure_ms) |> Enum.sort() == [45_000, 240_000]
    end

    test "the places are anchors of the client's, and the volumes the objectives use are anchors with the radius of their direction" do
      anchors = anchors()

      for {name, p} <- adv()["places"], is_list(p) and length(p) == 3 and is_number(hd(p)) do
        assert Enum.any?(Map.values(anchors), &(&1 == p)) or name in ~w(arrive tunnel balcony hall_c), "place #{name} is not an anchor: #{inspect(p)}"
      end

      for {_k, wl} <- adv()["volumes"], do: assert(Map.has_key?(anchors, wl), "volume #{wl}")
      assert adv()["places"]["arrive"] == anchors[49_003] and adv()["places"]["boss"] == anchors[48_409]
      assert Enum.find(doc()["entrances"], &(&1["kind"] == "start"))["position"] == anchors[49_003]
    end

    test "Level 1: the start, the exits, no lockout, the levels, the group size, the loot tier of the bosses" do
      assert doc()["lockout"]["period"] == "none"
      assert doc()["group_size"]["max"] == 5
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(36_869)
      assert Enum.count(doc()["entrances"], &(&1["kind"] == "exit_portal")) == 1
      assert Enum.count(Instances.spawns(doc(), :veteran), &(&1.creature_id == 36_869 and &1.phase == 0)) == 1
      assert doc()["level"]["veteran_creature_level"] == 50 and doc()["level"]["normal_creature_level"] == 50
      assert Instances.for_world(3176)["difficulties"]["veteran"]["matching_game_map_id"] == 86

      for id <- [67_701, 68_206, 67_574] do
        assert %{tier: tier} = BezgelorWorld.Loot.Profile.for_creature(id, 50), "creature #{id}"
        assert tier in [:group_boss, :group_elite, :elite], "creature #{id}: #{tier}"
      end
    end

    test "every spawn has a phase of its event's chain (or stands from the start), and the arena's four batteries are the Sigma phase" do
      phases = for {_e, spec} <- adv()["events"], v <- spec["variants"], {_s, p} <- v["phases"], do: p
      sigma = adv()["sigma"]["phase"]

      for s <- doc()["spawns"] do
        assert s["phase"] == 0 or s["phase"] in phases or s["phase"] == sigma, "spawn #{s["id"]} in phase #{s["phase"]}"
        assert labelled?(s["provenance"]) and is_binary(s["basis"])
      end

      assert Enum.count(doc()["spawns"], &(&1["phase"] == sigma and first_id(&1["creature_id"]) == 68_997)) == 4
      assert Enum.count(doc()["spawns"], &(first_id(&1["creature_id"]) == 67_701)) == 1
    end
  end

  describe "Technopathy: the charge" do
    @cfg %{"full_ms" => 20_000, "decay_ms" => 60_000}

    test "full for 20 s, then it runs out over 60: 80 s in all (a negative clock, as the zone's, included)" do
      charges = Technopathy.fill(%{}, 1, -5_000)
      assert Technopathy.charged?(charges, 1, -5_000 + 79_999, @cfg)
      refute Technopathy.charged?(charges, 1, -5_000 + 80_000, @cfg)
      assert Technopathy.level(charges, 1, -5_000 + 10_000, @cfg) == 100.0
      assert_in_delta Technopathy.level(charges, 1, -5_000 + 50_000, @cfg), 50.0, 0.01
      assert Technopathy.remaining_ms(%{}, 1, 0, @cfg) == 0
    end

    test "spending takes the charge and says for how long it lasts; with none it says so" do
      charges = Technopathy.fill(%{}, 7, 1_000)
      assert {:ok, 70_000, rest} = Technopathy.spend(charges, 7, 11_000, @cfg)
      assert rest == %{}
      assert :empty = Technopathy.spend(rest, 7, 11_000, @cfg)
      assert :empty = Technopathy.spend(charges, 7, 1_000 + 80_000, @cfg)
    end

    test "charges that have run out are forgotten" do
      charges = %{1 => 0, 2 => 70_000}
      assert Technopathy.prune(charges, 90_000, @cfg) == %{2 => 70_000}
    end
  end

  describe "the corridors" do
    test "a corridor is held only while every machine of it is controlled; a clock below zero does not control anything" do
      c = %{"control" => %{"creature" => 68_565, "at" => [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0]], "need" => "all"}}
      units = [%{guid: 1, position: {0.5, 0.0, 0.0}}, %{guid: 2, position: {10.0, 0.0, 1.0}}]
      refute Corridor.held?(c, units, %{}, -1_000)
      refute Corridor.held?(c, units, %{1 => 5_000}, 0)
      assert Corridor.held?(c, units, %{1 => 5_000, 2 => 9_000}, 0)
      refute Corridor.held?(c, units, %{1 => 5_000, 2 => 9_000}, 6_000)
      assert Corridor.held?(c, units, %{1 => -500, 2 => -200}, -1_000)
      refute Corridor.held?(c, [hd(units)], %{1 => 5_000}, 0), "a machine that is not there is not controlled"
    end

    test "the data's corridors: two thumper sets and three red floors, with pulse points and a control place for every machine" do
      ids = Enum.map(adv()["corridors"], & &1["id"])
      assert ids == ["t1", "t2", "r1", "r2", "r3"]

      for c <- adv()["corridors"] do
        assert c["points"] != [] and labelled?(c["provenance"])
        assert c["control"]["creature"] in [68_565, 68_615]
        assert length(c["control"]["at"]) == if(c["kind"] == "thumpers", do: 2, else: 1)
      end
    end
  end

  describe "the rival teams and the medals" do
    test "two of the four teams are drawn, never the same; a fixed pair is honoured" do
      for _ <- 1..30 do
        [a, b] = Rivals.draw(adv()["rivals"])
        assert a != b and a in ["1", "2", "3", "4"] and b in ["1", "2", "3", "4"]
      end

      Application.put_env(:bezgelor_world, :bay_teams, [3, 1])
      assert Rivals.draw(adv()["rivals"]) == ["3", "1"]
      Application.delete_env(:bezgelor_world, :bay_teams)
      assert Rivals.members(adv()["rivals"], "2") |> length() == 5
    end

    test "the group's earlier medals tailor the rivals: tier 1 to 3, health 1.0 / 1.15 / 1.3" do
      assert Enum.map([0, 1, 2, 3], &Rivals.tier/1) == [1, 1, 2, 3]
      assert Rivals.health(adv()["rivals"], 100_000, 1) == 100_000
      assert Rivals.health(adv()["rivals"], 100_000, 2) == 115_000
      assert Rivals.health(adv()["rivals"], 100_000, 3) == 130_000
    end

    test "the medal rules: bronze for completing, silver with a team killed and no wipe, gold with both killed and no wipe" do
      assert Rivals.lost_medals(%{killed: 0, escaped: 0, wipes: 0}) == []
      assert Rivals.lost_medals(%{killed: 1, escaped: 1, wipes: 0}) == [:gold]
      assert Rivals.lost_medals(%{killed: 0, escaped: 2, wipes: 0}) == [:silver, :gold]
      assert Rivals.lost_medals(%{killed: 2, escaped: 0, wipes: 1}) == [:silver, :gold]
      # at the end, a medal that needs a team that was not killed is lost
      assert Rivals.lost_medals(%{killed: 0, escaped: 0, wipes: 0}, true) == [:silver, :gold]
      assert Rivals.lost_medals(%{killed: 1, escaped: 0, wipes: 0}, true) == [:gold]
      assert Rivals.lost_medals(%{killed: 2, escaped: 0, wipes: 0}, true) == []
      assert Rivals.medal(%{killed: 2}, []) == :gold
      assert Rivals.medal(%{killed: 1}, [:gold]) == :silver
      assert Rivals.medal(%{killed: 0}, [:silver, :gold]) == :bronze
    end
  end

  defp to_int(x) when is_integer(x), do: x
  defp to_int(x) when is_binary(x), do: String.to_integer(x)
end
