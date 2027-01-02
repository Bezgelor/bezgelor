defmodule BezgelorWorld.ObjectiveTeleportsCoverageTest do
  @moduledoc """
  Every teleporter step, at every level, has something that moves the player (bez-8ta3). Each
  teleporter fix so far answered one player report; this test fails for the next gap first.

  A teleporter step is a quest objective whose text, with its creature links spelled out, says to
  use, take, enter, ride, launch, go through or activate a teleporter, transporter, portal,
  teleport pad or transport ship (the reading of `tools/objective_teleports/generate.py`). Each
  step must be one of:

    * a destination in `objective_teleports.json` (hand-written or generated);
    * a claim under `covered` in that file (an Eldan teleporter, a moving unit, an instance
      portal, the step's own unit), which this test checks against the server's own data;
    * skipped on purpose (`skipped`: the arkship tutorials, a level-1 placeholder quest).

  A step written as `to: null` (no rule derives where it leads) is a gap, and a gap fails this test
  with the reason the file gives: a teleporter step that moves nobody is a broken quest, so it stays a
  failure until something moves the player. `tools/objective_teleports/generate.py` writes the file; a
  new step makes this test fail until the generator (or a hand entry) covers it.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.{Instances, ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.{PortalPads, VisibilityGates}

  @max_level 50
  @near 30.0
  # The same reading as tools/objective_teleports/generate.py (keep the two in step).
  @step ~r/\b(use|take|enter|go through|step onto|step on|ride|launch|activate)\b[^.]{0,40}?\b(teleporters?|transporter|portal|teleport pad|transport ship)\b/i
  # Spell4Effects types that move the target (Teleport, RapidTransport, HousingTeleport, HousingEscape).
  @move_effects [0x41, 0x42, 0x6E, 0x7B]
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @marker_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  setup_all do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/objective_teleports.json")
    {:ok, table: path |> File.read!() |> Jason.decode!()}
  end

  defp text(row) do
    (BezgelorData.Names.text(Map.get(row, :localizedTextIdFull, 0)) || "")
    |> String.replace(~r/<[^>]+>/, "")
    |> then(
      &Regex.replace(~r/\$m?\(creature=(\d+)\)/, &1, fn _, id ->
        case Store.get_creature_full(String.to_integer(id)) do
          {:ok, c} -> Map.get(c, :description) || ""
          _ -> ""
        end
      end)
    )
  end

  defp position(%{position0: x, position1: y, position2: z}), do: {x / 1, y / 1, z / 1}

  # The step's places: those that a designed area gives it in place of its own (`replace`), else its map markers and its
  # direction's markers, as {world, position}.
  defp places(row) do
    ids =
      case BezgelorWorld.Quest.DesignedAreas.get(Map.get(row, :ID) || row.id) do
        %{replace: true, world_locations: moved} ->
          moved

        _ ->
          for(k <- @marker_keys, id = Map.get(row, k, 0), id != 0, do: id) ++
            Store.quest_direction_locations(Map.get(row, :questDirectionId, 0))
      end

    for id <- ids, {:ok, l} <- [Store.get_world_location(id)], do: {l.worldId, position(l)}
  end

  defp steps do
    for q <- Store.list(:quests),
        Map.get(q, :conLevel, 0) <= @max_level,
        key <- @objective_keys,
        id = Map.get(q, key, 0),
        id != 0,
        {:ok, row} <- [Store.get_quest_objective(id)],
        Regex.match?(@step, text(row)),
        do: %{quest: q.id, objective: id, row: row, text: text(row), level: q.conLevel}
  end

  defp skipped?(step, table) do
    worlds = MapSet.new(places(step.row), &elem(&1, 0))

    Enum.any?(table["skipped"], fn s ->
      s["quest"] == step.quest or MapSet.member?(worlds, s["world"])
    end)
  end

  # An instance portal moves a player only where the server knows where it leads (`Instances.portal/1`):
  # any other portal row answers "instance not found" (the spaceport's transport terminals), and so does the
  # entrance of an instance the server does not have (`:unbuilt`). A unit with no
  # portal row is one when an instance's data lists it (The Arkship Heist's 62121 and 62122, walked onto).
  defp moves?(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, c} ->
        (((Map.get(c, :instancePortalId) || 0) > 0 or
            Map.has_key?(BezgelorData.Instances.portals(), creature_id)) and
           match?({:ok, %{direction: d}} when d != :unbuilt, Instances.portal(creature_id))) or
          Enum.any?(0..3, fn i ->
            spell = Map.get(c, String.to_atom("spell4IdActivate0#{i}")) || 0

            spell > 0 and
              Enum.any?(
                Store.get_spell4_effects(spell),
                &(Map.get(&1, :effectType) in @move_effects)
              )
          end)

      _ ->
        false
    end
  end

  defp spawns_of(creature_id, worlds) do
    designed =
      for file <- ["designed_spawns.json", "designed_scenery.json"],
          spawn <-
            Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)
            |> File.read!()
            |> Jason.decode!()
            |> Map.fetch!("spawns"),
          do: spawn

    captured =
      for w <- worlds,
          {:ok, zone} <- [Store.get_creature_spawns(w)],
          s <- (zone[:creature_spawns] || []) ++ (zone[:object_spawns] || []),
          s.creature_id == creature_id,
          do: {w, List.to_tuple(Enum.map(s.position, &(&1 / 1)))}

    captured ++
      for s <- designed,
          s["creature_id"] == creature_id,
          s["world_id"] in worlds,
          do: {s["world_id"], List.to_tuple(Enum.map(s["position"], &(&1 / 1)))}
  end

  defp near?(spots, places),
    do:
      Enum.any?(spots, fn {w, p} ->
        Enum.any?(places, fn {pw, pp} -> pw == w and dist(p, pp) <= @near end)
      end)

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # Does a player on the step (its quest accepted, the objectives before it done, no other quest) see the
  # unit? A visibility gate the server applies (`Zone.VisibilityGates`) decides; Alpha Sanctum's portals
  # (71609, 71610) show only on "Alpha Sanctum Expedition", not on the Drusera quests by whose marker they stand.
  defp shown_at?(creature_id, step) do
    case VisibilityGates.gate(creature_id) do
      nil ->
        true

      gate ->
        {:ok, info} = Info.get(step.quest)
        index = Enum.find_index(info.objectives, &(&1.id == step.objective)) || 0

        progress =
          for {o, i} <- Enum.with_index(info.objectives),
              do: if(i < index, do: max(Info.max_progress(o), 1), else: 0)

        log = QuestLog.new([%{id: step.quest, state: 1, flags: 2, objectives: progress}])
        VisibilityGates.shown?(gate, log)
    end
  end

  # Why a coverage claim does not hold, or nil when it does. A claim lists its candidates (several pads or
  # portals can stand by a step: the Combat Training Room's four, lit for different quests); each must be
  # a real mover by the step, and the drill (Zone.ObjectiveTeleportsDrillTest) finds the one that works.
  defp refute_claim(%{"by" => "eldan", "ids" => ids}, step) when ids != [] do
    Enum.find_value(ids, fn id ->
      case Teleporters.get(id) do
        nil ->
          "Eldan teleporter #{id} is not in eldan_teleporters.json"

        t ->
          unless near?([{t.world_id, t.position}], places(step.row)),
            do: "#{id}'s pad is not within #{@near} of the step"
      end
    end)
  end

  defp refute_claim(%{"by" => "unit", "creatures" => cs}, step) when cs != [] do
    places = places(step.row)
    worlds = places |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    Enum.find_value(cs, fn c ->
      cond do
        not moves?(c) ->
          "Creature2 #{c} does not move the player"

        not shown_at?(c, step) ->
          "Creature2 #{c} is not shown to a player on this step (visibility prerequisite #{VisibilityGates.gate(c)})"

        not near?(spawns_of(c, worlds), places) ->
          "no spawn of Creature2 #{c} within #{@near} of the step"

        true ->
          nil
      end
    end)
  end

  # The step moves nobody but lights a pad beside it, which does (the Exit Teleporter of "Blinding Light"):
  # a walk-in door, dark to a player on the step and lit once the step is done.
  defp refute_claim(%{"by" => "lit_door", "creatures" => cs}, step) when cs != [] do
    places = places(step.row)
    worlds = places |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    {:ok, info} = Info.get(step.quest)
    index = Enum.find_index(info.objectives, &(&1.id == step.objective))

    log = fn done ->
      progress =
        for {o, i} <- Enum.with_index(info.objectives),
            do: if(i < done, do: max(Info.max_progress(o), 1), else: 0)

      QuestLog.new([%{id: step.quest, state: 1, flags: 2, objectives: progress}])
    end

    Enum.find_value(cs, fn c ->
      rule = PortalPads.lit_rule(c)

      cond do
        not PortalPads.walk_in_door?(c) ->
          "Creature2 #{c} is no door a player walks into"

        rule == nil or PortalPads.lit?(rule, log.(index)) ->
          "Creature2 #{c} is lit before the step is done"

        not PortalPads.lit?(rule, log.(index + 1)) ->
          "Creature2 #{c} stays dark once the step is done"

        not near?(spawns_of(c, worlds), places) ->
          "no spawn of Creature2 #{c} within #{@near} of the step"

        true ->
          nil
      end
    end)
  end

  # The step's own unit moves the player: by its activate spell, or as an exit unit of
  # objective_teleports.json for a player on the step's quest (the Psionic Portal Dynamo of 9063).
  defp refute_claim(%{"by" => "own_unit", "creatures" => [c]}, step) do
    log = %{quests: %{step.quest => %{state: 1}}}

    cond do
      step.row.type != 12 or step.row.data != c ->
        "the step does not activate Creature2 #{c}"

      not moves?(c) and ObjectiveTeleports.exit_unit(c, log) == nil ->
        "Creature2 #{c} does not move the player"

      true ->
        nil
    end
  end

  # The step brings the unit that moves the player: a designed spawn shown once the step is done, with an entry of its
  # own for that place (the Psionic Portal that the dynamo of 9063 opens).
  defp refute_claim(%{"by" => "opens_portal", "creatures" => [c]}, step) do
    {:ok, info} = Info.get(step.quest)
    index = Enum.find_index(info.objectives, &(&1.id == step.objective))

    brought =
      for {world, spawns} <- BezgelorWorld.DesignedSpawns.all(),
          %{creature_id: ^c, shown_after: {quest, ^index}, position: [x, y, z]} <- spawns,
          quest == step.quest,
          do: ObjectiveTeleports.placed(c, world, {x, y, z})

    if brought == [] or nil in brought,
      do: "the step brings no unit of Creature2 #{c} that moves the player"
  end

  defp refute_claim(%{"by" => "portal", "creatures" => [c], "world" => w}, step) do
    worlds = step.row |> places() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    cond do
      step.row.type != 17 ->
        "a portal claim is for an EnterZone step"

      get_in(BezgelorData.Instances.portals(), [c, :world_id]) != w ->
        "Creature2 #{c} is not a portal into world #{w}"

      spawns_of(c, worlds) == [] ->
        "Creature2 #{c} does not stand in the step's world"

      not shown_at?(c, step) ->
        "Creature2 #{c} is not shown to a player on this step (visibility prerequisite #{VisibilityGates.gate(c)})"

      true ->
        nil
    end
  end

  defp refute_claim(%{"by" => "objective_teleports"}, step) do
    table = ObjectiveTeleports.all()
    entries = table.by_quest |> Map.get(step.quest, []) |> Enum.map(& &1.objective)

    units =
      Enum.map(Map.values(table.units) ++ List.flatten(Map.values(table.placed)), & &1.objective)

    unless step.objective in entries or step.objective in units,
      do: "no objective_teleports entry for objective #{step.objective}"
  end

  defp refute_claim(claim, _step), do: "unknown claim #{inspect(claim)}"

  test "every teleporter step has something that moves the player", %{table: table} do
    destinations = for e <- table["teleports"], e["to"] != nil, do: e["objective"]
    # (An exit unit with no destination, the way back from Celestion, is no step's gap.)
    gaps = for e <- table["teleports"], e["to"] == nil, e["objective"] != nil, do: e["objective"]
    unknown = Map.new(table["teleports"], &{&1["objective"], &1["unknown"]})
    claims = Map.new(table["covered"], &{&1["objective"], &1})

    found = steps()
    assert length(found) > 30, "the step reading found only #{length(found)} steps"

    problems =
      for step <- found, not skipped?(step, table), reduce: [] do
        acc ->
          cond do
            step.objective in destinations ->
              acc

            step.objective in gaps ->
              [
                "#{step.objective} (quest #{step.quest}, level #{step.level}) '#{step.text}' moves nobody " <>
                  "(to: null): #{unknown[step.objective]}"
                | acc
              ]

            claim = claims[step.objective] ->
              case refute_claim(claim, step) do
                nil -> acc
                why -> ["#{step.objective} (quest #{step.quest}): #{why}" | acc]
              end

            true ->
              [
                "#{step.objective} (quest #{step.quest}, level #{step.level}) '#{step.text}' has no mover; " <>
                  "run tools/objective_teleports/generate.py"
                | acc
              ]
          end
      end

    assert problems == [], Enum.join(Enum.reverse(problems), "\n")
  end

  test "each entry names its quest's objective, an existing unit and a destination that resolves",
       %{table: table} do
    parsed = ObjectiveTeleports.parse(table)
    by_quest = parsed.by_quest |> Map.values() |> List.flatten()
    units = Map.values(parsed.units) ++ Enum.concat(Map.values(parsed.placed))

    for e <- table["teleports"] do
      # An exit unit with no quest (a door and its way back) serves anyone.
      info =
        if e["quest"] == nil and e["creature"] != nil and e["objective"] == nil do
          nil
        else
          assert {:ok, info} = Info.get(e["quest"]), "quest #{e["quest"]}"
          info
        end

      if e["objective"],
        do:
          assert(
            e["objective"] in Enum.map(info.objectives, & &1.id),
            "objective #{e["objective"]} of #{e["quest"]}"
          )

      if e["creature"], do: assert({:ok, _} = Store.get_creature_full(e["creature"]))

      case e["to"] do
        nil ->
          assert is_binary(e["unknown"]), "a gap says why"

        %{"world_location" => id} ->
          assert {:ok, _} = Store.get_world_location(id), "WorldLocation2 #{id}"

        %{"world_id" => _, "position" => [_, _, _]} ->
          :ok
      end

      if e["to"] != nil do
        loaded = if e["creature"], do: units, else: by_quest

        assert Enum.any?(
                 loaded,
                 &(&1.objective == e["objective"] and &1.creature == e["creature"])
               ),
               "#{inspect(e["label"])} loads"
      end

      assert e["provenance"] in ["reference", "derived", "guess"]
      assert is_binary(e["derived"] || e["unknown"])
    end
  end

  # A destination is not buried: never between 2 and 20 units under the terrain. Above the terrain is
  # something the terrain does not hold (Star-Comm Station's surface pad, WorldLocation2 19317, is 40.7
  # above it; Darkwhisper Enclave's marker 26686, 15.8): the client's own markers stand on its own
  # structures. Far under the terrain is inside (a lab or a vault under the hillside).
  #
  # One landing is under the terrain map and on the ground: the way out of Shadow Queen's Den, 'Burrow to
  # Celestion' (Creature2 47691), lands in the pit of the burrow's entrance, which the map does not hold. The
  # captured entrance (47690) stands in that pit too, 3 m away, and the landing is accepted only beside it.
  @pit_landings %{47_691 => 47_690}

  @tag :terrain
  test "a destination is not under the ground", %{table: table} do
    parsed = ObjectiveTeleports.parse(table)

    for e <- List.flatten(Map.values(parsed.by_quest)) ++ Map.values(parsed.units),
        {x, y, z} = e.to.position,
        ground = BezgelorData.Terrain.height_at(e.to.world_id, x, z),
        is_number(ground),
        y - ground > -20.0 do
      assert y - ground >= -2.0 or beside_captured?(@pit_landings[e.creature], e.to),
             "#{e.label} lands #{Float.round(y - ground, 1)} units under the terrain (#{inspect(e.to.position)})"
    end
  end

  # Does a captured spawn of `creature_id` stand within 5 m of `to`, at most 2 m above or below it?
  defp beside_captured?(nil, _to), do: false

  defp beside_captured?(creature_id, %{world_id: world, position: {x, y, z}}) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)

    Enum.any?(spawns, fn %{position: [sx, sy, sz]} = spawn ->
      spawn.creature_id == creature_id and abs(sy - y) <= 2.0 and
        (sx - x) ** 2 + (sz - z) ** 2 <= 25.0
    end)
  end
end
