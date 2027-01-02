defmodule BezgelorWorld.Shiphand.DataTest do
  @moduledoc """
  The data of the six shiphand missions (Fragment Zero, Infestation, Rage Logic, Space Madness, Deep Space Exploration,
  The Gauntlet): the instance documents are valid, every definition names objectives its event has, every phase of the
  definition has creatures, every creature and spell the documents name exists in the client's tables, the bosses are in
  their phases, every record carries its provenance and basis, and the map and event scripts are bound.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}

  # {world, slug, main event, all events, map script}
  @missions [
    {3180, "fragment-zero", 680, [680], BezgelorWorld.Scripts.FragmentZero},
    {1232, "infestation", 95, [95], BezgelorWorld.Scripts.Infestation},
    {1627, "rage-logic", 214, [213, 214], BezgelorWorld.Scripts.RageLogic},
    {2149, "space-madness", 390, [390], BezgelorWorld.Scripts.SpaceMadness},
    {2188, "deep-space-exploration", 447, [447], BezgelorWorld.Scripts.DeepSpaceExploration},
    {2183, "the-gauntlet", 446, [446], BezgelorWorld.Scripts.TheGauntlet}
  ]

  @classes ~w(derived reference guess)

  defp doc(world), do: Instances.for_world(world)

  describe "the instance documents" do
    test "each is valid, an expedition for its world, with a start, the group size and no lockout" do
      for {world, slug, main, events, _} <- @missions do
        doc = doc(world)
        assert doc["slug"] == slug
        assert doc["kind"] == "expedition"
        assert doc["world_id"] == world
        assert Instances.validate(doc) == [], slug
        assert doc["public_event_ids"] == [main | events -- [main]] |> Enum.uniq()
        assert doc["group_size"]["max"] == 5
        assert doc["lockout"]["period"] == "none"
        assert %{position: {_, _, _}} = Instances.start(doc)
        assert is_integer(doc["level"]["normal_creature_level"])
        assert doc["level"]["provenance"] in @classes and doc["level"]["basis"] != ""
      end
    end

    test "every spawn, entrance and encounter has a provenance and a basis; every name is the client's" do
      for {world, slug, _, _, _} <- @missions do
        doc = doc(world)

        for s <- doc["spawns"] ++ doc["entrances"] ++ doc["encounters"] do
          assert s["provenance"] in @classes, "#{slug}: #{inspect(s["id"] || s["label"])} provenance"
          assert is_binary(s["basis"]) and s["basis"] != "", "#{slug}: #{inspect(s["id"] || s["label"])} basis"
        end

        for s <- doc["spawns"], id <- creature_ids(s["creature_id"]) do
          assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "#{slug}: creature #{id}"
        end
      end
    end

    test "every phase count of the document is what the phases spawn" do
      for {world, slug, _, _, _} <- @missions do
        doc = doc(world)

        for {phase, n} <- doc["phases"]["counts"], phase != "0" do
          spawns = Enum.count(BezgelorWorld.Scripts.Expedition.phase_actions(world, String.to_integer(phase)), &match?({:spawn, _, _, _}, &1))
          assert spawns == n, "#{slug} phase #{phase}"
        end
      end
    end
  end

  describe "the event definitions" do
    test "the sequence, credit, bonus and enter lists name objectives of the event; every phase has creatures" do
      for {world, slug, _, events, _} <- @missions, event <- events do
        definition = Definitions.get(event)
        template = BezgelorData.PublicEvents.template(event)
        assert template, "#{slug}: event #{event} has no template"
        assert template.world_id == world
        ids = Enum.map(template.objectives, & &1.id)

        for step <- definition.sequence, id <- step, do: assert(id in ids, "#{slug}: objective #{id}")
        for id <- definition.bonus ++ Map.get(definition, :veteran_bonus, []) ++ definition.enter ++ Map.keys(definition.credit) ++ Map.keys(definition.counts), do: assert(id in ids, "#{slug}: objective #{id}")
        for id <- Map.values(definition.locations), do: assert({:ok, _} = BezgelorData.get_world_location(id), "#{slug}: location #{id}")
        assert definition.scope == :instance
        assert definition.medal == :bonus

        # a phase that the definition begins has creatures, or is one the event script makes happen
        phases = Instances.phases(doc(world))
        for %{phase: p} <- definition.phase_on, do: assert(p in phases, "#{slug}: phase #{p} has no creatures")
      end
    end

    test "every objective of a sequence is a main one of the event, never listed twice" do
      for {_world, slug, _, events, _} <- @missions, event <- events do
        flat = Definitions.get(event).sequence |> List.flatten()
        assert flat == Enum.uniq(flat), "#{slug}: an objective is in two steps"
      end
    end

    test "each definition carries its basis and provenance" do
      for {_, slug, _, events, _} <- @missions, event <- events do
        raw = Definitions.get(event)
        assert is_binary(raw.label) and raw.label =~ "designed", slug
      end
    end
  end

  describe "the encounters" do
    test "each boss is bound by its creature, has a labelled script, and stands in a phase of the document" do
      for {world, slug, _, _, _} <- @missions do
        doc = doc(world)
        spawned = for s <- doc["spawns"], id <- creature_ids(s["creature_id"]), into: MapSet.new(), do: id
        block = doc["shiphand"] || %{}

        # (a boss may stand in a holdout's waves instead of a phase)
        waves = for h <- block["holdouts"] || [], w <- h["waves"] || Enum.concat(h["variants"] || []), %{"creature" => c} <- w, id <- creature_ids(c), into: MapSet.new(), do: id
        spawned = MapSet.union(spawned, waves)

        for e <- doc["encounters"] do
          assert e["role"] in ["boss", "miniboss"]
          assert is_map(get_in(e, ["script", "encounter"])), "#{slug}/#{e["id"]}"
          assert e["script"]["provenance"] =~ ~r/^(derived|reference|guess)/
          assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""

          for id <- creature_ids(e["creature_id"]) do
            # (the generic runner, or the boss's own module on top of it: the Cyclopean Parasite's)
            assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "#{slug}/#{e["id"]}: creature #{id} unbound"
            assert module in [Encounter, BezgelorWorld.Scripts.InfestationCyclopean], "#{slug}/#{e["id"]}: #{inspect(module)}"
          end

          assert Enum.any?(creature_ids(e["creature_id"]), &(&1 in spawned)), "#{slug}/#{e["id"]} is never spawned"

          for a <- e["script"]["encounter"]["abilities"] do
            assert a["provenance"] =~ ~r/^(derived|reference|guess)/ and is_binary(a["basis"]), "#{slug}/#{e["id"]} #{a["name"]}"
            assert {:ok, spell} = BezgelorData.Store.get(:spells, a["spell4_id"]), "#{slug}/#{e["id"]}: spell #{a["spell4_id"]}"
            assert is_binary(spell.description)
          end
        end
      end
    end
  end

  describe "the kits of the ordinary creatures" do
    test "each comes from the archived page of the creature itself, not of another one" do
      kits =
        for {world, slug, _, _, _} <- @missions,
            entry <- doc(world)["trash"] || [],
            [_, page] <- [
              Regex.run(~r/archived page ([a-z0-9-]+?)-\d+(?:-veteran)?$/, entry["basis"])
            ],
            do: {slug, entry["name"], page}

      assert length(kits) > 20

      for {slug, name, page} <- kits do
        own =
          name
          |> String.replace(~r/ \(.*\)$/, "")
          |> String.downcase()
          |> String.replace(~r/['".]/, "")

        assert String.replace(own, ~r/[^a-z0-9]+/, "-") == page,
               "#{slug}: #{name} has the kit of #{page}"
      end
    end

    test "Fragment Zero's Striker uses its Right Hook, not the abilities of the Exploder" do
      striker = Enum.find(doc(3180)["trash"], &(&1["creature_id"]["normal"] == 68_883))
      # Its own page lists Right Hook at level 6; its veteran row (69687) has Frenzy.
      assert Enum.map(striker["script"]["encounter"]["abilities"], &{&1["difficulty"], &1["spell4_id"]}) ==
               [{"normal", 55_844}, {"veteran", 38_918}]
    end
  end

  describe "the scripts" do
    test "each mission has a map script bound to its world and an event script bound to its event" do
      for {world, slug, main, events, module} <- @missions do
        assert module.public_event() == main || module == BezgelorWorld.Scripts.RageLogic, slug
        assert Enum.any?(Registry.lookup(:map, world), fn {mod, _} -> mod == module end), "#{slug}: map script"
        for event <- events, event == main, do: assert(Registry.lookup(:public_event, event) != [], "#{slug}: event script")
      end
    end
  end

  describe "the shiphand blocks" do
    test "every spell, creature, objective and place a block names exists, and every entry has a provenance and a basis" do
      for {world, slug, _, events, _} <- @missions do
        block = doc(world)["shiphand"] || %{}
        objective_ids = for e <- events, o <- BezgelorData.PublicEvents.template(e).objectives, do: o.id

        assert block == %{} or (block["provenance"] in @classes and is_binary(block["basis"]) and block["basis"] != ""), slug

        for spell <- (block["join_auras"] || []) ++ List.flatten(Map.values(block["phase_auras"] || %{})), do: assert({:ok, _} = BezgelorData.Store.get(:spells, spell), "#{slug}: spell #{spell}")
        for {_phase, wl} <- block["teleports"] || %{}, do: assert({:ok, _} = BezgelorData.get_world_location(wl), "#{slug}: place #{wl}")

        for {event, %{"on_success" => next}} <- block["events"] || %{} do
          assert String.to_integer(event) in events

          # (Rage Logic's 213 names the move alone: Scripts.RageLogicSpeeders starts 214 itself, once the group is through the hatch)
          if {world, event} == {1627, "213"},
            do: assert(next == %{"teleport" => 24_756}),
            else: assert(next["start"] in events)

          assert {:ok, _} = BezgelorData.get_world_location(next["teleport"])
        end

        for entry <- (block["waves"] || []) ++ (block["auras"] || []) ++ (block["holdouts"] || []) ++ List.wrap(block["escort"]) ++ (block["death_spawns"] || []) ++ (block["activate_spawns"] || []) do
          assert entry["provenance"] in @classes and is_binary(entry["basis"]) and entry["basis"] != "", "#{slug}: #{inspect(entry["id"])} provenance"

          for trigger <- [entry["start"] | List.wrap(entry["stop"])], is_map(trigger) do
            assert trigger["event"] in events and trigger["objective"] in objective_ids, "#{slug}: trigger #{inspect(trigger)}"
            assert trigger["status"] in ["active", "succeeded", "failed"]
          end

          if adv = entry["advance"], do: assert(adv["objective"] in objective_ids)

          for c <- creature_ids(entry["creatures"] || []) ++ creature_ids(entry["spawn"]) ++ creature_ids(entry["creature"]) ++
                     creature_ids(for(w <- entry["waves"] || List.flatten(entry["variants"] || []), l <- List.wrap(w), %{"creature" => c} <- List.wrap(l), do: c)) do
            assert {:ok, _} = BezgelorData.Store.get_creature_full(c), "#{slug}: creature #{c}"
          end

          for spell <- List.wrap(entry["spell"]), do: assert({:ok, _} = BezgelorData.Store.get(:spells, spell))
          for site <- (entry["sites"] || []) ++ (entry["points"] || []) ++ List.wrap(entry["site"]) ++ (entry["path"] || []), is_integer(site), do: assert({:ok, _} = BezgelorData.get_world_location(site), "#{slug}: place #{site}")
        end
      end
    end
  end

  # The client keeps a door prop shut until its unit says open: a unit that is not `open` and has no entry never opens.
  test "each door that opens on the way stands shut on its prop, says when it opens, and has a map script that opens it" do
    for {world, slug, _, events, module} <- @missions, block = doc(world)["shiphand"], doors = block["doors"] do
      objective_ids = for e <- events, o <- BezgelorData.PublicEvents.template(e).objectives, do: o.id
      # (a door unit, entity type 4: the Airlock Hatch of Deep Space Exploration stands on a door as well, but players use it)
      shut = for %{"active_prop_id" => prop, "entity_type" => 4} = s <- doc(world)["spawns"], s["open"] != true, do: prop
      assert Enum.sort(shut) == Enum.sort(Enum.map(doors, & &1["prop"])), "#{slug}: the shut doors and the doors that open"

      for door <- doors do
        assert door["provenance"] in @classes and is_binary(door["basis"]) and door["basis"] != "", "#{slug}: door #{door["prop"]}"

        case door do
          %{"range" => range} when not is_map_key(door, "open_on") -> assert range > 0
          %{"open_on" => on} when not is_map_key(door, "range") -> assert on["event"] in events and on["objective"] in objective_ids and on["status"] in ["active", "succeeded", "failed"]
        end
      end

      doors_script = Module.concat(module, Doors)
      assert Enum.any?(Registry.lookup(:map, world), fn {mod, _} -> mod == doors_script end), "#{slug}: #{inspect(doors_script)}"
    end
  end

  defp creature_ids(list) when is_list(list), do: Enum.flat_map(list, &creature_ids/1)
  defp creature_ids(%{} = ids), do: ids |> Map.take(["normal", "veteran"]) |> Map.values() |> Enum.filter(&is_integer/1)
  defp creature_ids(id) when is_integer(id), do: [id]
  defp creature_ids(_), do: []
end
