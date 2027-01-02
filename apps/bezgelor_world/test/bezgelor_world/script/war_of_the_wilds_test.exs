defmodule BezgelorWorld.Script.WarOfTheWildsTest do
  @moduledoc """
  War of the Wilds to Level 2: the data (every boss, champion and kit labelled and bound once, the spells and creatures it names exist, the intro's chain against the
  client's objectives, the places, the numbers that come from the client) and the pure parts of the war (the level, the fronts, the exchange of blows, the medals, the
  strategy objectives).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.WarOfTheWilds, as: Wotw
  alias BezgelorWorld.Scripts.WarOfTheWilds.{Army, Boss, Champion, Control, Strategy}

  @intro %{170 => [508, 509, 510, 511, 512, 513, 514, 515, 516, 2473], 171 => [542, 543, 544, 545, 546, 547, 549, 550, 551, 2474]}
  @event_ids [158, 165, 170, 171, 175, 176]

  defp distance({x, z}, {a, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
  defp doc, do: Instances.for_world(1393)
  defp adv, do: doc()["adventure"]
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)
  defp ids_of(e), do: e["creature_id"] |> Map.values() |> Enum.uniq()
  defp scripted, do: doc()["encounters"] ++ doc()["units"] ++ doc()["trash"]

  # -- the data -------------------------------------------------------------------------------------------------------------------------------

  describe "the data: bosses, champions and kits" do
    test "six encounters, twenty champions and the kits, each with a labelled script, bound once" do
      assert length(doc()["encounters"]) == 6
      assert length(doc()["units"]) == 20
      assert length(doc()["trash"]) >= 15

      for e <- scripted() do
        assert labelled?(e["script"]["provenance"] || e["script"]["label"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- ids_of(e) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter, Boss, Champion] end)
          assert [{_, %{creature_id: ^id}}] = bound, "creature #{id} (#{e["id"]}) unbound or bound twice: #{inspect(bound)}"
        end
      end
    end

    test "the shrine bosses run the Boss module, the champions the Champion module" do
      by_id = Map.new(doc()["encounters"], &{&1["id"], &1})
      for id <- ~w(hoarfrost corrupter glaciax), do: assert(by_id[id]["script"]["module"] == "WarOfTheWilds.Boss")
      for e <- doc()["units"], do: assert(e["script"]["module"] == "WarOfTheWilds.Champion")
      assert [{Boss, _}] = Registry.lookup(:creature, 25_970)
      assert [{Champion, _}] = Registry.lookup(:creature, 25_710)
    end

    test "every ability and phase carries a label and a basis; the targets are the runner's" do
      for e <- doc()["encounters"] ++ doc()["units"] ++ doc()["trash"], enc = script_of(e) do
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
        for e <- scripted(), a <- script_of(e)["abilities"] ++ auto.(script_of(e)), spell = a["spell4_id"], is_integer(spell), BezgelorData.Store.get(:spells, spell) == :error,
            do: {e["id"], a["name"], spell}

      assert missing == []

      for e <- scripted(), enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(hz["creature"])))

        for a <- Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")

      block = adv()
      spells = Enum.flat_map(block["spells"], fn {_k, v} -> List.flatten(spell_ids(v)) end)
      for spell <- spells, do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
      for {_k, u} <- block["units"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(u["creature"]), "unit #{u["creature"]}")
      for {_k, cid} <- Map.drop(block["creatures"], ~w(huts guard)), do: assert({:ok, _} = BezgelorData.Store.get_creature_full(cid), "creature #{cid}")
    end

    test "tuning: the health of the archived pages (reference), the retail damage scale 1.0" do
      by_id = Map.new(doc()["encounters"], &{&1["id"], &1})
      health = %{"hoarfrost" => {255_850, 1_176_680}, "corrupter" => {242_850, 1_118_140}, "glaciax" => {264_520, 1_176_680}, "chieftain" => {115_114, 331_184}}

      for {id, {n, v}} <- health do
        t = script_of(by_id[id])["tuning"]
        assert t["normal"]["health"] == n and t["veteran"]["health"] == v, "#{id}: #{inspect(t)}"
        assert t["normal"]["damage_scale"] == 1.0
      end

      assert script_of(by_id["giant_totem"])["tuning"]["normal"]["health"] == 285_761
      assert script_of(by_id["giant_totem"])["tuning"]["veteran"]["health"] == 825_002
      # each shrine boss has interrupt armor 1
      for id <- ~w(hoarfrost corrupter glaciax), do: assert(script_of(by_id[id])["interrupt_armor"] == 1, id)
    end

    test "ten classes of champions on each side; the Dominion-named have veteran rows, the Exile-named use the Dominion counterpart's page for what was not archived" do
      for side <- ~w(dominion exile) do
        roster = adv()["champions"]["roster"][side]
        assert length(roster) == 10
        assert roster |> Enum.map(& &1["key"]) |> Enum.sort() == ~w(engineer_bot engineer_pyro esper_cc esper_pet medic slinger_dps slinger_heal stalker_ganker stalker_zerk warrior)
        assert Enum.count(roster, & &1["healer"]) == 3
      end

      dom = Map.new(adv()["champions"]["roster"]["dominion"], &{&1["key"], &1})
      assert dom["warrior"]["creature"] == 25_710 and dom["warrior"]["veteran"] == 52_436
      exi = Map.new(adv()["champions"]["roster"]["exile"], &{&1["key"], &1})
      assert exi["warrior"]["creature"] == 25_733

      by_id = Map.new(doc()["units"], &{&1["id"], &1})
      # Adora's own veteran page was not archived: Zappo's (71,490) stands in
      assert script_of(by_id["champion-exile-slinger_heal"])["tuning"]["veteran"]["health"] == 71_490
      assert by_id["champion-exile-slinger_heal"]["script"]["basis"] =~ "counterpart"
    end

    test "Request Assistance (the AI version, 32069) is in every champion's rotation; the healers' heals are the map script's" do
      for e <- doc()["units"], do: assert(Enum.any?(script_of(e)["abilities"], &(&1["spell4_id"] == 32_069)), e["id"])
    end
  end

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id

  defp spell_ids(v) when is_integer(v), do: [v]
  defp spell_ids(v) when is_list(v), do: Enum.flat_map(v, &spell_ids/1)
  defp spell_ids(v) when is_map(v), do: Enum.flat_map(Map.values(v), &spell_ids/1)
  defp spell_ids(_), do: []

  describe "the data: events, places and rules" do
    test "the intro's chains are the client's objectives of events 170 and 171, in the order of their texts, each credited" do
      for {event, objectives} <- @intro do
        rows = doc()["objectives"] |> Enum.filter(&(&1["event_id"] == event)) |> Enum.map(& &1["objective_id"]) |> Enum.sort()
        assert rows == objectives, "event #{event}"
        chain = adv()["events"][to_string(event)]["variants"] |> hd() |> Map.fetch!("chain")

        # out of the cave with the professor (513 / 547) before the Skeech are observed there (511 / 545) and the control point beyond is cleared (512 / 546)
        [meet, rootbrutes, build, observe, moodies, follow | rest] = objectives
        assert List.flatten(chain) == [meet, rootbrutes, build, follow, observe, moodies | rest]
        defn = Definitions.get(event)
        assert defn.credit != %{} and defn.counts != %{}
        assert Map.take(defn.counts, [meet, rootbrutes]) == %{meet => 1, rootbrutes => 3}
      end
    end

    test "the intro's first people stand where the client's direction arrows of their steps point, and the group arrives apart from them" do
      for {event, [meet, rootbrutes, build, _observe, _moodies, follow | _]} <- @intro do
        defn = Definitions.get(event)
        # (QuestDirection 701 and 702 for a player in the cavern, zone 4361)
        assert defn.locations == %{meet => 20_262, rootbrutes => 20_275, build => 20_275}
        assert defn.radii == %{follow => 12.0}

        for {objective, step} <- [{meet, 0}, {rootbrutes, 1}, {build, 2}] do
          {:ok, wl} = BezgelorData.get_world_location(defn.locations[objective])

          phase =
            adv()["events"][to_string(event)]["variants"]
            |> hd()
            |> get_in(["phases", to_string(step)])

          here =
            for %{"phase" => ^phase, "position" => [x, _, z]} <- doc()["spawns"],
                do: distance({x, z}, {wl.position0, wl.position2})

          assert here != [] and Enum.all?(here, &(&1 <= 7.0)),
                 "objective #{objective}: #{inspect(here)}"
        end
      end

      start = Instances.start(doc())
      assert start.world_location_id == 38_048
      {x, _, z} = start.position

      for %{"role" => "enemy", "position" => [ex, _, ez]} <- doc()["spawns"],
          do: assert(distance({x, z}, {ex, ez}) > 30.0, "an enemy where the group arrives")
    end

    test "the definitions of the six events are written, with the medal carriers of the adventure's own" do
      for id <- @event_ids, do: assert(Map.has_key?(Definitions.all(), id), "event #{id}")
      d = Definitions.get(158)
      assert d.medal == :points and d.bonus == [5228, 5229, 5230] and d.thresholds == [1000, 2000, 3000]
      assert Definitions.get(175).sequence == [] and Definitions.get(176).sequence == []
    end

    test "the objectives of the strategy events are the client's seven, with their failure times" do
      for {event, side} <- [{175, "exile"}, {176, "dominion"}] do
        by = adv()["sides"][side]["strategy"]
        rows = Enum.filter(doc()["objectives"], &(&1["event_id"] == event))
        assert rows |> Enum.map(& &1["objective_id"]) |> Enum.sort() == by |> Map.values() |> Enum.sort()
        times = Map.new(rows, &{&1["objective_id"], &1["fail_ms"]})
        for {k, ms} <- adv()["strategy"]["timers_ms"], do: assert(times[by[k]] == ms, "#{side} #{k}")
      end
    end

    test "13 control points, the first the intro's retake point; the shrines are the three anchors" do
      ts = adv()["places"]["totems"]
      assert length(ts) == 13
      assert Enum.map(ts, & &1["index"]) == Enum.to_list(1..13)
      assert hd(ts)["position"] == [4689.72, -731.53, -5644.19]
      assert Enum.count(ts, &(&1["initial"] == "neutral")) == 7 and Enum.count(ts, &(&1["initial"] == "moodie")) == 6
      shrines = adv()["places"]["shrines"]
      assert shrines |> Map.values() |> Enum.map(& &1["wl"]) |> Enum.sort() == [37_995, 37_996, 37_997]
      assert shrines["hoarfrost"]["position"] == [4349.39, -746.32, -5608.4]
      # every point of the route is labelled
      for t <- ts, do: assert(labelled?(t["provenance"]) and is_binary(t["basis"]))
    end

    # A control point was too high to reach (report 1781): the places had been drawn without the map's terrain.
    test "the other twelve stand where the retail totems stood, on the floor of the adventure's map" do
      # {x, z}: the dots of the archived pages of the Energy Node, the Moodie Totem and the Skeech Totem (whole metres, cut toward zero);
      # y: the map's floor there
      retail = %{
        2 => {4510, -737.81, -5727},
        3 => {4549, -741.97, -5484},
        4 => {4472, -742.75, -5555},
        5 => {4455, -716.5, -5284},
        6 => {4398, -720.31, -5294},
        7 => {4312, -750.84, -5692},
        8 => {4168, -723.59, -5695},
        9 => {4242, -746.06, -5561},
        10 => {4133, -745.72, -5566},
        11 => {4199, -703.41, -5304},
        12 => {4152, -736.97, -5447},
        13 => {3997, -726.16, -5481}
      }

      for %{"index" => i, "position" => [x, y, z], "field_provenance" => provenance} <-
            tl(adv()["places"]["totems"]) do
        {rx, ry, rz} = retail[i]
        assert {trunc(x), trunc(z)} == {rx, rz}, "control point #{i} stands at #{x}, #{z}"
        assert_in_delta y, ry, 0.3, "control point #{i} stands at #{y}, the floor is at #{ry}"

        assert %{"position" => "reference", "initial" => "guess", "guarded" => "guess"} =
                 provenance
      end

      # The armies march by the numbers (`Control.skeech_front/1`): toward the Moodie lair, and not to and fro across the
      # map. By distance from the lair alone the way was 2,553 m: the point by the giant's shrine lay between the
      # village and the two by the spider's, 432 m and 462 m from its neighbours.
      ground = fn [x1, _, z1], [x2, _, z2] -> :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2) end
      places = Enum.map(adv()["places"]["totems"], & &1["position"])
      legs = Enum.zip_with(places, tl(places), ground)
      assert_in_delta Enum.sum(legs), 2_271, 5
      assert Enum.max(legs) < 410

      lair = adv()["places"]["moodie_base"]["totem"]
      [first | _] = from_lair = Enum.map(places, &ground.(&1, lair))
      assert first == Enum.max(from_lair) and List.last(from_lair) == Enum.min(from_lair)
    end

    test "Level 1: the start, the portal, no lockout, the exits, the levels" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1393}} = BezgelorWorld.Instances.portal(52_541)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(36_869)
      assert Enum.count(doc()["entrances"], &(&1["kind"] == "exit_portal")) == 2
      assert Enum.count(Instances.spawns(doc(), :normal), &(&1.creature_id == 36_869 and &1.phase == 0)) == 2
      assert doc()["level"]["normal_creature_level"] == 25 and doc()["level"]["veteran_creature_level"] == 50
      assert doc()["group_size"]["max"] == 5
    end

    test "the numbers that come from the client are in the data" do
      c = adv()["control"]
      assert c["dark_energy"] == %{"0" => 1.0, "1" => 0.95, "2" => 0.95, "3" => 0.8, "4" => 0.8, "5" => 0.65, "6" => 0.65, "7" => 0.5, "8" => 0.5, "9" => 0.35, "10" => 0.35}
      assert c["promotion"]["cost"] == %{"2" => 5, "3" => 10} and c["levels"] == 10
      assert adv()["lua"]["show"] == 64 and adv()["lua"]["kdr"] == 87 and adv()["lua"]["level"] == 67
      assert adv()["medals"]["carriers"] == %{"bronze" => 5228, "silver" => 5229, "gold" => 5230}
      assert adv()["strategy"]["thresholds"] == %{"normal" => [10, 15], "veteran" => [5, 10]}
    end
  end

  # -- the pure parts -------------------------------------------------------------------------------------------------------------------------------

  describe "Control: levels, fronts, caps" do
    setup do
      {:ok, cfg: adv()["control"], army: adv()["army"]}
    end

    test "the level is a hundred points; the progress the rest; ten is the top", %{cfg: cfg} do
      assert Control.level(cfg, 0.0) == 0 and Control.level(cfg, 99.9) == 0 and Control.level(cfg, 100.0) == 1 and Control.level(cfg, 950.0) == 9
      assert Control.level(cfg, 1000.0) == 10 and Control.level(cfg, 5000.0) == 10
      assert Control.progress(cfg, 250.0) == 50 and Control.progress(cfg, 1000.0) == 100
    end

    test "the Chieftain's Dark Energy factor steps down with the level (Spell4 31711)", %{cfg: cfg} do
      assert Enum.map(0..10, &Control.dark_energy(cfg, &1)) == [1.0, 0.95, 0.95, 0.8, 0.8, 0.65, 0.65, 0.5, 0.5, 0.35, 0.35]
      assert Control.dark_energy(cfg, 14) == 0.35
    end

    test "points: a capture, a shrine, a champion, five Moodies, and the hold", %{cfg: cfg} do
      assert Control.points(cfg, :capture) == 40.0 and Control.points(cfg, :shrine) == 80.0 and Control.points(cfg, :champion) == 15.0
      assert Control.points(cfg, {:moodies, 5}) == 1.0
      assert Control.hold(cfg, 10, 60) == 60.0
    end

    test "the fronts: the Skeech go to the first point they do not hold, the Moodies to the last one the Skeech hold", %{cfg: _} do
      nodes = %{1 => :skeech, 2 => :skeech, 3 => :neutral, 4 => :moodie, 5 => :moodie}
      assert Control.skeech_front(nodes) == 3 and Control.moodie_front(nodes) == 2
      assert Control.skeech_front(%{1 => :skeech, 2 => :skeech}) == :lair
      assert Control.moodie_front(%{1 => :moodie}) == :base
      assert Control.held(nodes, :skeech) == 2 and Control.held(nodes, :moodie) == 2
    end

    test "the army grows with the points held, to a cap", %{army: cfg} do
      assert Control.cap(cfg, :skeech, 0) == 8 and Control.cap(cfg, :skeech, 3) == 14 and Control.cap(cfg, :skeech, 13) == 34
      assert Control.cap(cfg, :moodie, 13) == 28
    end
  end

  describe "Army: the exchange of blows" do
    test "a unit hits the nearest enemy in its range, damage a second times the tick, the difficulty's scale on top" do
      units = [
        %{guid: 1, side: :skeech, pos: {0.0, 0.0, 0.0}, dps: 300, range: 10.0},
        %{guid: 2, side: :moodie, pos: {5.0, 0.0, 0.0}, dps: 200, range: 10.0},
        %{guid: 3, side: :moodie, pos: {8.0, 0.0, 0.0}, dps: 200, range: 10.0},
        %{guid: 4, side: :skeech, pos: {100.0, 0.0, 0.0}, dps: 300, range: 10.0}
      ]

      assert Army.exchange(units, tick_ms: 2000) == %{2 => 600, 1 => 800}
      assert Army.exchange(units, tick_ms: 2000, scale: %{skeech: 2.0, moodie: 1.0}) == %{2 => 1200, 1 => 800}
    end

    test "a structure is hit from its edge; one out of reach is not hit" do
      units = [
        %{guid: 1, side: :skeech, pos: {0.0, 0.0, 0.0}, dps: 100, range: 5.0},
        %{guid: 9, side: :moodie, pos: {15.0, 0.0, 0.0}, dps: 0, range: 0, radius: 12.0}
      ]

      assert Army.exchange(units, tick_ms: 1000) == %{9 => 100}
      assert Army.exchange(List.update_at(units, 1, &%{&1 | pos: {40.0, 0.0, 0.0}}), tick_ms: 1000) == %{}
    end

    test "the Moodies' squad: basic units, tier 2 from four points held, a tier 3 of an upgraded line from eight" do
      assert Army.moodie_squad(0, %{}, 2) == ["moodie_basic", "moodie_basic"]
      assert Army.moodie_squad(4, %{}, 2) == ["moodie_shaman", "moodie_basic"]
      assert Army.moodie_squad(9, %{"magic" => 2}, 3) == ["moodie_warrior", "moodie_blood_shaman", "moodie_basic"]
    end

    test "spot is the same for a guid every time, within the radius; toward walks the distance" do
      p = Army.spot({100.0, 0.0, 100.0}, 42, 6.0)
      assert p == Army.spot({100.0, 0.0, 100.0}, 42, 6.0)
      assert Army.dist(p, {100.0, 0.0, 100.0}) <= 9.1
      assert_in_delta Army.dist(Army.toward({0.0, 0.0, 0.0}, {30.0, 0.0, 40.0}, 10.0), {0.0, 0.0, 0.0}), 10.0, 0.001
    end
  end

  describe "Army: the ways on foot" do
    # An L: 100 m east, then 100 m north, and a blind end off its corner.
    @bend %{
      "points" => [
        [0.0, 0.0, 0.0],
        [50.0, 2.0, 0.0],
        [100.0, 0.0, 0.0],
        [100.0, 0.0, 100.0],
        [150.0, 0.0, 0.0]
      ],
      "lines" => [[0, 1, 2], [2, 3], [2, 4]]
    }

    defp bend, do: Army.network(@bend)

    defp steps(from, way), do: Enum.zip([from | way], way)

    defp length_of(from, way),
      do:
        steps(from, way)
        |> Enum.map(fn {{x1, y1, z1}, {x2, y2, z2}} ->
          :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
        end)
        |> Enum.sum()

    test "a unit takes the road, not the straight line, from where it stands to its place" do
      flat = fn way -> Enum.map(way, fn {x, _, z} -> {round(x), round(z)} end) end

      assert flat.(Army.way(bend(), {25.0, 1.0, 3.0}, {103.0, 0.0, 90.0})) == [
               {25, 0},
               {50, 0},
               {100, 0},
               {100, 90},
               {103, 90}
             ]

      # both on one stretch of the road, either way along it
      assert flat.(Army.way(bend(), {99.0, 0.0, 20.0}, {101.0, 0.0, 80.0})) == [
               {100, 20},
               {100, 80},
               {101, 80}
             ]

      assert flat.(Army.way(bend(), {101.0, 0.0, 80.0}, {99.0, 0.0, 20.0})) == [
               {100, 80},
               {100, 20},
               {99, 20}
             ]
    end

    test "a place at hand, and a map without roads, is gone to straight" do
      assert Army.way(bend(), {0.0, 0.0, 0.0}, {8.0, 0.0, 6.0}) == [{8.0, 0.0, 6.0}]

      assert Army.way(Army.network(nil), {0.0, 0.0, 0.0}, {80.0, 0.0, 60.0}) == [
               {80.0, 0.0, 60.0}
             ]
    end

    test "the network and the ways to a place are worked out once, not for every order" do
      # (whoever asks first builds it, and holds their own copy of what is kept)
      Wotw.roads()
      roads = Wotw.roads()
      # the same term, not one like it
      assert :erts_debug.same(roads, Wotw.roads())

      p = adv()["places"]
      at = fn [x, y, z] -> {x / 1, y / 1, z / 1} end
      [first, second | _] = Enum.map(p["totems"], &at.(&1["position"]))
      base = at.(p["skeech_base"]["spawn"])
      lair = at.(p["moodie_base"]["spawn"])

      kept = fn ->
        for {{Army, :towards, id, to}, ways} <- :persistent_term.get(),
            id == roads.id,
            into: %{},
            do: {to, ways}
      end

      Army.way(roads, base, second)
      after_one = kept.()
      assert after_one != %{}

      # to the same place from elsewhere: nothing new, and what is there is not made again
      for from <- [first, lair, at.(p["village_gate"])], do: Army.way(roads, from, second)
      after_more = kept.()
      assert Map.keys(after_more) == Map.keys(after_one)
      assert Enum.all?(after_one, fn {to, ways} -> :erts_debug.same(ways, after_more[to]) end)

      assert Enum.all?(after_one, fn {to, ways} ->
               :erts_debug.same(ways, Army.towards(roads, to))
             end)
    end

    test "a unit is told the next metres of its way; a short way to its end" do
      from = {0.0, 0.0, 0.0}
      way = [{10.0, 0.0, 0.0}, {10.0, 0.0, 30.0}]
      assert Army.ahead(way, from, 25.0) == [{10.0, 0.0, 0.0}, {10.0, 0.0, 15.0}]
      assert Army.ahead(way, from, 100.0) == way
    end

    test "the roads join every place of the war over ground that can be walked" do
      p = adv()["places"]
      at = fn [x, y, z] -> {x / 1, y / 1, z / 1} end
      points = Enum.map(p["totems"], &at.(&1["position"]))
      base = at.(p["skeech_base"]["spawn"])
      lair = at.(p["moodie_base"]["spawn"])
      stops = [base, at.(p["village_gate"])] ++ points ++ [lair]
      assert labelled?(p["roads"]["provenance"])
      roads = Army.network(p["roads"])

      for {from, to} <- Enum.zip(stops, tl(stops)) do
        way = Army.way(roads, from, to)
        assert List.last(way) == to
        # none of the ways goes far about
        assert length_of(from, way) < 1.4 * Army.dist(from, to) + 10

        # (the straight line from the fourth point to the fifth went 37 m under a hill; no step here is steeper than a unit can walk)
        for {{_, y1, _} = a, {_, y2, _} = b} <- steps(from, way) do
          assert abs(y1 - y2) <= 0.9 * Army.dist(a, b) + 0.8,
                 "from #{inspect(a)} to #{inspect(b)}"
        end
      end

      # the march over all 13 points
      march =
        Enum.zip(points, tl(points))
        |> Enum.map(fn {a, b} -> length_of(a, Army.way(roads, a, b)) end)

      assert_in_delta Enum.sum(march), 2_531, 10
      assert_in_delta Enum.max(march), 536, 5

      # the shrines, where the champions go
      for {_key, sh} <- p["shrines"],
          do: assert(length(Army.way(roads, lair, at.(sh["position"]))) > 5)
    end
  end

  describe "Strategy: when, which, and the medals" do
    test "the first objective comes at 10 captures (5 on veteran), the second at 15 (10), or ten minutes after the last" do
      cfg = adv()["strategy"]
      st = %{done: 0, captures: 9, since_ms: 1000, running: false}
      refute Strategy.due?(cfg, "normal", st)
      assert Strategy.due?(cfg, "normal", %{st | captures: 10})
      assert Strategy.due?(cfg, "veteran", %{st | captures: 5})
      assert Strategy.due?(cfg, "normal", %{st | since_ms: 600_000})
      refute Strategy.due?(cfg, "normal", %{st | captures: 99, running: true})
      assert Strategy.due?(cfg, "normal", %{st | done: 1, captures: 15})
      refute Strategy.due?(cfg, "normal", %{st | done: 1, captures: 14})
      refute Strategy.due?(cfg, "normal", %{st | done: 2, captures: 99})
    end

    test "never the same twice; the nodes and the shrine only as the first" do
      cfg = adv()["strategy"]
      first = for _ <- 1..60, do: Strategy.pick(cfg, [])
      assert Enum.sort(Enum.uniq(first)) == Enum.sort(cfg["pool"])
      second = for _ <- 1..60, do: Strategy.pick(cfg, ["survive"])
      refute "nodes3" in second or "shrine" in second
      assert "survive" not in second
      assert Strategy.pick(cfg, cfg["pool"]) == nil
    end

    test "medals: bronze for completing, silver for 5 kills over the deaths, 13 points and one optional, gold two" do
      m = adv()["medals"]
      t = fn kills, deaths, held, opt -> Strategy.medal_tiers(m, %{kills: kills, deaths: deaths, held: held, optionals: opt}) end
      assert t.(0, 0, 0, 0) == %{"bronze" => true, "silver" => false, "gold" => false}
      assert t.(5, 0, 13, 1) == %{"bronze" => true, "silver" => true, "gold" => false}
      assert t.(6, 1, 13, 2) == %{"bronze" => true, "silver" => true, "gold" => true}
      assert t.(5, 1, 13, 2) == %{"bronze" => true, "silver" => false, "gold" => false}
      assert t.(9, 0, 12, 2)["silver"] == false
      assert Strategy.failed_carriers(m, t.(5, 0, 13, 1)) == [5230]
      assert Enum.sort(Strategy.failed_carriers(m, t.(0, 0, 0, 0))) == [5229, 5230]
    end
  end

  describe "the team" do
    test "the Warrior and the Medic always, a second healer, two more; never the same class twice" do
      roster = adv()["champions"]["roster"]["dominion"]
      for _ <- 1..40 do
        team = Wotw.pick_team(roster)
        keys = Enum.map(team, & &1["key"])
        assert length(team) == 5 and length(Enum.uniq(keys)) == 5
        assert "warrior" in keys and "medic" in keys
        assert Enum.count(team, & &1["healer"]) >= 2
      end
    end

    test "an Exile player faces the Dominion, a Dominion player the Exile" do
      assert Wotw.side_for(167) == "exile" and Wotw.side_for(166) == "dominion"
      assert adv()["sides"]["exile"]["champions"] == "dominion" and adv()["sides"]["exile"]["champion_faction"] == 170
      assert adv()["sides"]["dominion"]["champions"] == "exile" and adv()["sides"]["dominion"]["champion_faction"] == 171
    end
  end
end
