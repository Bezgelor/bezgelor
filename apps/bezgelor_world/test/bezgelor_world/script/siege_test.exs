defmodule BezgelorWorld.Script.SiegeTest do
  @moduledoc """
  The Siege of Tempest Refuge to Level 2: the data (every boss and kit, the twenty divisions against the client's objectives and the credit rules that
  make each objective reachable), each division played to its end on the pure event engine, and the pure parts of the defence (troopers, morale, the
  exchange of blows).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.SiegeOfTempestRefuge, as: Siege
  alias BezgelorWorld.Scripts.SiegeOfTempestRefuge.{Defence, Morale, Troops}

  @divisions Enum.to_list(57..76)
  @sides %{"dominion" => 57..66, "exile" => 67..76}
  @event_ids @divisions ++ [78, 83, 84, 90, 91, 173, 174, 204]

  defp doc, do: Instances.for_world(1233)
  defp adv, do: doc()["adventure"]
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)
  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id
  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp walk(enc), do: (enc["on_aggro"] || []) ++ (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))

  # -- the data: bosses and kits -------------------------------------------------------------------------------------

  describe "the data: bosses and kits" do
    test "every boss and kit has a labelled encounter script, bound once" do
      assert length(doc()["encounters"]) == 26
      assert length(doc()["trash"]) >= 35

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- Map.values(e["creature_id"]) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter, BezgelorWorld.Scripts.HycrestInsurrection.Mine] end)
          assert [{_, %{creature_id: ^id}}] = bound, "creature #{id} (#{e["id"]}) unbound or bound twice: #{inspect(bound)}"
        end
      end
    end

    test "every phase and ability carries a label and a basis" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])
        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest", "all_players"]
          for ph <- a["phases"] || [], do: assert(ph in ids)
        end
      end
    end

    test "the spells the scripts cast exist; the hazards, adds and spawns exist in the client data" do
      auto = fn enc -> for id <- List.wrap(enc["auto_attack"]), is_integer(id), do: %{"spell4_id" => id, "name" => "auto"} end

      missing =
        for e <- doc()["encounters"] ++ doc()["trash"], a <- script_of(e)["abilities"] ++ auto.(script_of(e)),
            spell <- spells_of(a["spell4_id"]) |> Enum.reject(&is_nil/1),
            BezgelorData.Store.get(:spells, spell) == :error,
            do: {e["id"], a["name"], spell}

      assert missing == []

      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(hz["creature"])))
        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")

      block = adv()
      spells = [block["saboteur"]["bomb_spell"], block["saboteur"]["defuse_spell"], block["hazards"]["artillery"]["spell"]] ++ block["fatigue"]["spells"] ++ block["fatigue"]["second_wind"] ++ block["training"]["spells"]
      for spell <- spells, do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
      for {_tier, by} <- Map.take(block["morale"], ~w(weary haggard exhausted)), {_d, spell} <- by, do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
      for {_side, by} <- block["troops"]["spells"], {_tier, spell} <- by, do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
    end

    test "tuning: the health of the archived pages (reference), the retail damage scale 1.0; the same figures for the two sides' counterparts" do
      by_id = Map.new(doc()["encounters"], &{&1["id"], &1})

      health = %{
        "sg-dominion-warbot" => {422_570, 933_400}, "sg-exile-warbot" => {422_570, 933_400}, "sg-dominion-berserker" => {422_570, 933_400},
        "sg-exile-berserker" => {422_570, 933_400}, "sg-dominion-sonic" => {244_400, 764_500}, "sg-exile-sonic" => {244_400, 764_500},
        "sg-dominion-esper" => {371_600, 751_920}, "sg-exile-esper" => {371_600, 751_920}, "sg-dominion-tank" => {271_050, 1_191_950},
        "sg-dominion-ateam-medic" => {155_910, 516_020}, "sg-exile-ateam-medic" => {155_910, 516_020}
      }

      for {id, {n, v}} <- health do
        t = script_of(by_id[id])["tuning"]
        assert t["normal"]["health"] == n and t["veteran"]["health"] == v, "#{id}: #{inspect(t)}"
        assert t["normal"]["damage_scale"] == 1.0
      end

      # the Exile bosses have veteran rows, the Dominion's do not (one row, the veteran health from the tuning)
      assert Map.keys(by_id["sg-exile-warbot"]["creature_id"]) |> Enum.sort() == ["normal", "veteran"]
      assert Map.keys(by_id["sg-dominion-warbot"]["creature_id"]) == ["normal"]
    end

    test "every pair of bosses, the four of the A-team on each side, and the creatures of every kind of wave are in the data" do
      keys = Enum.map(doc()["encounters"], & &1["id"])
      for side <- ~w(dominion exile), k <- ~w(warbot esper elementalist tank berserker stalker engineer spellslinger sonic), do: assert("sg-#{side}-#{k}" in keys)
      for side <- ~w(dominion exile), k <- ~w(medic brute frost reaper), do: assert("sg-#{side}-ateam-#{k}" in keys)

      kit_ids = doc()["trash"] |> Enum.flat_map(&Map.values(&1["creature_id"])) |> MapSet.new()

      for {_side, kinds} <- adv()["sides"] |> Enum.map(fn {k, v} -> {k, v["kinds"]} end), {kind, cid} <- kinds, kind not in ~w(probe tankguard) do
        assert cid in kit_ids, "no kit for #{kind} #{cid}"
      end
    end

    test "Level 1: the start, the portal, no lockout, the exits, the levels" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1233}} = BezgelorWorld.Instances.portal(51_593)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(36_869)
      assert Enum.count(doc()["entrances"], &(&1["kind"] == "exit_portal")) == 2
      assert Enum.count(Instances.spawns(doc(), :normal), &(&1.creature_id == 36_869 and &1.phase == 0)) == 2
      assert doc()["level"]["normal_creature_level"] == 30 and doc()["level"]["veteran_creature_level"] == 50

      for id <- [22_168, 22_176, 22_199, 21_549] do
        assert %{tier: tier} = BezgelorWorld.Loot.Profile.for_creature(id, 30), "creature #{id}"
        assert tier in [:group_boss, :group_elite, :elite], "creature #{id}: #{tier}"
      end
    end

    test "the A-team's rage and the places are in the data, labelled" do
      team = adv()["ateam"]
      assert team["in_memoriam"] == 52_873 and length(team["ids"]["exile"]) == 4 and length(team["ids"]["dominion"]) == 4
      assert labelled?(team["provenance"])
      places = adv()["places"]
      assert length(places["theatres"]) == 2 and labelled?(places["provenance"])

      for th <- places["theatres"] do
        assert length(th["troop_spots"]) == 5
        assert Enum.sort(Map.keys(th["entrances"])) == ["mid", "north", "south"] and Enum.sort(Map.keys(th["flags"])) == ["mid", "north", "south"]
      end
    end
  end

  # -- the data: events ---------------------------------------------------------------------------------------------------

  describe "the data: events" do
    test "every event has a definition and a template in world 1233; its chain and credit name its own objectives" do
      for id <- @event_ids do
        template = BezgelorData.PublicEvents.template(id)
        assert %{world_id: 1233} = template, "event #{id}"
        defn = Definitions.get(id)
        assert defn.scope == :instance and defn.start.kind == :script, "event #{id}"
        objectives = Enum.map(template.objectives, & &1.id)

        if spec = adv()["events"][to_string(id)] do
          for v <- spec["variants"], step <- v["chain"], o <- step, do: assert(o in objectives, "event #{id} chain objective #{o}")
        end

        for {o, _} <- defn.credit, do: assert(o in objectives, "event #{id} credit objective #{o}")
      end

      for {main, medals} <- [{173, [5231, 5232, 5233]}, {174, [5234, 5235, 5236]}] do
        d = Definitions.get(main)
        assert d.medal == :points and d.bonus == medals and d.thresholds == [1000, 2000, 3000]
      end
    end

    test "the twenty divisions are bound, each side's ten match its main event, and each has two variants (the first generator, Skywatch)" do
      bound = Registry.ids(:public_event)
      for id <- @divisions, do: assert(MapSet.member?(bound, id), "event #{id} has a script")

      for {side, range} <- @sides do
        assert adv()["sides"][side]["divisions"] == Enum.to_list(range)

        for id <- range do
          spec = adv()["events"][to_string(id)]
          assert spec["side"] == side and length(spec["variants"]) == 2
          [first, second] = spec["variants"]
          assert first["chain"] == second["chain"]
          assert first["phases"] != second["phases"]
          # four waves (and the extra one with the first) and the boss
          assert length(first["chain"]) == 5
          d = adv()["divisions"][to_string(id)]
          assert List.last(d["steps"])["kind"] == "boss"
          assert d["boss_objective"] in List.last(first["chain"])
        end
      end
    end

    test "the main events carry the medals, the generator bar, the waves, the fall back and the hold out of their side" do
      for {side, spec} <- adv()["sides"] do
        template = BezgelorData.PublicEvents.template(spec["main_event"])
        ids = Enum.map(template.objectives, & &1.id)

        for o <- [spec["waves_objective"], spec["integrity_objective"], spec["fall_back_objective"], spec["hold_out_objective"], spec["challenge_objective"]] ++ Map.values(spec["medal_objectives"]) do
          assert o in ids, "#{side}: objective #{o}"
        end

        assert Map.values(spec["medal_objectives"]) |> Enum.sort() == Definitions.get(spec["main_event"]).bonus |> Enum.sort()
      end
    end

    test "every creature that credits an objective is spawned by the variant that has the objective, at least as often as the objective needs" do
      spawns = Instances.spawns(doc(), :normal)

      for id <- @divisions, {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        defn = Definitions.get(id)
        template = BezgelorData.PublicEvents.template(id)
        phases = v["phases"] |> Map.values()
        mine = Enum.filter(spawns, &(&1.phase in phases))
        assert mine != [], "event #{id} variant #{vi}"

        for step <- v["chain"], o <- step, c = defn.credit[o], c != nil do
          needed = Map.get(defn.counts, o) || Enum.find_value(template.objectives, &if(&1.id == o, do: &1.count))
          have = Enum.count(mine, &(&1.creature_id in c.kill))
          assert have >= max(needed || 1, 1), "event #{id} variant #{vi} objective #{o}: needs #{needed}, spawns #{have} of #{inspect(c.kill)}"
        end
      end
    end

    test "the attackers are hostile to the defenders' players (the creature rows carry the same faction on both sides, so the spawns name it)" do
      for s <- Instances.spawns(doc(), :normal), s.role in ["attacker", "boss"] do
        assert s.faction1 in [170, 171]
      end

      dominion = Enum.filter(Instances.spawns(doc(), :normal), &(&1.phase >= 1000 + 57 * 20 and &1.phase < 1000 + 67 * 20 and &1.role in ["attacker", "boss"]))
      assert dominion != [] and Enum.all?(dominion, &(&1.faction1 == 170))
      assert BezgelorWorld.Faction.disposition(170, 167) == :hostile and BezgelorWorld.Faction.disposition(171, 166) == :hostile
    end

    test "each division is won on the pure event engine by crediting its objectives in chain order (both variants)" do
      for id <- @divisions, {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        template = BezgelorData.PublicEvents.template(id)
        defn = Definitions.get(id)
        {e, _} = PublicEvent.new(template, defn, 0)
        {e, _} = PublicEvent.join(e, %{guid: 1, character_id: 1, name: "T", class: 1, path: 0, level: 30}, 0)
        last = length(v["chain"]) - 1

        e =
          v["chain"]
          |> Enum.with_index()
          |> Enum.reduce(e, fn {step, i}, e ->
            e = Enum.reduce(step, e, fn o, e -> elem(PublicEvent.activate(e, o, 10), 0) end)
            e = Enum.reduce(step, e, fn o, e -> satisfy(e, id, o, defn) end)
            if i < last, do: assert(e.status == :active, "event #{id} variant #{vi}: ended after step #{i}")
            e
          end)

        assert e.status != :active or e.finished_at != nil or Enum.all?(List.flatten(v["chain"]), &(e.objectives[&1].status == :succeeded)), "event #{id} variant #{vi}"
      end
    end
  end

  # -- the pure parts -------------------------------------------------------------------------------------------------------

  describe "the troopers (pure)" do
    test "the tree: Grunt, three level-2 classes, six level-3 classes; health follows the spells' multipliers" do
      a = adv()
      assert Troops.children(a, "grunt") |> Enum.sort() == ~w(commando grenadier vanguard)
      assert Troops.children(a, "vanguard") |> Enum.sort() == ~w(engineer shock_troop)
      assert Troops.children(a, "commando") |> Enum.sort() == ~w(demolitionist sniper)
      assert Troops.children(a, "grenadier") |> Enum.sort() == ~w(medic pyro)
      assert Troops.max?(a, "medic") and not Troops.max?(a, "grunt")
      assert Troops.health(a, "grunt") == 9_535 and Troops.health(a, "vanguard") == round(9_535 * 1.15) and Troops.health(a, "sniper") == round(9_535 * 1.6)
      assert Troops.damage(a, "sniper", 2_000) > Troops.damage(a, "commando", 2_000) and Troops.damage(a, "commando", 2_000) > Troops.damage(a, "grunt", 2_000)
    end

    test "level-up: the default path is Vanguard then Engineer; a training spell chooses; nothing is above level 3" do
      a = adv()
      assert Troops.next(a, "grunt") == "vanguard" and Troops.next(a, "vanguard") == "engineer"
      assert Troops.next(a, "grunt", "commando") == "commando"
      assert Troops.next(a, "commando") == "sniper" and Troops.next(a, "grenadier") == "pyro"
      assert Troops.next(a, "grunt", "sniper") == "vanguard" or Troops.next(a, "grunt", "sniper") == "vanguard"
      assert Troops.next(a, "sniper") == nil
      assert Troops.training_choice(a, 34_333) == "commando" and Troops.training_choice(a, 34_338) == "medic" and Troops.training_choice(a, 1) == nil
      assert Troops.result_spell(a, "exile", "engineer") == 34_376 and Troops.result_spell(a, "dominion", "engineer") == 34_390
    end
  end

  describe "morale (pure)" do
    test "it drains with time and deaths; Weary at 60, Haggard at 30, Exhausted at 0; the auras are the difficulty's" do
      cfg = adv()["morale"]
      assert Morale.tier(100.0, cfg) == 0 and Morale.tier(61.0, cfg) == 0 and Morale.tier(60.0, cfg) == 1 and Morale.tier(30.0, cfg) == 2 and Morale.tier(0.0, cfg) == 3
      assert Morale.drain(100.0, cfg, 100) == 100.0 - cfg["drain_per_s"] * 100
      assert Morale.death(10.0, cfg) == 6.0 and Morale.death(2.0, cfg) == 0.0
      assert Morale.aura(cfg, 1, "normal") == 53_269 and Morale.aura(cfg, 2, "veteran") == 53_262 and Morale.aura(cfg, 3, "normal") == 53_271 and Morale.aura(cfg, 0, "normal") == nil
    end
  end

  describe "the exchange of blows (pure)" do
    @gen {0.0, 0.0, 0.0}
    defp att(guid, kind, at, mode, extra \\ %{}), do: %{guid: guid, pos: at, b: Map.merge(%{"mode" => mode, "range" => 20.0, "dps" => 200, "gen" => 0.5, "kind" => kind}, extra)}
    defp tro(guid, at, damage \\ 500), do: %{guid: guid, pos: at, kind: :trooper, damage: damage, range: 30.0, disabled?: false}
    defp opts(extra \\ %{}), do: Map.merge(%{generator: @gen, scale: 1.0, tick_ms: 2_000, plant_range: 14.0, sabotage_range: 24.0, buster_range: 12.0, planted: []}, extra)

    test "troopers hit the nearest attacker in reach; attackers hit the nearest defender in reach; nobody out of reach is hit" do
      r = Defence.exchange(%{attackers: [att(1, "rifle", {10.0, 0.0, 0.0}, "flag"), att(2, "rifle", {100.0, 0.0, 0.0}, "flag")], defenders: [tro(11, {20.0, 0.0, 0.0})]}, opts())
      assert r.to_attackers == %{1 => 500}
      assert r.to_defenders == %{11 => 400}
      assert r.generator == 0.0
    end

    test "a disabled turret does not fire" do
      turret = %{guid: 21, pos: {5.0, 0.0, 0.0}, kind: :turret, damage: 500, range: 40.0, disabled?: true}
      r = Defence.exchange(%{attackers: [att(1, "rifle", {10.0, 0.0, 0.0}, "flag")], defenders: [turret]}, opts())
      assert r.to_attackers == %{}
    end

    test "a tank within reach of the generator shells it and leaves the troopers; infantry with no defender in reach hit it too; the scale multiplies" do
      tank = att(1, "assault", {10.0, 0.0, 0.0}, "tank", %{"gen" => 0.45})
      r = Defence.exchange(%{attackers: [tank], defenders: [tro(11, {12.0, 0.0, 0.0})]}, opts())
      assert r.generator == 0.45 and r.to_defenders == %{}
      r = Defence.exchange(%{attackers: [tank], defenders: []}, opts(%{scale: 1.5}))
      assert_in_delta r.generator, 0.675, 1.0e-9

      rifle = att(2, "rifle", {10.0, 0.0, 0.0}, "flag", %{"gen" => 0.05})
      assert Defence.exchange(%{attackers: [rifle], defenders: []}, opts()).generator == 0.05
      assert Defence.exchange(%{attackers: [rifle], defenders: [tro(11, {12.0, 0.0, 0.0})]}, opts()).generator == 0.0
    end

    test "a saboteur plants once within range and sabotages the nearest turret in reach; a Bunker Buster that arrives destroys the generator" do
      sab = att(3, "saboteur", {8.0, 0.0, 0.0}, "saboteur")
      turret = %{guid: 21, pos: {15.0, 0.0, 0.0}, kind: :turret, damage: 500, range: 40.0, disabled?: false}
      r = Defence.exchange(%{attackers: [sab], defenders: [turret]}, opts())
      assert r.plant == [3] and r.sabotage == [21]
      assert Defence.exchange(%{attackers: [sab], defenders: []}, opts(%{planted: [3]})).plant == []

      buster = att(4, "buster", {5.0, 0.0, 0.0}, "buster")
      assert Defence.exchange(%{attackers: [buster], defenders: []}, opts()).arrived == [4]
      assert Defence.exchange(%{attackers: [att(4, "buster", {50.0, 0.0, 0.0}, "buster")], defenders: []}, opts()).arrived == []
    end

    test "toward walks to a point on the line" do
      {x, _y, z} = Defence.toward({0.0, 1.0, 0.0}, {30.0, 5.0, 40.0}, 10.0)
      assert_in_delta x, 6.0, 1.0e-9
      assert_in_delta z, 8.0, 1.0e-9
    end
  end

  describe "the run's pure helpers" do
    test "the side follows the faction; five of the ten divisions are drawn" do
      assert Siege.attackers_for(167) == "dominion" and Siege.attackers_for(166) == "exile"
      rounds = Siege.pick_rounds(adv(), "exile")
      assert length(rounds) == 5 and rounds == Enum.uniq(rounds) and Enum.all?(rounds, &(&1 in 67..76))
    end
  end

  # credit one objective through the engine the way the zone would
  defp satisfy(e, id, o, defn) do
    if e.status != :active or e.objectives[o].status == :succeeded do
      e
    else
      obj = e.objectives[o]
      n = PublicEvent.required(obj)
      c = defn.credit[o]

      cond do
        c && c.kill != [] ->
          credit_n(e, max(n, 1), fn e, k -> elem(PublicEvent.unit_killed(e, 10_000 + k, Enum.at(c.kill, rem(k, length(c.kill))), [], 1, 30), 0) end)

        obj.def.type == :timed_win ->
          elem(PublicEvent.tick(e, 10_000_000, %{}), 0)

        true ->
          flunk("event #{id} objective #{o} has nothing that credits it")
      end
    end
  end

  defp credit_n(e, n, fun), do: Enum.reduce(0..(n - 1)//1, e, fn k, e -> if e.status == :active, do: fun.(e, k), else: e end)
end
