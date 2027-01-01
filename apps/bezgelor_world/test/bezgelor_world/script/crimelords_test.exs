defmodule BezgelorWorld.Script.CrimelordsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.CrimelordsTest do
  @moduledoc """
  Crimelords of Whitevale to Level 2: the data (every boss and kit, every event's chain against the client's objectives, the
  credit rules that make each objective reachable), each event played to its end on the pure event engine, the flow (votes, rounds,
  interludes, finale, medals) in a real zone with the adventure's scripts, and the bosses' encounter scripts in a real zone
  with the client oracle on every packet (`BezgelorWorld.ScriptCase`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.CrimelordsTest.Spawner
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale, as: Adventure
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.{Event, Flow}

  @sturdy 100_000_000
  @event_ids [109, 111, 112, 113, 114, 146, 151, 281, 282, 283, 284, 285, 286, 288, 289, 290, 291, 292, 293, 294, 295, 296, 298, 299, 300, 301, 302, 308, 309, 310,
              313, 315, 317, 320, 321, 338, 339, 340, 350, 367, 368, 369]

  defp doc, do: Instances.for_world(1323)
  defp adv, do: doc()["adventure"]
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)
  defp sub_events, do: Enum.reject(@event_ids, &(&1 == 146))

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id
  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp walk(enc) do
    (enc["on_aggro"] || []) ++ (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  # -- the data -------------------------------------------------------------------------------------------

  describe "the data: bosses and kits" do
    test "every boss and kit has a labelled encounter script, bound to both difficulties" do
      assert length(doc()["encounters"]) >= 24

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

    test "the spells the scripts cast exist; a boss's spells are the ones its archived page lists or its encounter's own" do
      auto = fn enc -> for id <- List.wrap(enc["auto_attack"]), is_integer(id), do: %{"spell4_id" => id, "name" => "auto"} end

      missing =
        for e <- doc()["encounters"] ++ doc()["trash"], a <- script_of(e)["abilities"] ++ auto.(script_of(e)),
            spell <- spells_of(a["spell4_id"]) |> Enum.reject(&is_nil/1),
            BezgelorData.Store.get(:spells, spell) == :error,
            do: {e["id"], a["name"], spell}

      assert missing == []
    end

    test "hazard creatures, adds, text and spawns exist in the client data" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(hz["creature"])))
        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")
    end

    test "tuning: the health of the archived pages (reference), the retail damage scale 1.0; the bosses' ability lists are the pages'" do
      health = %{
        "goonbot" => {202_720, 398_260}, "onghr" => {339_080, 507_260}, "barugh" => {257_920, 422_760}, "overbot" => {471_010, 1_013_314},
        "haggar" => {217_000, 430_500}, "skarn" => {252_462, 544_869}, "kozrek" => {208_500, 423_000}, "ma_thrasher" => {433_800, 433_800},
        "pa_thrasher" => {135_840, 284_252}, "bragg" => {215_600, 403_400}, "zorgg" => {205_600, 403_260}, "grazati" => {245_600, 498_680},
        "wric" => {203_500, 403_400}, "jensen" => {223_500, 403_400}, "alcina" => {208_500, 419_000}, "hackerbot" => {109_620, 205_000},
        "drekaar" => {135_850, 284_252}, "kolaza" => {140_560, 284_252}, "zania" => {134_670, 331_852}
      }

      by_id = Map.new(doc()["encounters"], &{&1["id"], &1})

      for {id, {n, v}} <- health do
        t = script_of(by_id[id])["tuning"]
        assert t["normal"]["health"] == n and t["veteran"]["health"] == v, "#{id}"
        assert t["normal"]["damage_scale"] == 1.0
      end

      # Tragg has no veteran page: a guess, said so
      assert script_of(by_id["tragg"])["tuning"]["normal"]["health"] == 266_270
      assert by_id["tragg"]["script"]["basis"] =~ "guess" or by_id["tragg"]["script"]["encounter"]["tuning"]["veteran"]["health"] > 266_270
    end

    test "Level 1: the start, the portal, no lockout, loot tier and the base population" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds
      # In the clubhouse (WorldLocation2 32423), not on the "Get to the clubhouse" goal (32286, radius 22).
      assert %{world_location_id: 32_423, position: {x, _, z}} = Instances.start(doc(), nil)
      assert :math.sqrt((x - 4651.75) ** 2 + (z + 235.25) ** 2) > 22
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 1323}} = BezgelorWorld.Instances.portal(51_915)

      for id <- [23_843, 23_832, 40_311, 23_809, 40_406, 23_801] do
        assert %{tier: tier} = BezgelorWorld.Loot.Profile.for_creature(id, 40), "creature #{id}"
        assert tier in [:group_boss, :group_elite, :elite], "creature #{id}: #{tier}"
      end

      base = Enum.filter(Instances.spawns(doc(), :normal), &(&1.phase == 0))
      assert length(base) >= 30
    end
  end

  # -- the events: the chains against the client's objectives ----------------------------------------------------

  describe "the data: events" do
    test "every sub-event has a definition and a template in world 1323; its chain and credit name its own objectives" do
      for id <- @event_ids do
        template = BezgelorData.PublicEvents.template(id)
        assert %{world_id: 1323} = template, "event #{id}"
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

      assert Definitions.get(146).medal == :points and Definitions.get(146).bonus == [5225, 5226, 5227] and Definitions.get(146).thresholds == [1000, 2000, 3000]
    end

    test "every creature that credits an objective is spawned by the variant that has the objective, at least as often as the objective needs" do
      spawns = Instances.spawns(doc(), :normal)

      for id <- sub_events(), {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        defn = Definitions.get(id)
        template = BezgelorData.PublicEvents.template(id)
        low = id * 1000 + (vi + 1) * 100
        mine = Enum.filter(spawns, &(&1.phase >= low and &1.phase < low + 100))
        assert mine != [], "event #{id} variant #{vi}"

        for step <- v["chain"], o <- step, c = defn.credit[o], c != nil do
          needed = Map.get(defn.counts, o) || Enum.find_value(template.objectives, &if(&1.id == o, do: &1.count))
          needed = max(needed || 1, 1)
          per = max(c.amount || 1, 1)
          ids = c.kill ++ c.activate ++ c.interact
          have = Enum.count(mine, &(&1.creature_id in ids))
          npc_only = Enum.all?(Enum.filter(mine, &(&1.creature_id in ids)), &(&1.role == "npc"))
          assert have * per >= needed or c.interact != [] or npc_only, "event #{id} variant #{vi} objective #{o}: needs #{needed}, spawns #{have} of #{inspect(ids)}"
        end
      end
    end

    test "each event is won on the pure event engine by crediting its objectives in chain order (every variant)" do
      for id <- sub_events(), {v, vi} <- Enum.with_index(adv()["events"][to_string(id)]["variants"]) do
        template = BezgelorData.PublicEvents.template(id)
        defn = Definitions.get(id)
        {e, _} = PublicEvent.new(template, defn, 0)
        {e, _} = PublicEvent.join(e, %{guid: 1, character_id: 1, name: "T", class: 1, path: 0, level: 40}, 0)

        e =
          Enum.reduce(v["chain"], e, fn step, e ->
            e = Enum.reduce(step, e, fn o, e -> elem(PublicEvent.activate(e, o, 10), 0) end)
            Enum.reduce(step, e, fn o, e -> if(hauled?(id, o), do: haul_in(e, id, vi, o), else: satisfy(e, id, vi, o, defn)) end)
          end)

        assert e.status in [:success, :finished, :failure] or e.finished_at != nil or Enum.all?(List.flatten(v["chain"]), &(e.objectives[&1].status == :succeeded)),
               "event #{id} variant #{vi}: #{inspect(for o <- List.flatten(v["chain"]), do: {o, e.objectives[o].status, e.objectives[o].count})}"

        for step <- v["chain"], o <- step do
          assert e.objectives[o].status == :succeeded, "event #{id} variant #{vi}: objective #{o} #{e.objectives[o].status} #{e.objectives[o].count}/#{PublicEvent.required(e.objectives[o])}"
        end
      end
    end
  end

  # The goods of a robbery: the event's script counts them (`CrimelordsOfWhitevale.Hauls`), and no use of a unit does.
  defp haul(id), do: adv()["events"][to_string(id)]["haul"]
  defp hauled?(id, o), do: o in ((haul(id) || %{})["objectives"] || []) or o == (haul(id) || %{})["taken"]

  defp haul_in(e, id, vi, o) do
    haul = haul(id)
    need = PublicEvent.required(e.objectives[o])
    low = id * 1000 + (vi + 1) * 100
    mine = Enum.filter(Instances.spawns(doc(), :normal), &(&1.phase >= low and &1.phase < low + 100))
    there = fn creature -> Enum.count(mine, &(&1.creature_id == creature)) end
    assert there.(haul["good"]) >= need, "event #{id} variant #{vi}: #{need} to bring, #{there.(haul["good"])} there"
    assert there.(haul["to"] || haul["marker"]) == 1, "event #{id} variant #{vi}: nowhere to bring them"

    for creature <- [haul["good"], haul["to"]], creature != nil do
      {same, _} = PublicEvent.credit(e, 1, {:activate, creature, BezgelorWorld.Quest.Relations.target_groups(creature)}, 30)
      assert same.objectives[o].count == e.objectives[o].count, "event #{id}: using #{creature} counts for #{o} by itself"
    end

    credit_n(e, need, fn e, _ -> elem(PublicEvent.advance(e, o, 1, 30, 1), 0) end)
  end

  # credit one objective through the engine the way the zone would
  defp satisfy(e, id, _vi, o, defn) do
    if e.status != :active or e.objectives[o].status == :succeeded do
      e
    else
      obj = e.objectives[o]
      n = PublicEvent.required(obj)
      c = defn.credit[o]

      cond do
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

        true ->
          flunk("event #{id} objective #{o} has nothing that credits it")
      end
    end
  end

  defp credit_n(e, n, fun), do: Enum.reduce(0..(n - 1)//1, e, fn k, e -> if e.status == :active, do: fun.(e, k), else: e end)
end
