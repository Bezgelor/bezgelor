defmodule BezgelorWorld.Script.BayTest do
  @moduledoc """
  The Bay of Betrayal to Level 2: the data (every boss, rival and kit labelled and bound once, the spells and creatures exist, the events against the client's
  objectives and the credit rules that make each objective reachable, the places against the client's anchors) and the pure parts (the Logic Charge
  of Technopathy, the corridors, the rival teams and the medal rules).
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
        ([c["point"]["spell"], c["siphon"]["spell"], c["blast"]["cast"], c["fracture_end"]] ++
           c["blast"]["by_undrained"])
        |> Enum.map(&to_int/1)

      fracture = for {_t, f} <- c["fracture"], x <- [f["cast"], f["strike"]], do: x
      canimid = [m["susceptible"], m["recuperate"], m["dig"]]

      interact =
        for {_id, i} <-
              Map.to_list(adv()["interactables"]) ++ Map.to_list(adv()["technopathy"]["units"]),
            k <- ["spell", "aura", "expend"],
            spell = i[k],
            do: spell

      corridors = for cr <- adv()["corridors"], k <- ["warn", "spell"], do: cr[k]
      flood = adv()["canimids"]["battery"]["flood_spells"]

      tech =
        for k <- ["spell", "drain", "expend", "aura", "after_drain", "after_expend"],
            do: adv()["technopathy"][k]

      for spell <- calidor ++ fracture ++ canimid ++ interact ++ corridors ++ flood ++ tech,
          do: assert(BezgelorData.Store.get(:spells, spell) != :error, "spell #{spell}")
    end

    test "the creatures exist: every spawn, every unit, every add, hazard and drop" do
      for s <- doc()["spawns"],
          do:
            assert(
              {:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])),
              "spawn #{s["id"]}"
            )

      for id <- Map.keys(adv()["interactables"]) ++ Map.keys(adv()["technopathy"]["units"]),
          do:
            assert(
              {:ok, _} = BezgelorData.Store.get_creature_full(String.to_integer(id)),
              "interactable #{id}"
            )

      for id <- adv()["hostile"] ++ adv()["bosses"],
          do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id), "creature #{id}")

      assert {:ok, _} = BezgelorData.Store.get_creature_full(adv()["hazard"]["creature"])
      kit = Enum.find(doc()["trash"], &(&1["id"] == "bay-security-sentinel"))

      assert [%{"spawn" => 67_933}] = script_of(kit)["on_death"],
             "a Security Sentinel leaves a Battery Pack"
    end

    test "a unit is used by a press only when it has an activate spell; the others are the units the client's Technopathy is for" do
      activate = fn id ->
        {:ok, row} = BezgelorData.Store.get_creature_full(id)

        for(
          i <- 0..3,
          spell = Map.get(row, String.to_atom("spell4IdActivate0#{i}")),
          is_integer(spell),
          spell > 0,
          do: spell
        )
      end

      for {id, i} <- adv()["interactables"],
          do: assert(activate.(String.to_integer(id)) == [i["spell"]], "#{i["name"]} #{id}")

      # (Spell4 76094's targets, and the ones of its two channels: Draining Energies and Communing)
      [all, drained, controlled] =
        for group <- [12_193, 12_167, 12_168],
            do: BezgelorData.Paths.target_group_creatures(group)

      for {id, u} <- adv()["technopathy"]["units"], id = String.to_integer(id) do
        assert id in all, "#{u["name"]} #{id}"

        group =
          if u["kind"] in ~w(source room_battery siphon_battery pack),
            do: drained,
            else: controlled

        assert id in group, "#{u["name"]} #{id} (#{u["kind"]})"
        # the teleporter's panel is both: charged with Technopathy, then used
        assert activate.(id) == [] or u["kind"] == "teleporter", "#{u["name"]} #{id}"
      end

      # everything the run places to be used is one or the other
      known = Map.keys(adv()["interactables"]) ++ Map.keys(adv()["technopathy"]["units"])

      for s <- doc()["spawns"],
          s["role"] == "interactable",
          do: assert(to_string(first_id(s["creature_id"])) in known, "spawn #{s["id"]}")
    end

    test "Technopathy's numbers are the client's rows, and its button is on the tracker for the whole run" do
      t = adv()["technopathy"]

      for {key, range} <- [{"drain", "drain_range"}, {"expend", "expend_range"}] do
        {:ok, spell} = BezgelorData.Store.get(:spells, t[key])
        assert spell.max_range == t[range]
        # ten pulses in five seconds
        assert div(spell.channel_max_time, spell.channel_pulse_time) * t["pulse"] == t["max"]
      end

      assert %{meterMaxValue: 100} = BezgelorWorld.Hazard.entry(t["hazard"])
      main = Definitions.get(673)
      assert %{4358 => %{spell4_id: 76_094, creatures: []}} = main.abilities

      assert Enum.find(BezgelorData.PublicEvents.template(673).objectives, &(&1.id == 4358)).initial?
    end

    test "a rival team that is missed does not lose the run; the race does" do
      may_fail = Definitions.get(673).may_fail
      for o <- [4360, 4361, 4629], do: assert(o in may_fail)
      refute 4638 in may_fail
    end

    test "the figures of the archived pages: Calidor 1,175,000, the rivals' own, the trash of the zone's pages" do
      by_id = Map.new(blocks(), &{&1["id"], &1})
      assert script_of(by_id["calidor"])["tuning"]["veteran"]["health"] == 1_175_000
      assert script_of(by_id["calidor"])["tuning"]["normal"]["health"] == 1_175_000

      for {id, hp} <- %{
            "bay-rival-barek" => 284_060,
            "bay-rival-zekoza" => 405_880,
            "bay-rival-lonia" => 353_520,
            "bay-rival-jeck" => 338_840,
            "bay-hill-runner" => 329_980,
            "bay-security-sentinel" => 171_000,
            "bay-darkclaw-alpha" => 227_020,
            "bay-star-comm-shaman" => 151_430
          } do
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

    test "a player who dies wakes where the part of the run the group is in begins, whether they were there for its events or came later" do
      wake = fn done, at ->
        {:ok, location, _label} =
          BezgelorWorld.HoloCrypt.instance(
            %{world_id: 3176, position: at, faction_id: 167},
            &(&1 in done)
          )

        location.position
      end

      place = &List.to_tuple(adv()["places"][&1])
      part = &List.to_tuple(adv()["teleports"][&1])

      # the intro, the trials of Will and Cunning: the start
      assert wake.([], place.("herald")) == place.("arrive")
      assert wake.([4713], place.("hall_c")) == place.("arrive")
      # Sublevel Theta, also for one whose body lies behind
      assert wake.([4713, 4714], place.("theta_out")) == part.("tunnel")
      assert wake.([4713, 4714], place.("hall_c")) == part.("tunnel")
      # the vault, from its door to the gauntlet
      for at <- ["vault_in", "vault_mid", "panel"],
          do: assert(wake.([4713, 4714, 4435], place.(at)) == part.("breach"))

      # Security Hub Sigma, on the way to it (event 676 runs) and from its entrance on (676 and its objectives are gone)
      assert wake.([4713, 4714, 4435, 4369], place.("race")) == part.("panel")

      for at <- ["race", "confront", "boss"],
          do: assert(wake.([4713, 4714, 4715], place.(at)) == part.("panel"))

      # behind Calidor, nearer to where Sublevel Theta begins than to where the hub does
      assert wake.([4713, 4714, 4715], {-1766.0, -1050.0, -6080.0}) == part.("panel")
    end

    test "the Holo-Crypts are the client's arrival markers, the ones the group is teleported to" do
      crypts = doc()["routes"]["holocrypts"]
      assert crypts["provenance"] == "guess" and is_binary(crypts["basis"])

      assert Enum.map(crypts["stations"], & &1["position"]) ==
               for(wl <- [49_003, 48_412, 48_419, 48_408, 48_408], do: anchors()[wl])

      t = adv()["teleports"]

      assert [t["tunnel"], t["breach"], t["panel"]] ==
               for(wl <- [48_412, 48_419, 48_408], do: anchors()[wl])

      # one part's opens when the one before it closes
      stations = crypts["stations"]

      for [a, b] <- Enum.chunk_every(stations, 2, 1, :discard),
          do: assert(hd(List.wrap(a["until"])) == b["after"], "#{a["name"]} to #{b["name"]}")

      refute List.first(stations)["after"]
      refute List.last(stations)["until"]
    end

    test "the security room: what a player has to use stands on its floor, within the 3 m the client allows; its red floors lie between the pillars" do
      # (the floor of the room in the client's map: -1330.77 in the middle, -1330.38 in its two doorways)
      floor = -1330.77
      units = Map.new(doc()["spawns"], &{&1["id"], &1["position"]})
      panels = for id <- ["bay-676-23-0", "bay-676-24-0", "bay-676-25-0"], do: units[id]
      assert Enum.sort(panels) == Enum.sort(Map.values(adv()["places"]["panels"]))
      pillars = for id <- ["bay-676-27-0", "bay-676-28-0", "bay-676-29-0"], do: units[id]
      for [_, y, _] <- panels ++ pillars, do: assert(abs(y - floor) < 0.5)

      for {spell, id} <- [{77_819, 68_625}, {77_819, 68_626}, {77_819, 68_628}] do
        assert adv()["interactables"][to_string(id)]["spell"] == spell
        {:ok, row} = BezgelorData.Store.get_creature_full(id)
        assert row.activateSpellMaxRange == 3.0
      end

      for {c, pillar} <-
            Enum.zip(Enum.filter(adv()["corridors"], &(&1["kind"] == "red_floor")), pillars) do
        assert c["control"]["at"] == [pillar]

        for [x, y, z] <- c["points"],
            do:
              assert(
                y == floor and x < -2684 and x > -2739 and abs(z - Enum.at(pillar, 2)) < 16.0
              )
      end
    end

    test "Team Alpha waits among six markers of the client's a walk of 45 s from the den, as Team Beta does among the next six" do
      centre = fn wls ->
        for i <- 0..2,
            do:
              wls
              |> Enum.map(&Enum.at(anchors()[&1], i))
              |> Enum.sum()
              |> Kernel./(6)
      end

      posts = adv()["rivals"]["posts"]

      for {team, wls} <- [{"alpha", 48_602..48_607}, {"beta", 48_608..48_613}],
          {at, middle} <- Enum.zip(posts[team]["at"], centre.(wls)),
          do: assert_in_delta(at, middle, 0.02, team)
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

      assert Enum.count(
               doc()["spawns"],
               &(&1["phase"] == sigma and first_id(&1["creature_id"]) == 68_997)
             ) == 4

      assert Enum.count(doc()["spawns"], &(first_id(&1["creature_id"]) == 67_701)) == 1
    end
  end

  describe "Technopathy: the charge" do
    @cfg %{"max" => 100, "pulse" => 10, "full_ms" => 20_000, "decay_per_s" => 2}

    defp drained(pulses, now, left \\ 1_000, pack? \\ false),
      do:
        Enum.reduce(1..pulses, %{}, fn _, meters ->
          Technopathy.drain(meters, 1, left, now, @cfg, pack?) |> elem(1)
        end)

    test "ten pulses fill it, an eleventh finds no room; a source gives no more than it has" do
      assert Technopathy.level(%{}, 1, 0, @cfg) == 0
      assert Technopathy.level(drained(3, 0), 1, 0, @cfg) == 30
      full = drained(10, 0)
      assert Technopathy.level(full, 1, 0, @cfg) == 100
      assert {0, ^full} = Technopathy.drain(full, 1, 50, 0, @cfg)
      assert {4, meters} = Technopathy.drain(drained(3, 0), 1, 4, 0, @cfg)
      assert Technopathy.level(meters, 1, 0, @cfg) == 34
      assert {0, _} = Technopathy.drain(meters, 1, 0, 0, @cfg)
    end

    test "nothing is lost for 20 s after the last pulse, then two a second: a full one is empty after 70 s (a negative clock, as the zone's, included)" do
      meters = Technopathy.fill(%{}, 1, -5_000, @cfg)
      assert Technopathy.level(meters, 1, 15_000, @cfg) == 100
      assert Technopathy.level(meters, 1, 16_000, @cfg) == 98
      assert Technopathy.level(meters, 1, 40_000, @cfg) == 50
      assert Technopathy.level(meters, 1, 64_000, @cfg) == 2
      assert Technopathy.level(meters, 1, 65_000, @cfg) == 0
      assert Technopathy.lasts_ms(100, @cfg) == 70_000
      # another pulse starts the 20 s anew
      {10, meters} = Technopathy.drain(meters, 1, 100, 40_000, @cfg)
      assert Technopathy.level(meters, 1, 60_000, @cfg) == 60
    end

    test "a pulse of Communing takes ten; with none it says so" do
      assert {10, 0, meters} = Technopathy.give(drained(2, 0), 1, 0, @cfg)
      assert {10, 0, meters} = Technopathy.give(meters, 1, 0, @cfg)
      assert meters == %{}
      assert :empty = Technopathy.give(meters, 1, 0, @cfg)
      assert :empty = Technopathy.give(drained(1, 0), 1, 25_000, @cfg)
    end

    test "the points of a Battery Pack are told apart, and are given first" do
      {10, meters} = Technopathy.drain(drained(2, 0), 1, 100, 0, @cfg, true)
      assert Technopathy.packed(meters, 1, 0, @cfg) == 10
      assert {10, 10, meters} = Technopathy.give(meters, 1, 0, @cfg)
      assert {10, 0, _} = Technopathy.give(meters, 1, 0, @cfg)
      # what is lost with the time is never more than what is left
      assert Technopathy.packed(drained(5, 0, 100, true), 1, 40_000, @cfg) == 10
    end

    test "a machine is held for as long as what it was given lasts in a meter, and no longer than a full one" do
      assert Technopathy.hold_until(nil, 10, 0, @cfg) == 25_000

      until =
        Enum.reduce(0..9, nil, fn i, until -> Technopathy.hold_until(until, 10, i * 500, @cfg) end)

      assert until in 69_000..75_000
      assert Technopathy.hold_until(1_000_000, 10, 0, @cfg) == 70_000
      # (a clock below zero)
      assert Technopathy.hold_until(nil, 10, -50_000, @cfg) == -25_000
    end

    test "meters that have run out are forgotten" do
      meters =
        Map.merge(Technopathy.fill(%{}, 1, 0, @cfg), Technopathy.fill(%{}, 2, 60_000, @cfg))

      assert Technopathy.prune(meters, 90_000, @cfg) |> Map.keys() == [2]
    end
  end

  describe "the corridors" do
    test "a corridor is held only while every machine of it is controlled; a clock below zero does not control anything" do
      c = %{
        "control" => %{
          "creature" => 68_565,
          "at" => [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0]],
          "need" => "all"
        }
      }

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
