defmodule BezgelorWorld.Zone.ObjectiveTeleportsDrillTest do
  @moduledoc """
  Every teleporter step that has a mover, played the way a client must play it (bez-8ta3):
  the real zone (its captured and designed spawns, its scripts, the Eldan pads), the quest at that step,
  and only what the client would let a player do.

    * A unit to use must be one the client was shown (ServerEntityCreate), stand within its activation's
      reach (the activate spell's range, else 5 m) of a floor the player can stand on, and offer a click
      (an activate spell, or a portal). The floor is the height the captured standing creatures within
      20 m share, else the terrain. The levelling bots passed "Last Resistance" only because they sent the
      activation straight to the server: the Ship Controls stood 6 m above the dock (report 7).
    * A pad is walked onto from beside it; an EnterArea step is walked into.
    * A step a cutscene does (`@scenes`) is played from where it begins: the scene is shown, and the client
      reports its end at once, as when a player skips it.
    * A step that opens a portal ("Psychic Rescue in Progress") moves nobody itself: the portal is out of the
      player's view before it and in view after it, and the player goes through the portal, which does the next step.
    * The move must come (`{:teleport_to, location}` to the connection, or `{:use_portal, unit}` for a
      walk-in instance portal), land where the data says, on the ground where the terrain is known, and
      the step must be credited.

  The cases come from `objective_teleports.json`: its destinations and its `covered` claims. A clickable
  instance portal is checked up to the click (shown, in reach, `Instances.portal/1` into the step's world):
  the click itself is the connection's (`Instances.portal_interact/2`), outside the zone.

  `DRILL_ONLY=8366` runs one step (by objective id); `DRILL_VERBOSE=1` prints every case; `DRILL_PLAN=<file>`
  writes what each case did (where the player stood or walked, the unit used, where it must land) for
  `tools/objective_teleports/network_drill.py`, which plays the same steps over the network against a
  running server. A cutscene's steps are not written: that tool plays no cutscene.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias Ecto.Adapters.SQL.Sandbox

  alias BezgelorData.Store
  alias BezgelorWorld.{Instances, ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Scripts.MutuallyAssuredDestruction
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 900_000

  @default_reach 5.0
  @floor_radius 20.0
  @near 30.0
  @enter_area 22
  @activate_place 5
  @activate_entity 12

  # Steps a cutscene does, with nothing to use and nowhere to walk: "Escape from the Terraformer" of Mutually
  # Assured Destruction (`MutuallyAssuredDestruction`), begun at the Terraformer (its marker,
  # WorldLocation2 17881, on 13691 only) in the Blasted Fields. The move comes when the client reports the scene's end.
  @scenes %{13_691 => 17_881, 13_692 => 17_881}
  @scene_ended 3

  setup_all do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/objective_teleports.json")
    {:ok, table: path |> File.read!() |> Jason.decode!()}
  end

  # ---- the cases ------------------------------------------------------------------------------

  defp cases(table) do
    parsed = ObjectiveTeleports.parse(table)

    # The unit a player uses for a step a script credits (`used_unit`: the Ship Controls of 8366).
    used = Map.new(table["teleports"], &{&1["objective"], &1["used_unit"]})

    # Where a player stood to use the unit, for a unit on a floor the captures do not show (`used_from`: the deck
    # of the Exile Transport Ship of 8999, from the positions of players who used its controls).
    used_from = Map.new(table["teleports"], &{&1["objective"], &1["used_from"]})

    # An exit unit that serves no step (the way back from Celestion, 37049) is tested on its own
    # (Zone.ExitUnitsTest): the drill plays steps.
    entries =
      for e <- List.flatten(Map.values(parsed.by_quest)) ++ Map.values(parsed.units),
          e.objective != nil do
        kind = if e.creature, do: :exit_unit, else: :objective

        %{
          objective: e.objective,
          quest: e.quest,
          kind: kind,
          entry: e,
          used_unit: used[e.objective],
          used_from: used_from[e.objective]
        }
      end

    claims =
      for c <- table["covered"], c["by"] != "objective_teleports" do
        %{objective: c["objective"], quest: c["quest"], kind: String.to_atom(c["by"]), claim: c}
      end

    only = System.get_env("DRILL_ONLY")
    all = entries ++ claims
    if only, do: Enum.filter(all, &(Integer.to_string(&1.objective) == only)), else: all
  end

  # ---- the drill --------------------------------------------------------------------------------

  @tag :database
  test "every teleporter step with a mover moves a player who plays it as a client must", %{
    table: table
  } do
    results = for c <- cases(table), do: {c, drill(c)}
    verbose = System.get_env("DRILL_VERBOSE") == "1"

    for {c, r} <- results, verbose or r != :ok do
      IO.puts("  #{c.objective} (quest #{c.quest}, #{c.kind}): #{inspect(r)}")
    end

    failures =
      for {c, {:error, why}} <- results,
          do: "#{c.objective} (quest #{c.quest}, #{c.kind}): #{why}"

    IO.puts("drill: #{length(results)} steps, #{length(failures)} failed")
    write_plan(results)
    assert results != []
    assert failures == [], Enum.join(failures, "\n")
  end

  # The Arkship Heist is the third step of the Genesis Key. On entry the zone sets its quest
  # aside without the worn key, so the Enigma Chamber and Secret Ops Center pads stay dim.
  @keys %{9501 => 42_222, 9502 => 42_223}

  defp character_id(quest, faction) when is_map_key(@keys, quest) do
    race = if faction == 167, do: 1, else: 5
    {_account, %{id: id}} = account_with_character(%{race: race, faction_id: faction, level: 50})

    BezgelorDb.Repo.insert!(%BezgelorDb.Schema.InventoryItem{
      character_id: id,
      item_id: Map.fetch!(@keys, quest),
      container_type: :equipped,
      slot: 9,
      imbuement_progress: 2
    })

    BezgelorDb.WornCache.invalidate(id)
    on_exit(fn -> BezgelorDb.WornCache.invalidate(id) end)
    id
  end

  defp character_id(_, _), do: 70_000 + System.unique_integer([:positive])

  # Each step has its own character and zones. Give them a shared transaction just
  # for that step, so the drill does not hold one connection for the entire file.
  defp drill(c) do
    owner = Sandbox.start_owner!(BezgelorDb.Repo, shared: true)

    try do
      drill_step(c)
    after
      Sandbox.stop_owner(owner)
    end
  end

  defp drill_step(c) do
    with {:ok, info} <- Info.get(c.quest),
         index when is_integer(index) <- Enum.find_index(info.objectives, &(&1.id == c.objective)) do
      objective = Enum.at(info.objectives, index)
      # The character is of the quest's faction: a Dominion quest (questPlayerFactionEnum 1) is played by a
      # Dominion character (faction 166); the Exile default (167) is hostile to the Dominion guards of the Annex.
      faction = quest_faction(info)
      Process.put(:drill_faction, faction)
      id = character_id(c.quest, faction)
      MemoryStore.reset(id)

      progress =
        for {o, i} <- Enum.with_index(info.objectives),
            do: if(i < index, do: max(Info.max_progress(o), 1), else: 0)

      MemoryStore.save_quest(id, %{
        id: c.quest,
        state: 1,
        flags: 2,
        objectives: progress,
        reset: nil
      })

      # Nothing an earlier case left behind (packets, a move) is read as this one's.
      flush()

      try do
        run(c, objective, index, id)
      after
        stop_zones()
        MemoryStore.reset(id)
      end
    else
      _ -> {:error, "quest #{c.quest} has no objective #{c.objective}"}
    end
  catch
    kind, reason ->
      {:error, "#{kind}: #{Exception.format_banner(kind, reason) |> String.slice(0, 300)}"}
  end

  defp run(%{kind: :objective, objective: objective, entry: e} = c, _o, index, id)
       when is_map_key(@scenes, objective),
       do: watch_and_expect(@scenes[objective], id, c, index, e.to)

  # A step moved by its own completion: walk into the area, or use the unit that credits it.
  defp run(%{kind: :objective, used_unit: unit, entry: e} = c, o, index, id)
       when is_integer(unit),
       do: use_and_expect(unit, o, id, c, index, e.to)

  # An ActivateEntity (5) done at its place ("Locate Stephanus the Traitor", 17874) is walked into too.
  defp run(%{kind: :objective, entry: e} = c, %{type: type} = o, index, id)
       when type in [@enter_area, @activate_place] do
    with {:ok, {world, place}} <- credit_place(o) do
      walk_and_expect(world, place, id, c, index, e.to)
    end
  end

  defp run(%{kind: :objective, entry: e} = c, %{type: @activate_entity} = o, index, id),
    do: use_and_expect(o.data, o, id, c, index, e.to)

  # A quest's door with no press (`PortalPads.walk_in_quest_door?/1`) is walked into, any other unit used.
  defp run(%{kind: :exit_unit, entry: e} = c, o, index, id) do
    if BezgelorWorld.Zone.PortalPads.walk_in_quest_door?(e.creature) do
      case unit_spots(e.creature, o) do
        [{world, place} | _] -> walk_and_expect(world, place, id, c, index, e.to)
        [] -> {:error, "no spawn of Creature2 #{e.creature}"}
      end
    else
      use_and_expect(e.creature, o, id, c, index, e.to)
    end
  end

  defp run(%{kind: :own_unit} = c, o, index, id),
    do: use_and_expect(o.data, o, id, c, index, :any)

  # A claim's candidates in order, each from a fresh start (the quest at the step again): the first that
  # moves the player and credits the step wins.
  defp run(%{kind: :eldan, claim: %{"ids" => ids}} = c, o, index, id) do
    first_ok(ids, c, o, index, id, fn tid ->
      case Teleporters.get(tid) do
        nil -> {:error, "no Eldan teleporter #{tid}"}
        t -> pad_and_expect(t, o, id, c, index)
      end
    end)
  end

  defp run(%{kind: kind, claim: %{"creatures" => cids}} = c, o, index, id)
       when kind in [:unit, :portal],
       do: first_ok(cids, c, o, index, id, &portal_or_unit(&1, o, id, c, index))

  defp run(%{kind: :lit_door, claim: %{"creatures" => cids}} = c, o, index, id),
    do: first_ok(cids, c, o, index, id, &light_and_walk(&1, o, id, c, index))

  defp run(%{kind: :opens_portal, claim: %{"creatures" => cids}} = c, o, index, id),
    do: first_ok(cids, c, o, index, id, &open_and_use(&1, o, id, c, index))

  defp run(c, _o, _index, _id), do: {:error, "no drill for #{inspect(c.kind)}"}

  defp first_ok(candidates, c, o, index, id, try_one) do
    Enum.reduce_while(candidates, [], fn cand, errors ->
      reset_quest(id, c, o, index)

      case try_one.(cand) do
        :ok -> {:halt, :ok}
        {:error, why} -> {:cont, errors ++ ["#{cand}: #{why}"]}
      end
    end)
    |> case do
      :ok -> :ok
      errors -> {:error, Enum.join(errors, "; ")}
    end
  end

  defp reset_quest(id, c, _o, index) do
    {:ok, info} = Info.get(c.quest)

    progress =
      for {o, i} <- Enum.with_index(info.objectives),
          do: if(i < index, do: max(Info.max_progress(o), 1), else: 0)

    MemoryStore.save_quest(id, %{
      id: c.quest,
      state: 1,
      flags: 2,
      objectives: progress,
      reset: nil
    })

    flush()
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  # Where an EnterArea step is credited: its first place (Quest.Info's locations), as {world, position}.
  defp credit_place(o) do
    case Enum.find_value(o.locations, &location/1) do
      nil -> {:error, "objective #{o.id} has no place"}
      wp -> {:ok, wp}
    end
  end

  defp location(id) do
    case Store.get_world_location(id) do
      {:ok, l} -> {l.worldId, {l.position0 / 1, l.position1 / 1, l.position2 / 1}}
      _ -> nil
    end
  end

  defp places(o) do
    (o.locations ++ Map.get(o, :direction, [])) |> Enum.map(&location/1) |> Enum.reject(&is_nil/1)
  end

  # Quest2 questPlayerFactionEnum: 0 Exile, 1 Dominion, anything else for both (faction 167 and 166).
  defp quest_faction(info) do
    case Info.field(info, :questPlayerFactionEnum) do
      1 -> 166
      _ -> 167
    end
  end

  # (`scripts`: a zone of ScriptCase runs none by itself)
  defp zone_for(world, scripts \\ []) do
    zone =
      start_zone(
        world_id: world,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: scripts,
        shared_database: true
      )

    _ = Instance.info(zone)
    Process.put(:drill_zones, [zone | Process.get(:drill_zones, [])])
    zone
  end

  # Each step's zones (the one it is played in, the one the player arrives in) end with the step:
  # a zone is a live process with its creatures and timers, and left to ScriptCase's on_exit at the
  # end of the whole test they pile up (52 by the last of 32 steps), until a call into the zone
  # registry no longer answers in 10 s on a loaded machine.
  defp stop_zones do
    for {world, instance} = zone <- Process.delete(:drill_zones) || [],
        pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone),
        is_pid(pid) do
      ref = Process.monitor(pid)
      InstanceSupervisor.stop_instance(world, instance)

      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      after
        5_000 -> flunk("zone #{world}/#{instance} did not stop")
      end
    end

    :ok
  end

  # The player enters with a connection; what the client is shown is what the connection's view sync
  # would create (`BezgelorProtocol.CreatureView.enter_world/3`: the creatures within 200 m the zone does
  # not keep from this player), registered for the connection as it would be.
  defp enter_at(zone, id, position, level \\ 15) do
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: position,
        character: [level: level, faction_id: Process.get(:drill_faction, 167)],
        health: 100_000
      )

    _ = collect_packets(300)
    {guid, view(zone, guid, conn, position), conn}
  end

  defp view(zone, guid, conn, position) do
    hidden = Instance.hidden_units(zone, guid)

    for c <- Instance.creatures_in_range(zone, position, 200.0, true),
        not MapSet.member?(hidden, c.entity.guid) do
      BezgelorWorld.CreatureViewers.add(c.entity.guid, conn)
      c.entity.creature_id
    end
  end

  # Walks the player along `path`, one movement update per point, and stops once a move has come: the
  # connection ignores the client's movement after a move until the client acknowledges it
  # (`BezgelorProtocol.Teleport.relocate/2`), so a client walks no further where it stood.
  defp walk(zone, guid, conn, path) do
    Enum.reduce_while(path, :ok, fn p, :ok ->
      Instance.player_moved(zone, guid, p, nil)
      _ = Instance.info(zone)
      if moved?(conn), do: {:halt, :ok}, else: {:cont, :ok}
    end)
  end

  # A move the zone sent while it handled the update reaches the test through the connection: a
  # message sent to the connection after the zone answered comes back behind it.
  defp moved?(conn) do
    ref = make_ref()
    send(conn, {:drill_sync, ref})

    receive do
      {:connection_message, {:drill_sync, ^ref}} -> :ok
    after
      2_000 -> :ok
    end

    {:messages, ms} = Process.info(self(), :messages)

    Enum.any?(ms, fn
      {:teleport_to, _} -> true
      {:connection_message, {:use_portal, _}} -> true
      _ -> false
    end)
  end

  defp walk_and_expect(world, place, id, c, index, to) do
    zone = zone_for(world)
    {px, py, pz} = place

    plan(c, index, %{
      action: "walk",
      world: world,
      start: {px + 12.0, py, pz},
      path: [{px + 6.0, py, pz}, place],
      to: to
    })

    {guid, _, conn} = enter_at(zone, id, {px + 12.0, py, pz})
    walk(zone, guid, conn, [{px + 6.0, py, pz}, place])
    expect_move(id, c, index, to)
  end

  # The player stands where the scene begins. Its start moves nobody; its end, reported at once (skipped), does.
  defp watch_and_expect(location_id, id, c, index, to) do
    {:ok, %{worldZoneId: world_zone}} = Store.get_world_location(location_id)
    {world, place} = location(location_id)
    zone = zone_for(world, [{:map, :all, MutuallyAssuredDestruction, nil}])
    {guid, _, conn} = enter_at(zone, id, place)
    Instance.zone_entered(zone, guid, world_zone)

    receive do
      {:sent, :server_cinematic_complete, _data, _verdict} ->
        if moved?(conn) do
          {:error, "moved before the cutscene's end"}
        else
          Instance.cinematic_state(zone, guid, @scene_ended)
          expect_move(id, c, index, to)
        end
    after
      10_000 -> {:error, "no cutscene came (mailbox: #{inspect(mailbox_tags())})"}
    end
  end

  # Each spawn of the unit, nearest the step's places first, until one of them is used and moves the
  # player. The client shows every spawn and a player uses the one in reach; a spawn out of reach
  # (above its floor) does not stop a step that another spawn takes the player through.
  defp use_and_expect(creature_id, o, id, c, index, to) do
    with :ok <- clickable(creature_id) do
      case unit_spots(creature_id, o) do
        [] ->
          {:error, "no spawn of Creature2 #{creature_id}"}

        spots ->
          Enum.reduce_while(spots, [], fn {world, near_at}, errors ->
            reset_quest(id, c, o, index)

            case use_at(creature_id, world, near_at, id, c, index, to) do
              :ok -> {:halt, :ok}
              {:error, why} -> {:cont, errors ++ ["#{inspect(round3(near_at))}: #{why}"]}
            end
          end)
          |> case do
            :ok -> :ok
            errors -> {:error, Enum.join(errors, "; ")}
          end
      end
    end
  end

  defp use_at(creature_id, world, near_at, id, c, index, to) do
    zone = zone_for(world)

    # The unit as the zone has it (designed moves applied), and the floor beside it.
    with {:ok, unit, unit_at} <- live_unit(zone, creature_id, near_at),
         {:ok, stand} <- standing_spot(c, world, unit_at, creature_id),
         :ok <- in_reach(creature_id, stand, unit_at) do
      plan(c, index, %{
        action: "use",
        world: world,
        stand: stand,
        creature_id: creature_id,
        unit_at: unit_at,
        reach: reach(creature_id),
        to: to
      })

      {guid, shown_ids, _conn} = enter_at(zone, id, stand)

      with :ok <- shown(shown_ids, creature_id) do
        press(zone, guid, unit)
        expect_move(id, c, index, to)
      end
    end
  end

  # A step that lights a pad: walked onto before the step it moves nobody; using the step's unit credits the
  # step and moves nobody either; then the pad, left and walked onto again, takes the player through (the move
  # itself is the connection's, `Instances.portal_interact/2`: Zone.BlindingLightTest).
  defp light_and_walk(pad, o, id, c, index) do
    with :ok <- clickable(o.data),
         [{world, near_at} | _] <- unit_spots(o.data, o),
         [{^world, pad_at} | _] <- unit_spots(pad, o),
         zone = zone_for(world),
         {:ok, unit, unit_at} <- live_unit(zone, o.data, near_at),
         {:ok, stand} <- standing_spot(c, world, unit_at, o.data),
         :ok <- in_reach(o.data, stand, unit_at) do
      {guid, shown_ids, conn} = enter_at(zone, id, stand)
      onto = [stand, pad_at]

      with :ok <- shown(shown_ids, o.data),
           :ok <- shown(shown_ids, pad),
           :ok <- walk(zone, guid, conn, onto ++ [stand]),
           {:dark, false} <- {:dark, moved?(conn)},
           _ = press(zone, guid, unit),
           :ok <- credited(id, c, index),
           {:step, false} <- {:step, moved?(conn)} do
        walk(zone, guid, conn, onto)

        if moved?(conn),
          do: :ok,
          else: {:error, "walking onto the lit pad #{pad} moved nobody"}
      else
        {:dark, true} -> {:error, "the pad #{pad} moved the player before the step"}
        {:step, true} -> {:error, "the step itself moved the player"}
        error -> error
      end
    else
      [] -> {:error, "no spawn of Creature2 #{o.data} or #{pad}"}
      error -> error
    end
  end

  # A step that opens a portal (`"shown_after_step"` of designed_scenery.json): before the step the portal is not in the
  # player's view; using the step's unit credits the step and moves nobody; then the portal is in view, and used from
  # beside it takes the player where the entry for its place says (`ObjectiveTeleports.placed/4`), which credits that
  # entry's step.
  defp open_and_use(portal, o, id, c, index) do
    with :ok <- clickable(o.data),
         :ok <- clickable(portal),
         {:ok, world, portal_at} <- opened_by(c, index, portal),
         {:ok, entry} <- entry_at(portal, world, portal_at),
         [{^world, near_at} | _] <- unit_spots(o.data, o),
         zone = zone_for(world),
         {:ok, unit, unit_at} <- live_unit(zone, o.data, near_at),
         {:ok, opened, opened_at} <- live_unit(zone, portal, portal_at),
         {:ok, stand} <- standing_spot(c, world, unit_at, o.data),
         :ok <- in_reach(o.data, stand, unit_at),
         {:ok, beside} <- standing_spot(world, opened_at, portal),
         :ok <- in_reach(portal, beside, opened_at) do
      {guid, shown_ids, conn} = enter_at(zone, id, stand)

      with :ok <- shown(shown_ids, o.data),
           {:before, true} <- {:before, hidden?(zone, guid, opened)},
           _ = press(zone, guid, unit),
           {:step, true} <- {:step, eventually(fn -> credited(id, c, index) == :ok end, 8_000)},
           {:moved, false} <- {:moved, moved?(conn)},
           {:after, true} <-
             {:after, eventually(fn -> not hidden?(zone, guid, opened) end, 3_000)},
           :ok <- walk(zone, guid, conn, [stand, beside]),
           {:moved, false} <- {:moved, moved?(conn)},
           _ = press(zone, guid, opened),
           :ok <- expect_move(id, c, index, entry.to) do
        credited(id, %{c | objective: entry.objective}, objective_index(c.quest, entry.objective))
      else
        {:before, false} ->
          {:error, "the portal #{portal} was in view before the step that opens it"}

        {:step, _} ->
          {:error, "using Creature2 #{o.data} did not credit the step"}

        {:moved, true} ->
          {:error, "the player was moved before using the portal #{portal}"}

        {:after, _} ->
          {:error, "the portal #{portal} did not come into view after the step"}

        error ->
          error
      end
    else
      [] ->
        {:error, "no spawn of Creature2 #{o.data}"}

      [{world, _} | _] ->
        {:error, "Creature2 #{o.data} stands in world #{world}, not in the portal's"}

      error ->
        error
    end
  end

  # Where the portal `portal` stands that step `index` of the case's quest opens.
  defp opened_by(c, index, portal) do
    spots =
      for {world, spawns} <- BezgelorWorld.DesignedSpawns.all(),
          %{creature_id: ^portal, shown_after: {quest, ^index}, position: [x, y, z]} <- spawns,
          quest == c.quest,
          do: {:ok, world, {x / 1, y / 1, z / 1}}

    List.first(spots) || {:error, "the step opens no unit of Creature2 #{portal}"}
  end

  defp entry_at(portal, world, at) do
    case ObjectiveTeleports.placed(portal, world, at) do
      nil -> {:error, "the portal #{portal} the step opens leads nowhere"}
      entry -> {:ok, entry}
    end
  end

  defp objective_index(quest, objective) do
    {:ok, info} = Info.get(quest)
    Enum.find_index(info.objectives, &(&1.id == objective))
  end

  defp hidden?(zone, guid, unit), do: MapSet.member?(Instance.hidden_units(zone, guid), unit)

  defp pad_and_expect(t, o, id, c, index) do
    zone = zone_for(t.world_id)
    {x, y, z} = t.position
    pads = Teleporters.for_world(t.world_id)

    # The step's place first, where an EnterArea is credited before the pad (Security Sync's 9088 at the
    # wing's marker), unless it stands on a pad; then from 15 m off, onto the pad.
    before =
      for {w, p} <- Enum.take(places(o), 1),
          w == t.world_id,
          Enum.all?(pads, &(dist(&1.position, p) > 8.0)),
          do: p

    plan(c, index, %{
      action: "pad",
      world: t.world_id,
      start: {x + 15.0, y, z},
      path: before ++ [{x + 15.0, y, z}, {x + 10.0, y, z}, t.position],
      pad: Map.get(t, :id),
      to: t.to
    })

    {guid, _, conn} = enter_at(zone, id, {x + 15.0, y, z})

    walk(
      zone,
      guid,
      conn,
      [{x + 15.0, y, z}] ++ before ++ [{x + 15.0, y, z}, {x + 10.0, y, z}, t.position]
    )

    case expect_move(id, c, index, t.to, credit?: false) do
      :ok ->
        # Arrival: the player stands where it landed (the client's position after the teleport).
        {zone, guid} = arrive(t.to, guid, id)
        walk_in(zone, guid, t.to, o)
        credited(id, c, index)

      error ->
        error
    end
  end

  # After a teleport the player is somewhere else: in the same world the zone sees it there; in
  # another world it enters that world's zone. Either way an EnterArea step there is credited.
  defp arrive(%{world_id: world, position: p} = to, _guid, id) do
    zone = zone_for(world)
    {guid, _, _conn} = enter_at(zone, id, p)
    {x, y, z} = p
    Instance.player_moved(zone, guid, {x + 0.5, y, z}, nil)

    # The client reports the zone it arrived in (ClientZoneChange), which credits an EnterZone step.
    if zone_id = Map.get(to, :world_zone) || zone_at(world, p),
      do: Instance.zone_entered(zone, guid, zone_id)

    _ = Instance.info(zone)
    {zone, guid}
  end

  # A landing on the door of the EnterZone step's zone leaves the player just outside it, and a player
  # walks in from there. The door is the zone's own exit location (WorldZone `exitLocationId`) where it is a
  # marker of the zone around it (Exo-Lab 83's 20386 was one; its pad now lands on the lab's own pad, issue
  # 1769, so none does at present). The client walks to the zone's nearest marker on that
  # floor and is in the zone there: it reports it (ClientZoneChange to a subzone of the map's zone is taken),
  # and the server finds it by the marker alone (`BezgelorProtocol.WorldZone.interior_at/3`, within 40 m and
  # 15 m of height of the zone's nearest marker). Any other landing is judged where it is.
  @interior_height 15.0

  defp walk_in(zone, guid, %{world_id: world, position: p}, %{type: 17, data: zone_id})
       when is_integer(zone_id) do
    with {:ok, %{exit_location_id: door_id}} when is_integer(door_id) and door_id > 0 <-
           Store.get(:zones, zone_id),
         {^world, door} <- location(door_id),
         true <- dist(door, p) <= 1.0,
         {_, marker} <- nearest_marker_of(world, zone_id, p) do
      Instance.player_moved(zone, guid, marker, nil)
      Instance.zone_entered(zone, guid, zone_id)
      _ = Instance.info(zone)
    end

    :ok
  end

  defp walk_in(_zone, _guid, _to, _o), do: :ok

  # The nearest WorldLocation2 of the zone (or of a zone inside it) in `world`, on the floor of `p`.
  defp nearest_marker_of(world, zone_id, {_, py, _} = p) do
    for l <- Store.get_world_locations_for_world(world),
        l.worldZoneId == zone_id or zone_id in BezgelorProtocol.WorldZone.ancestors(l.worldZoneId),
        at = {l.position0 / 1, l.position1 / 1, l.position2 / 1},
        abs(elem(at, 1) - py) <= @interior_height do
      {dist(at, p), at}
    end
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
  end

  defp zone_at(world, p) do
    case BezgelorData.ZoneMap.zone_at(world, p) do
      {:ok, zone} -> zone
      _ -> nil
    end
  end

  # Every spawn of the unit, nearest the step's places first. The client shows all of them and a player
  # uses the one in reach, so the step is played when one of them takes the player through.
  defp portal_or_unit(cid, o, id, c, index) do
    case unit_spots(cid, o) do
      [] ->
        {:error, "no spawn of Creature2 #{cid}"}

      spots ->
        Enum.reduce_while(spots, [], fn {world, unit_at}, errors ->
          case portal_at(cid, world, unit_at, o, id, c, index) do
            :ok -> {:halt, :ok}
            {:error, why} -> {:cont, errors ++ ["#{inspect(round3(unit_at))}: #{why}"]}
          end
        end)
        |> case do
          :ok -> :ok
          errors -> {:error, Enum.join(errors, "; ")}
        end
    end
  end

  defp portal_at(cid, world, unit_at, o, id, c, index) do
    with {:ok, stand} <- standing_spot(world, unit_at, cid) do
      case Instances.portal(cid) do
        {:ok, %{direction: :enter, world_id: into}} when is_integer(into) ->
          walk_in = BezgelorWorld.Zone.PortalPads.walk_in?(cid)
          zone = zone_for(world)

          if walk_in do
            {ux, uy, uz} = unit_at

            plan(c, index, %{
              action: "portal_walk",
              world: world,
              start: {ux + 15.0, uy, uz},
              path: [{ux + 10.0, uy, uz}, unit_at],
              creature_id: cid,
              into: into
            })

            level = if Map.has_key?(@keys, c.quest), do: 50, else: 15
            {guid, shown_ids, conn} = enter_at(zone, id, {ux + 15.0, uy, uz}, level)

            with :ok <- shown(shown_ids, cid) do
              walk(zone, guid, conn, [{ux + 15.0, uy, uz}, {ux + 10.0, uy, uz}, unit_at])

              receive do
                {:connection_message, {:use_portal, _}} -> :ok
              after
                4_000 -> {:error, "walking onto portal #{cid} sent no use_portal"}
              end
            end
          else
            plan(c, index, %{
              action: "portal_click",
              world: world,
              stand: stand,
              creature_id: cid,
              unit_at: unit_at,
              reach: reach(cid),
              into: into
            })

            {_guid, shown_ids, _conn} = enter_at(zone, id, stand)

            with :ok <- in_reach(cid, stand, unit_at), :ok <- shown(shown_ids, cid) do
              :ok
            end
          end

        # A transport ship or a return unit (transport_ships.json): clicked like an enter portal. The move itself
        # is the connection's (portal_interact, tested in transport_ships_test); here the unit must be in reach,
        # shown, and clickable, and its landing is the one the table gives (Instances.portal/1).
        {:ok, %{direction: :travel}} ->
          plan(c, index, %{
            action: "portal_click",
            world: world,
            stand: stand,
            creature_id: cid,
            unit_at: unit_at,
            reach: reach(cid),
            into: nil
          })

          {_guid, shown_ids, _conn} = enter_at(zone_for(world), id, stand)

          with :ok <- in_reach(cid, stand, unit_at), :ok <- shown(shown_ids, cid) do
            :ok
          end

        {:ok, other} ->
          {:error, "portal #{cid} is #{inspect(other)}"}

        _ ->
          # A unit whose activate spell teleports: use it.
          use_and_expect(cid, o, id, c, index, :any)
      end
    end
  end

  # ---- the client's rules ----------------------------------------------------------------------

  # The spawns of `creature_id` nearest the step's places first: [{world, position}].
  defp unit_spots(creature_id, o) do
    ps = places(o)
    worlds = ps |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    spots =
      for w <- worlds,
          {:ok, zone} <- [Store.get_creature_spawns(w)],
          s <- (zone[:creature_spawns] || []) ++ (zone[:object_spawns] || []),
          s.creature_id == creature_id,
          do: {w, List.to_tuple(Enum.map(s.position, &(&1 / 1)))}

    spots = spots ++ designed_spawns(creature_id, worlds)
    Enum.sort_by(spots, fn {w, p} -> nearest(ps, w, p) end)
  end

  defp designed_spawns(creature_id, worlds) do
    for s <- designed_rows(), s["creature_id"] == creature_id, s["world_id"] in worlds do
      {s["world_id"], List.to_tuple(Enum.map(s["position"], &(&1 / 1)))}
    end
  end

  defp designed_rows do
    for file <- ["designed_spawns.json", "designed_scenery.json"],
        row <-
          Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)
          |> File.read!()
          |> Jason.decode!()
          |> Map.fetch!("spawns"),
        do: row
  end

  defp nearest(ps, w, p),
    do:
      ps
      |> Enum.filter(&(elem(&1, 0) == w))
      |> Enum.map(&dist(elem(&1, 1), p))
      |> Enum.min(fn -> 1.0e9 end)

  # The entry's own standing spot (`used_from`), where it has one.
  defp standing_spot(%{used_from: [x, y, z]}, _world, _at, _creature_id),
    do: {:ok, {x / 1, y / 1, z / 1}}

  defp standing_spot(_c, world, at, creature_id), do: standing_spot(world, at, creature_id)

  # Where a player stands to use a unit at `at`: beside it, on the floor the captured standing creatures
  # within 20 m share (at or below the unit), else on the terrain, else at the unit's own height.
  defp standing_spot(world, {x, y, z} = at, creature_id) do
    floors =
      case Store.get_creature_spawns(world) do
        {:ok, zone} ->
          for s <- zone[:creature_spawns] || [],
              [sx, sy, sz] = s.position,
              :math.sqrt((sx - x) ** 2 + (sz - z) ** 2) <= @floor_radius,
              sy <= y + 1.0,
              s.creature_id != creature_id,
              do: sy / 1

        _ ->
          []
      end

    floor =
      case Enum.sort(floors) do
        [] ->
          case BezgelorData.Terrain.height_at(world, x, z) do
            h when is_number(h) and h <= y + 1.0 -> h
            _ -> y
          end

        sorted ->
          Enum.at(sorted, div(length(sorted), 2))
      end

    {:ok, {x + 1.5, floor, z}}
  end

  defp reach(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, c} -> max((Map.get(c, :activateSpellMaxRange) || 0) * 1.0, @default_reach)
      _ -> @default_reach
    end
  end

  defp in_reach(creature_id, stand, at) do
    d = dist(stand, at)
    r = reach(creature_id)

    if d <= r,
      do: :ok,
      else:
        {:error,
         "Creature2 #{creature_id} at #{inspect(round3(at))} is #{Float.round(d, 1)} m from the floor beside it " <>
           "#{inspect(round3(stand))}, past its reach (#{r} m): the client offers no click"}
  end

  defp clickable(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, c} ->
        spells =
          for i <- 0..3,
              s = Map.get(c, String.to_atom("spell4IdActivate0#{i}")) || 0,
              s > 0,
              do: s

        if spells != [] or (Map.get(c, :instancePortalId) || 0) > 0,
          do: :ok,
          else: {:error, "Creature2 #{creature_id} has no activation the client could offer"}

      _ ->
        {:error, "no Creature2 #{creature_id}"}
    end
  end

  defp shown(created, creature_id) do
    if creature_id in created,
      do: :ok,
      else:
        {:error,
         "the client was not shown Creature2 #{creature_id} (#{length(Enum.uniq(created))} kinds in view)"}
  end

  defp live_unit(zone, creature_id, at) do
    case creatures_of(zone, creature_id, at, 60.0) do
      [c | _] -> {:ok, c.entity.guid, c.entity.position}
      [] -> {:error, "Creature2 #{creature_id} is not in the zone near #{inspect(round3(at))}"}
    end
  end

  # ClientActivateUnitCast; a ClientSideInteraction prompt (yes/no) is answered yes as the client's window does.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :no_spell
    end
  end

  # ---- what must happen -----------------------------------------------------------------------

  defp expect_move(id, c, index, to, opts \\ []) do
    receive do
      {:teleport_to, location} ->
        with :ok <- lands(location, to), :ok <- on_ground(location), :ok <- moved_once() do
          if Keyword.get(opts, :credit?, true) do
            # The client lands and reports its zone: an EnterZone step is credited there.
            arrive(location, nil, id)
            credited(id, c, index)
          else
            :ok
          end
        end
    after
      8_000 -> {:error, "no teleport came (mailbox: #{inspect(mailbox_tags())})"}
    end
  end

  # One move per step: a second one (a pad's comes `Teleporters.carry_delay_ms/0` after it fires) would
  # carry the player again, and here it would be read as the next case's move.
  defp moved_once do
    receive do
      {:teleport_to, again} ->
        {:error,
         "a second move came (#{inspect(again[:source])}), to world #{again.world_id} at " <>
           inspect(round3(again.position))}
    after
      Teleporters.carry_delay_ms() + 300 -> :ok
    end
  end

  defp lands(_location, :any), do: :ok

  defp lands(location, to) do
    cond do
      location.world_id != to.world_id ->
        {:error, "landed in world #{location.world_id}, the data says #{to.world_id}"}

      dist(location.position, to.position) > 1.0 ->
        {:error,
         "landed at #{inspect(round3(location.position))}, the data says #{inspect(round3(to.position))}"}

      true ->
        :ok
    end
  end

  # Not under the ground where the terrain is known (the coverage test's rule). Above it is a structure the
  # terrain does not hold; far under it is inside (a lab, a vault).
  defp on_ground(%{world_id: w, position: {x, y, z}}) do
    case BezgelorData.Terrain.height_at(w, x, z) do
      h when is_number(h) and y - h > -20.0 and y - h < -2.0 ->
        {:error, "lands #{Float.round(y - h, 1)} m off the terrain"}

      _ ->
        :ok
    end
  end

  defp credited(id, c, index) do
    done =
      Enum.find_value(1..30, fn _ ->
        progress = get_in(MemoryStore.dump(id), [:quests, c.quest, :objectives]) || []
        if Enum.at(progress, index, 0) > 0, do: true, else: Process.sleep(100) && nil
      end)

    if done, do: :ok, else: {:error, "the step (objective #{c.objective}) was not credited"}
  end

  defp mailbox_tags do
    {:messages, ms} = Process.info(self(), :messages)

    ms
    |> Enum.map(fn
      {:sent, op, _, _} -> op
      {:connection_message, m} -> {:connection_message, elem(m, 0)}
      m when is_tuple(m) -> elem(m, 0)
      m -> m
    end)
    |> Enum.frequencies()
  end

  # ---- DRILL_PLAN: the cases as data, for the network drill ---------------------------------------

  defp plan(c, index, entry) do
    if System.get_env("DRILL_PLAN") do
      step =
        Map.merge(
          %{objective: c.objective, quest: c.quest, index: index, kind: c.kind},
          entry
        )

      Process.put(:drill_plan, [jsonable(step) | Process.get(:drill_plan, [])])
    end

    :ok
  end

  defp write_plan(results) do
    if path = System.get_env("DRILL_PLAN") do
      outcome = Map.new(results, fn {c, r} -> {{c.objective, c.kind}, r == :ok} end)

      steps =
        for s <- Enum.reverse(Process.get(:drill_plan, [])),
            do:
              Map.put(
                s,
                "passed_in_zone",
                Map.get(outcome, {s["objective"], String.to_atom(s["kind"])})
              )

      File.write!(path, Jason.encode!(%{steps: steps}, pretty: true))
      IO.puts("drill plan: #{length(steps)} entries written to #{path}")
    end
  end

  defp jsonable(%{__struct__: _} = s), do: s |> Map.from_struct() |> jsonable()
  defp jsonable(m) when is_map(m), do: Map.new(m, fn {k, v} -> {to_string(k), jsonable(v)} end)
  defp jsonable(t) when is_tuple(t), do: t |> Tuple.to_list() |> Enum.map(&jsonable/1)
  defp jsonable(l) when is_list(l), do: Enum.map(l, &jsonable/1)
  defp jsonable(a) when is_atom(a) and a not in [nil, true, false], do: Atom.to_string(a)
  defp jsonable(v), do: v

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp round3({x, y, z}),
    do: {Float.round(x / 1, 1), Float.round(y / 1, 1), Float.round(z / 1, 1)}
end
