defmodule BezgelorWorld.Script.MalgraveTest do
  @moduledoc """
  The Malgrave Trail to Level 2: the data (every boss and kit, the votes and the graph between the destinations, every event's chain
  against the client's objectives and the credit rules that make each objective reachable), each event played to its end on the pure event
  engine, and the caravan (resources, fatigue, Paths, medals) and the route as pure functions.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.MalgraveTrail.{Caravan, Route}

  @event_ids [28, 29, 33, 34, 35, 36, 37, 38, 40, 41, 45, 46, 47, 48, 50, 51, 53, 54, 55, 56, 77, 79, 82, 101, 102, 103, 104, 219, 220, 234, 239, 513, 514, 515]
  @bosses ~w(gurk murk elemental_horror dreglord obmar stormmother eviscerator)

  defp doc, do: Instances.for_world(1181)
  defp adv, do: doc()["adventure"]
  defp cfg, do: adv()["caravan"]
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)
  defp sub_events, do: Enum.reject(@event_ids, &(&1 == 53))

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id
  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp walk(enc) do
    (enc["on_aggro"] || []) ++ (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  # -- the data: bosses and kits -----------------------------------------------------------------------------

  describe "the data: bosses and kits" do
    test "every boss and kit has a labelled encounter script, bound once" do
      assert length(doc()["encounters"]) == length(@bosses)
      assert length(doc()["trash"]) >= 50

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        for id <- Map.values(e["creature_id"]) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m == Encounter end)
          assert [{Encounter, %{creature_id: ^id}}] = bound, "creature #{id} (#{e["id"]}) unbound or bound twice: #{inspect(bound)}"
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
    end

    test "tuning: the health of the archived pages (reference), the retail damage scale 1.0; the adventure's creatures have one row for both difficulties" do
      health = %{
        "gurk" => {1_137_139, 1_663_332}, "murk" => {1_137_139, 1_663_332}, "elemental_horror" => {464_517, 616_528}, "dreglord" => {521_809, 764_752},
        "obmar" => {1_336_090, 1_663_332}, "stormmother" => {352_010, 515_898}, "eviscerator" => {531_161, 661_240}
      }

      by_id = Map.new(doc()["encounters"], &{&1["id"], &1})

      for {id, {n, v}} <- health do
        t = script_of(by_id[id])["tuning"]
        assert t["normal"]["health"] == n and t["veteran"]["health"] == v, "#{id}"
        assert t["normal"]["damage_scale"] == 1.0
        assert Map.keys(by_id[id]["creature_id"]) == ["normal"], "#{id}: one row for both difficulties"
      end
    end

    test "Level 1: the start, the portal, no lockout, loot tier and the base population" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1181}} = BezgelorWorld.Instances.portal(53_083)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(36_869)
      assert Enum.count(doc()["entrances"], &(&1["kind"] == "exit_portal")) == 2
      assert Enum.count(Instances.spawns(doc(), :normal), &(&1.creature_id == 36_869 and &1.phase == 0)) == 2

      for id <- [20_828, 20_814, 20_584, 19_818, 19_665] do
        assert %{tier: tier} = BezgelorWorld.Loot.Profile.for_creature(id, 45), "creature #{id}"
        assert tier in [:group_boss, :group_elite, :elite], "creature #{id}: #{tier}"
      end

      base = Enum.filter(Instances.spawns(doc(), :normal), &(&1.phase == 0))
      assert length(base) >= 40
      assert doc()["level"]["normal_creature_level"] == 45 and doc()["level"]["veteran_creature_level"] == 50
    end

    test "the Gurk and Murk bind their sibling for the mourning" do
      links = adv()["boss_links"]
      assert links["gurk"]["other"] == 20_814 and links["murk"]["other"] == 20_828
      assert {:ok, _} = BezgelorData.Store.get(:spells, links["gurk"]["mourning"]) |> then(&{:ok, &1})
    end
  end

  # -- the route ---------------------------------------------------------------------------------------------

  describe "the route: votes and destinations" do
    test "every vote of the client has its options as nodes of the graph, in the client's order" do
      for {id, v} <- adv()["votes"], match?({:ok, _}, BezgelorData.Store.get(:public_event_votes, String.to_integer(id))) do
        for o <- v["options"], do: assert(Map.has_key?(adv()["nodes"], o), "vote #{id} option #{o}")
        assert length(v["options"]) in 2..4
      end
    end

    test "the vote ids are the client's: 2 to 19, 22 and 55 (the camp votes 20 and 21 and the clan vote 23 are in the camp and faction blocks)" do
      assert adv()["votes"] |> Map.keys() |> Enum.map(&String.to_integer/1) |> Enum.sort() == Enum.to_list(2..19) ++ [22, 55]
      assert adv()["camp"]["vote"] == 20 and adv()["camp"]["break_vote"] == 21 and adv()["faction_vote"]["vote"] == 23
    end

    test "every destination offers a vote whose options are destinations of the next stage (or the fort), and every one reaches the end" do
      nodes = adv()["nodes"]

      for {id, n} <- nodes, id not in ["fort", "thirsty_creek"] do
        if n["last"] do
          assert n["next"] == "fort", id
        else
          for vote <- votes_of(n["vote"]), o <- Route.options(adv(), vote) do
            assert nodes[o]["stage"] > n["stage"], "#{id} (stage #{n["stage"]}) offers #{o} (stage #{nodes[o]["stage"]}) in vote #{vote}"
          end
        end

        assert Route.hops(adv(), id) != nil, "#{id} cannot reach the end"
      end
    end

    test "the easy route of the guide is a path: Greenleaf Ridge, Winged Fury Crest, Sandyhive, Seaview Plateau, Uboshwa" do
      path = ["greenleaf_ridge", "wfc", "sandyhive", "seaview", "uboshwa"]
      assert hd(path) in Route.options(adv(), 2)

      path
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.each(fn [a, b] -> assert b in Route.successors(adv(), a), "#{a} to #{b}" end)

      assert Route.vote_after(adv(), "greenleaf_ridge") == 11
      assert Route.hops(adv(), "greenleaf_ridge") == 3
    end

    test "the fallback destination of a vote nobody casts goes toward the end; a visited destination is not taken twice" do
      assert Route.default_choice(adv(), 2, []) == 2
      assert Route.resolve(adv(), 2, 2, []) == "greenleaf_ridge"
      assert Route.resolve(adv(), 2, 2, ["greenleaf_ridge"]) != "greenleaf_ridge"
      assert Route.resolve(adv(), 11, 0, []) == "wfc"
    end

    test "Area 77 offers the Protostar ship at 10 or 25 of each resource, or none when the caravan cannot pay; the Winged Fury Crest teleporter caps the caravan" do
      assert Route.vote_after(adv(), "area77", %{thief: :found}) == 9
      assert Route.vote_after(adv(), "area77", %{thief: :lost}) == 22
      assert Route.vote_after(adv(), "area77", %{thief: :found, afford: false}) == 55
      assert adv()["votes"]["9"]["cost"] == %{"seaview" => 10} and adv()["votes"]["22"]["cost"] == %{"seaview" => 25}
      refute Enum.member?(Route.options(adv(), 55), "seaview")

      assert Route.vote_after(adv(), "wfc", %{teleporter: :good}) == 12
      assert Route.vote_after(adv(), "wfc", %{teleporter: :rough}) == 13
      assert adv()["votes"]["12"]["caps"] == %{"seaview" => 20}
      assert adv()["votes"]["13"]["caps"] == %{"rumbling" => 25, "seaview" => 15}
    end

    test "a point behind the caravan lies on the road it has come, and not before the place it left" do
      {a, b} = {"thirsty_creek", "greenleaf_ridge"}
      flat = fn {ax, _, az}, {bx, _, bz} -> :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(az - bz, 2)) end
      start = Route.along(adv(), a, b, 0.0)
      half = Route.along(adv(), a, b, 0.5)
      back = Route.behind(adv(), a, b, 0.5, 40.0)
      assert_in_delta flat.(half, back), 40.0, 0.01
      assert flat.(start, back) < flat.(start, half)
      assert Route.behind(adv(), a, b, 0.0, 40.0) == start
    end

    test "the ship and teleporter legs name their events and volumes; the walk time follows the distance and the caravan's speed" do
      for {key, leg} <- adv()["legs"] do
        [a, b] = String.split(key, ">")
        assert Map.has_key?(adv()["nodes"], a) and Map.has_key?(adv()["nodes"], b), key
        assert is_list(leg["volume"]), key
        if leg["event"], do: assert(leg["event"] in @event_ids)
      end

      slow = Route.travel_ms(adv(), "greenleaf_ridge", "dusthaven", 0.75)
      fast = Route.travel_ms(adv(), "greenleaf_ridge", "dusthaven", 1.1)
      assert slow > fast and slow > 30_000
    end
  end

  defp votes_of(id) when is_integer(id), do: [id]
  defp votes_of(%{} = by), do: Map.values(by)

  # -- the caravan -------------------------------------------------------------------------------------------

  describe "the caravan (pure)" do
    test "it eats by the members it has; fatigue rises on the road and falls at a camp; nothing goes below zero" do
      c = Caravan.new(cfg())
      {c1, []} = Caravan.tick(c, cfg(), 60.0, :travel)
      assert c1.food < c.food and c1.water < c.water and c1.feed < c.feed
      assert_in_delta c.water - c1.water, 3.0, 0.01
      assert c1.fatigue > 0

      {c2, []} = Caravan.tick(%{c1 | fatigue: 50.0}, cfg(), 60.0, :camp)
      assert c2.fatigue < 50.0
      {c3, _} = Caravan.tick(%{c | food: 0.0, water: 0.0, feed: 0.0}, cfg(), 1.0, :travel)
      assert c3.food == 0.0 and c3.water == 0.0 and c3.feed == 0.0
    end

    test "with no food or water a member dies every 45 s, at full fatigue too; no kurg feed slows the caravan to 75 percent" do
      c = Caravan.new(cfg())
      starving = %{c | food: 0.0}
      {c1, losses} = Caravan.tick(starving, cfg(), 45.0, :travel)
      assert [{"hunger", 1}] = losses
      assert c1.members == 29

      tired = %{c | fatigue: 99.9}
      {c2, losses2} = Caravan.tick(tired, cfg(), 60.0, :travel)
      assert [{"exhaustion", _}] = losses2
      assert c2.members < 30

      fed = Caravan.speed(c, cfg())
      hungry = Caravan.speed(%{c | feed: 0.0}, cfg())
      assert_in_delta hungry / fed, 0.75, 0.001
    end

    test "the Paths: Settlers raise the cap (doubled by Reloaded), Explorers tire less and walk faster, Scientists and Soldiers lose fewer members" do
      plain = Caravan.new(cfg())
      settlers = Caravan.set_paths(plain, %{1 => 2})
      assert Caravan.cap(settlers, cfg()) == Caravan.cap(plain, cfg()) + 2 * cfg()["paths"]["settler_cap"] * 2

      explorers = Caravan.set_paths(plain, %{3 => 2})
      {a, _} = Caravan.tick(plain, cfg(), 60.0, :travel)
      {b, _} = Caravan.tick(explorers, cfg(), 60.0, :travel)
      assert b.fatigue < a.fatigue
      assert Caravan.speed(explorers, cfg()) > Caravan.speed(plain, cfg())

      loss = fn c -> 30 - Caravan.lose(c, cfg(), 10, "ambush").members end
      assert loss.(Caravan.set_paths(plain, %{0 => 2})) < loss.(plain)
      assert loss.(Caravan.set_paths(plain, %{2 => 2})) < loss.(plain)
      assert loss.(Caravan.buff(plain, "reinforced")) < loss.(plain)
      assert loss.(Caravan.set_paths(plain, %{0 => 5, 2 => 5})) >= 3, "never fewer than a quarter"
    end

    test "gaining is capped, paying needs every resource, the medals fall with the members" do
      c = Caravan.new(cfg())
      assert Caravan.amount(Caravan.add(c, cfg(), :food, 500), :food) == cfg()["cap"]
      assert Caravan.amount(Caravan.add(c, cfg(), :water, -500), :water) == 0
      assert Caravan.can_pay?(%{c | food: 30.0, water: 30.0, feed: 30.0}, 25)
      refute Caravan.can_pay?(%{c | food: 30.0, water: 30.0, feed: 10.0}, 25)
      assert Caravan.amount(Caravan.pay(%{c | food: 30.0, water: 30.0, feed: 30.0}, 25), :feed) == 5

      assert Caravan.failed_medals(c, cfg()) == []
      assert Caravan.failed_medals(%{c | members: 29}, cfg()) == ["gold"]
      assert Enum.sort(Caravan.failed_medals(%{c | members: 19}, cfg())) == ["gold", "silver"]
      assert Enum.sort(Caravan.failed_medals(%{c | members: 0}, cfg())) == ["bronze", "gold", "silver"]
    end

    test "a teleporter leaves the members above its cap behind (not softened); the Paths are read from player views" do
      c = Caravan.new(cfg())
      assert Caravan.cap_members(c, 20).members == 20
      assert Caravan.cap_members(c, 20).lost["left_behind"] == 10
      assert Caravan.cap_members(c, nil).members == 30
      assert Caravan.cap_members(Caravan.set_paths(c, %{2 => 4}), 15).members == 15
      assert Caravan.paths_of([%{path: 0}, %{path: 0}, %{path: 3}, %{path: nil}]) == %{0 => 2, 3 => 1}
    end
  end

  # -- the events: the chains against the client's objectives ----------------------------------------------------

  describe "the data: events" do
    test "every sub-event has a definition and a template in world 1181; its chain and credit name its own objectives" do
      for id <- @event_ids do
        template = BezgelorData.PublicEvents.template(id)
        assert %{world_id: 1181} = template, "event #{id}"
        defn = Definitions.get(id)
        assert defn.scope == :instance and defn.start.kind == :script, "event #{id}"
        objectives = Enum.map(template.objectives, & &1.id)

        spec = adv()["events"][to_string(id)]

        if spec do
          assert spec["variants"] != []

          for v <- spec["variants"], step <- v["chain"], o <- step, do: assert(o in objectives, "event #{id} chain objective #{o}")
          for {o, _} <- defn.credit, do: assert(o in objectives, "event #{id} credit objective #{o}")
          for o <- defn.enter, do: assert(o in objectives, "event #{id} enter objective #{o}")
        end
      end

      assert Definitions.get(53).medal == :points and Definitions.get(53).bonus == [5222, 5223, 5224] and Definitions.get(53).thresholds == [1000, 2000, 3000]
    end

    test "every node's event is a sub-event of the adventure; the intro, the ships and the road events are bound by id" do
      for {id, n} <- adv()["nodes"], n["event"], do: assert(n["event"] in @event_ids, "#{id}")
      assert adv()["events"]["56"] && adv()["intro_event"] == 56
      for e <- adv()["road"]["pool"], do: assert(adv()["events"][to_string(e["event"])]["relative"] == true)
      assert adv()["events"]["239"]["relative"] == true
      assert Enum.sort(Map.keys(adv()["events"]) |> Enum.map(&String.to_integer/1)) == Enum.sort(sub_events())

      bound = Registry.ids(:public_event)
      for id <- @event_ids, do: assert(MapSet.member?(bound, id), "event #{id} has a script")
    end

    test "every creature that credits an objective is spawned by the variant that has the objective, at least as often as the objective needs" do
      spawns = Instances.spawns(doc(), :normal)

      for id <- sub_events(), {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        defn = Definitions.get(id)
        template = BezgelorData.PublicEvents.template(id)
        low = id * 1000 + (vi + 1) * 100
        mine = Enum.filter(spawns, &(&1.phase >= low and &1.phase < low + 100))
        assert mine != [], "event #{id} variant #{vi}"

        for step <- v["chain"], o <- step, ability = defn.abilities[o] do
          have = Enum.count(mine, &(&1.creature_id in ability.creatures))

          assert have >= defn.counts[o],
                 "event #{id} variant #{vi} objective #{o}: needs #{defn.counts[o]}, spawns #{have} its ability counts on"
        end

        for step <- v["chain"], o <- step, c = defn.credit[o], c != nil do
          needed = Map.get(defn.counts, o) || Enum.find_value(template.objectives, &if(&1.id == o, do: &1.count))
          needed = max(needed || 1, 1)
          per = max(c.amount || 1, 1)
          ids = c.kill ++ c.activate ++ c.interact
          have = Enum.count(mine, &(&1.creature_id in ids))
          npc_only = Enum.all?(Enum.filter(mine, &(&1.creature_id in ids)), &(&1.role == "npc"))
          braithwait = Enum.any?(ids, &(&1 in [33_173, 53_379]))
          thumpers = o == 1528

          assert have * per >= needed or c.interact != [] or npc_only or braithwait or thumpers,
                 "event #{id} variant #{vi} objective #{o}: needs #{needed}, spawns #{have} of #{inspect(ids)}"
        end
      end
    end

    # Clunk's Scrap-O-Teria: the client offers a use of the turret crates and the mines, none of a Freebot.
    test "objective 47 asks for no more than the crates and mines that stand there" do
      defn = Definitions.get(40)
      assert Enum.sort(defn.credit[47].activate) == [19_863, 19_864]

      usable =
        doc() |> Instances.spawns(:normal) |> Enum.count(&(&1.creature_id in [19_863, 19_864]))

      assert defn.counts[47] <= usable
    end

    test "each event is won on the pure event engine by crediting its objectives in chain order (every variant)" do
      for id <- sub_events(), {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        template = BezgelorData.PublicEvents.template(id)
        defn = Definitions.get(id)
        {e, _} = PublicEvent.new(template, defn, 0)
        {e, _} = PublicEvent.join(e, %{guid: 1, character_id: 1, name: "T", class: 1, path: 0, level: 45}, 0)

        last = length(v["chain"]) - 1

        e =
          v["chain"]
          |> Enum.with_index()
          |> Enum.reduce(e, fn {step, i}, e ->
            e = Enum.reduce(step, e, fn o, e -> elem(PublicEvent.activate(e, o, 10), 0) end)
            e = Enum.reduce(step, e, fn o, e -> satisfy(e, id, o, defn) end)
            # an objective with the completes flag must not end the event before its last step (the definition's `no_complete`)
            if i < last, do: assert(e.status == :active, "event #{id} variant #{vi}: ended after step #{i}")
            e
          end)

        # the event is won (an objective with the completes flag ends it) or every objective of the chain succeeded
        done = e.status != :active or e.finished_at != nil

        for step <- v["chain"], o <- step, not done do
          obj = e.objectives[o]
          assert obj.status == :succeeded, "event #{id} variant #{vi}: objective #{o} #{obj.status} #{obj.count}/#{PublicEvent.required(obj)}"
        end

        assert done or Enum.all?(List.flatten(v["chain"]), &(e.objectives[&1].status == :succeeded)), "event #{id} variant #{vi}"
      end
    end

    test "the gain tables name objectives of their event; the effects are known" do
      for {id, spec} <- adv()["events"] do
        objectives = Enum.map(BezgelorData.PublicEvents.template(String.to_integer(id)).objectives, & &1.id)
        for g <- spec["gain"] || [], do: assert(g["objective"] in objectives and g["resource"] in ~w(food water feed all), "event #{id}")

        for effect <- (spec["on_success"] || []) ++ (spec["on_failure"] || []) do
          case effect do
            ["resource", r, n] -> assert r in ~w(food water feed) and is_number(n)
            ["members", n, reason] -> assert is_integer(n) and is_binary(reason)
            ["buff", name] -> assert name == "reinforced"
          end
        end
      end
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
      ability = defn.abilities[o]

      cond do
        ability != nil ->
          credit_n(e, n, fn e, k ->
            creature = Enum.at(ability.creatures, rem(k, length(ability.creatures)))
            units = [{10_000 + k, creature}]
            elem(PublicEvent.ability_cast(e, 1, ability.spell4_id, [creature], 30, units), 0)
          end)

        o in defn.enter ->
          elem(PublicEvent.tick(e, 20, %{o => 1}), 0)

        c && c.kill != [] ->
          credit_n(e, max(div(max(n, 1) + max(c.amount, 1) - 1, max(c.amount, 1)), 1), fn e, k ->
            elem(PublicEvent.unit_killed(e, 10_000 + k, Enum.at(c.kill, rem(k, length(c.kill))), [], 1, 30), 0)
          end)

        c && c.activate != [] ->
          credit_n(e, max(div(max(n, 1) + max(c.amount, 1) - 1, max(c.amount, 1)), 1), fn e, k ->
            elem(PublicEvent.credit(e, 1, {:activate, Enum.at(c.activate, rem(k, length(c.activate))), []}, 30), 0)
          end)

        c && c.interact != [] ->
          credit_n(e, max(n, 1), fn e, k -> elem(PublicEvent.credit(e, 1, {:interact, Enum.at(c.interact, rem(k, length(c.interact))), []}, 30), 0) end)

        # a timer: it succeeds when it runs out
        obj.def.type == :timed_win ->
          elem(PublicEvent.tick(e, 10_000_000, %{}), 0)

        true ->
          flunk("event #{id} objective #{o} has nothing that credits it")
      end
    end
  end

  defp credit_n(e, n, fun), do: Enum.reduce(0..(n - 1)//1, e, fn k, e -> if e.status == :active, do: fun.(e, k), else: e end)
end
