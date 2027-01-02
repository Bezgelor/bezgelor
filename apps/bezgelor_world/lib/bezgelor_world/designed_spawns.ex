defmodule BezgelorWorld.DesignedSpawns do
  @moduledoc """
  Spawns for quest creatures the NexusForever world data (retail captures)
  doesn't have: quest NPCs that were phased, objects a script spawned, monsters
  a capture missed (#102). `tools/designed_spawns/generate.py` places them from
  the client's own tables (the quest's receiver location, the objective's map
  markers) into `apps/bezgelor_data/priv/data/designed_spawns.json`; every
  entry has a `label` saying where its position comes from, and the whole set
  is a designed value (docs/design/designed-values.md, "Designed spawns").

  `for_world/1` returns a world's entries as spawn definitions in the shape of
  `creature_spawns.json` (`BezgelorWorld.Zone.Creatures` spawns them with the
  captured ones), flagged `designed: true`, as the entity type of the entry
  (Creature2 CreationTypeEnum, see the generator). Missing file: no designed spawns.
  """

  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  require Logger

  @file_name "designed_spawns.json"
  @scenery_file "designed_scenery.json"
  # The Wurm Tunnels' escape ropes and nodes (`BezgelorWorld.Zone.OreWurms`), loaded as designed spawns.
  @wurm_tunnels_file "wurm_tunnels.json"
  @relic_labs_file "relic_labs.json"
  # The units aboard the two crashed ships of Western Grimvault (GitHub #3267).
  @crashed_ships_file "crashed_ships.json"

  # Switches a hand-written entry may name (`"switch"`): the entry is left out while
  # `config :bezgelor_world, <switch>: false`. On by default. docs/design/designed-values.md.
  #   * museum_spawns: the New Imperial Museum of Illium's Artemis Zin and Leg Bone of Shala-Boog
  #     Display, placed by design on the relic quests' own museum markers; the museum has no
  #     captured spawns (reports 1671, 713, 1068, 1173, 1721). The museum's way out (62465) is not
  #     switched, so the switch never strands a player inside.
  #   * mixing_mayhem_drink: the Festive Mystery Drink (63439) of "Mixing Mayhem" (9586), placed
  #     by the tool at the taste-test step's marker (WorldLocation2 46903), where retail's own
  #     spot is not in any table (#1058). `config :bezgelor_world, mixing_mayhem_drink: false` takes the drink away again.
  #   * mixing_mayhem_dominion: the Dominion twin "Mixing Mayhem" (9587): Bloodshaman Zaari (63141), the gather
  #     targets 63430, 63745, 63746 and the Festive Mystery Drink in Auroria (world 22), at the step markers
  #     47243, 47221-47224, 47239-47241, 46893 and 46901, where the capture has none. `config :bezgelor_world,
  #     mixing_mayhem_dominion: false` takes them away again.
  #   * museum_displays: the "Relic Quest End" display of each relic (#1544, 16 units), stood in place on its
  #     pedestal, shown by its own quest gate once the relic is handed in. The position is unconfirmed (no capture
  #     or table places it). `config :bezgelor_world, museum_displays: false` takes the displays out; the pedestals stay.
  #   * fezar_units: the Dominion units of "An All-Consuming Passion" (8818), stood at the quest's own markers
  #     (Fezar's, and the kill marker) where the rules had found the creatures already placed beside the Exile twin
  #     8806 (#969). The Loving Mutation among them is shown only on the quests' kill step
  #     (`Zone.VisibilityGates`), so it no longer stands beside Fezar for every player. `config :bezgelor_world,
  #     fezar_units: false` takes them away again.
  #     The quest ability and the reunion step of both quests are `lure_recording` (`Quest.ZoneAbilities`).
  @switches %{
    "fezar_units" => :fezar_units,
    "museum_spawns" => :museum_spawns,
    "mixing_mayhem_drink" => :mixing_mayhem_drink,
    "mixing_mayhem_dominion" => :mixing_mayhem_dominion,
    "museum_displays" => :museum_displays
  }

  @doc "The settings (`config :bezgelor_world, <switch>`) that switch designed spawns on and off."
  @spec switches() :: [atom()]
  def switches, do: Map.values(@switches)

  @doc """
  Spawn definitions of the designed spawns in `world_id`, without the entries whose switch is
  off (`switched_on?/1`).
  """
  @spec for_world(non_neg_integer()) :: [map()]
  def for_world(world_id), do: all() |> Map.get(world_id, []) |> Enum.filter(&switched_on?/1)

  @doc "Is the switch a spawn definition names (if any) on? `config :bezgelor_world, <switch>: false` turns it off."
  @spec switched_on?(map()) :: boolean()
  def switched_on?(%{switch: switch}) when is_atom(switch),
    do: Application.get_env(:bezgelor_world, switch, true) != false

  def switched_on?(_spawn_def), do: true

  @doc "Every world's designed spawns: `%{world_id => [spawn_def]}`."
  @spec all() :: %{non_neg_integer() => [map()]}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        spawns = load()
        :persistent_term.put({__MODULE__, :all}, spawns)
        spawns

      spawns ->
        spawns
    end
  end

  @doc "The creature ids of a world's designed spawns."
  @spec creature_ids(non_neg_integer()) :: MapSet.t(non_neg_integer())
  def creature_ids(world_id), do: for(s <- for_world(world_id), into: MapSet.new(), do: s.creature_id)

  @doc false
  def parse(%{"spawns" => spawns}) do
    spawns
    |> Enum.map(&spawn_def/1)
    |> Enum.group_by(& &1.world_id)
  end

  def parse(_), do: %{}

  defp spawn_def(e) do
    %{
      world_id: e["world_id"],
      entity_type: entity_type(e["entity_type"]),
      creature_id: e["creature_id"],
      # None unless the entry gives one: the zone numbers a checklist objective's units
      # (`BezgelorWorld.Quest.ChecklistIndex`); a client reads none as 0.
      quest_checklist_idx: e["quest_checklist_idx"],
      # None unless the entry gives one: the Prerequisite a player's quests must meet to see this unit
      # (`BezgelorWorld.Zone.VisibilityGates`).
      prerequisite_id: e["prerequisite_id"],
      # None unless the entry gives one: the unit's hit radius in place of its model's (`Spell.Unit`).
      hit_radius: e["hit_radius"] && e["hit_radius"] * 1.0,
      position: Enum.map(e["position"], &(&1 * 1.0)),
      rotation: Enum.map(e["rotation"] || [0.0, 0.0, 0.0], &(&1 * 1.0)),
      # It stands still unless the entry says how far from its place it wanders (metres).
      wander: e["wander"] || false,
      area_id: e["area_id"] || 0,
      display_info: e["display_info"] || 0,
      outfit_info: e["outfit_info"] || 0,
      faction1: e["faction1"],
      faction2: e["faction2"],
      respawn_time_ms: respawn_time(e["role"], e["respawn_time_ms"] || 0),
      # None unless the entry gives one: the Spline2 it goes along, with the client's spline mode and its pace (m/s), as
      # a captured spawn's (`Zone.Creatures`).
      patrol_path_id: e["patrol_path_id"],
      patrol_mode: e["patrol_mode"],
      patrol_speed: e["patrol_speed"],
      stat_overrides:
        [%{stat_id: 10, value: (e["level"] || 1) * 1.0}] ++
          health(e["health"]) ++ stand_state(e["stand_state"]) ++ stats(e["stat_overrides"]),
      designed: true,
      quest_id: e["quest_id"],
      # The WorldLocation2 row the entry's place came from, when it says (a live event's unit is
      # placed at the marker of the quest data that names it; `BezgelorWorld.LiveEvents`).
      world_location_id: e["world_location_id"],
      label: e["basis"],
      # A kill target placed by a guess (its objective has no marker: beside the quest giver, or
      # in this world in place of one the world data lacks) holds its fire until it is hit
      # (`Zone.CreatureCombat.holds_fire?/1`): such a spot is often where players gather. An
      # entry says `"stand_in": false` when its guessed spot is the enemy's own ground.
      stand_in: e["role"] == "kill" and e["provenance"] == "guess" and e["stand_in"] != false
    }
    |> put_active_prop(e["active_prop_id"])
    |> put_gone_with(e["gone_with"])
    |> put_keep_height(e["role"], e["keep_height"])
    |> put_free_mode()
    |> put_mode(e["mode"])
    |> put_switch(e["switch"])
    |> put_shown_after(e["quest_id"], e["shown_after_step"])
    |> put_unpaid(e["role"], e["respawn_time_ms"] || 0)
  end

  # Somebody a quest needs to speak with comes back when killed, as a captured quest giver does: most of their entries
  # give no respawn time, and with 0 the zone drops a dead unit for good (`Zone.Creatures`), so their quest could be neither taken
  # nor handed in until the zone started again. A creature's area spell aimed at a player is enough to kill one (#3602).
  # Designed, docs/design/designed-values.md, "Designed spawns". The citizens of our own design (`citizen`, `talker`) come back
  # as well, and pay nothing.
  @people ["giver", "receiver", "talk", "citizen", "talker"]
  @people_respawn_ms 60_000

  defp respawn_time(role, 0) when role in @people, do: @people_respawn_ms
  defp respawn_time(_role, ms), do: ms

  # Those same people give no loot and no experience when killed (`Zone.Loot`). What a quest wants of their kill still counts.
  defp put_unpaid(spawn_def, role, 0) when role in @people,
    do: Map.merge(spawn_def, %{no_loot: true, no_experience: true})

  defp put_unpaid(spawn_def, _role, _ms), do: spawn_def

  # A museum's relic display (`role` "display", a Simple object the generator places on its pedestal's
  # spot, `tools/designed_spawns/generate.py`) is sent at the height it was given: created with the client's
  # default movement state, the client lowers a unit onto the terrain under it, which under a museum
  # floor is below the floor, and the displayed relic stood out of sight (the Blue Horizon and Illium
  # museums, release 1.2.1 client test). Designed, docs/design/designed-values.md, "The relic displays of
  # the museums". An entry may also say `"keep_height": true` (`KEEP_HEIGHT` of the generator): Exo-Lab
  # 14's Cage Panels hang on a pillar, and a client test saw one of a pair drop to the floor.
  defp put_keep_height(spawn_def, "display", _keep), do: Map.put(spawn_def, :keep_height, true)
  defp put_keep_height(spawn_def, _role, true), do: Map.put(spawn_def, :keep_height, true)
  defp put_keep_height(spawn_def, _role, _keep), do: spawn_def

  # An entry sent at its own height and tilted (a flame jet of the Broodlab, the nose of Avanti's snowlopp) is
  # created in the Free movement mode: in the Walk mode the client keeps a unit upright and applies the yaw alone, as
  # for a script's tilted unit (`Zone.ScriptHooks`).
  @mode_free 3
  defp put_free_mode(%{keep_height: true, rotation: [_yaw, pitch, roll]} = spawn_def)
       when abs(pitch) > 0.001 or abs(roll) > 0.001,
       do: Map.put(spawn_def, :mode, @mode_free)

  defp put_free_mode(spawn_def), do: spawn_def

  # `"mode"`: the movement mode the unit is created in, in place of what `ServerEntityCreate.creature_mode/2` reads
  # from its row. The client picks a corpse's pose by it: 2 (hover) lays a dead Falkrin on its back.
  defp put_mode(spawn_def, mode) when is_integer(mode), do: Map.put(spawn_def, :mode, mode)
  defp put_mode(spawn_def, _mode), do: spawn_def

  # The unit is there for who has done that step of its quest (0-based), and stays for them after the hand-in
  # (`Zone.VisibilityGates.unit_index/1`).
  defp put_shown_after(spawn_def, quest_id, step) when is_integer(quest_id) and is_integer(step),
    do: Map.put(spawn_def, :shown_after, {quest_id, step})

  defp put_shown_after(spawn_def, _quest_id, _step), do: spawn_def

  defp put_switch(spawn_def, name) when is_binary(name) do
    case Map.fetch(@switches, name) do
      {:ok, switch} ->
        Map.put(spawn_def, :switch, switch)

      :error ->
        Logger.warning(
          "[Spawns] unknown switch #{inspect(name)} on Creature2 #{spawn_def.creature_id}"
        )

        spawn_def
    end
  end

  defp put_switch(spawn_def, _name), do: spawn_def
  # An entry may give the StandState (Stat 12) the unit is created in, as a captured spawn's
  # entity stats do: a corpse lying on the ground (StandState 9).
  @stat_stand_state 12
  defp stand_state(state) when is_integer(state), do: [%{stat_id: @stat_stand_state, value: state}]
  defp stand_state(_state), do: []

  # An entry may give the unit's health (stat 0) as the captures of its creature carry it: a
  # harvest node without one is drawn dead on the ground (a Wurm Tunnel's nodes, 24518 at 1540).
  defp health(health) when is_number(health) and health > 0, do: [%{stat_id: 0, value: health * 1.0}]
  defp health(_health), do: []

  # An entry may give other stats as a captured spawn does (`stat_overrides`): Sheathed (15) 1 is a weapon or tool on the
  # back in place of in the hand.
  defp stats(stats) when is_list(stats),
    do: Enum.map(stats, &%{stat_id: &1["stat_id"], value: &1["value"]})

  defp stats(_stats), do: []

  # An entry may name the Prerequisite (of quest conditions) with which the unit goes from a player's view
  # (`BezgelorWorld.Zone.VisibilityGates.checklist_index/1`): units of one creature that go one after another.
  defp put_gone_with(spawn_def, id) when is_integer(id) and id > 0,
    do: Map.put(spawn_def, :gone_with, id)

  defp put_gone_with(spawn_def, _id), do: spawn_def

  # An entry may stand on a world prop of the client's map (`active_prop_id`, the prop's id): the
  # client draws the unit in place of that prop (`BezgelorWorld.PropBindings`), so a prop the
  # capture has no unit for becomes a unit a player can select.
  defp put_active_prop(spawn_def, id) when is_integer(id) and id > 0,
    do: Map.put(spawn_def, :active_prop_id, id)

  defp put_active_prop(spawn_def, _id), do: spawn_def

  # The generator gives each entry the entity type its Creature2 CreationTypeEnum names, as
  # the captures carry it (a Simple quest object such as 5960's Skeech Burrow 26640 is not a
  # NonPlayer combatant); only the unit kinds the creature pipeline spawns, else NonPlayer.
  # An InstancePortal (14) is one other kind: the way into an instanced map, as the captured
  # object spawns of a portal carry it (a training room's entrance teleporter, `role` "entrance"). And a Platform (11):
  # the Utility Platforms (39989) inside the crashed ships of Western Grimvault, which the client lets a player fall
  # through when they are spawned as another type, and the power pipes of that type there.
  @instance_portal 14

  defp entity_type(type) do
    if type in ServerEntityCreate.unit_model_types() or
         type in [@instance_portal, ServerEntityCreate.platform_type()],
       do: type,
       else: 0
  end

  @moves_file "designed_spawn_moves.json"
  # A move names its captured spawn by creature and position, within this distance (metres).
  @move_near 0.05

  @doc """
  `defs` (a world's spawn definitions) with the designed moves of `world_id` applied
  (`designed_spawn_moves.json`): a captured unit no player can reach where the capture put it,
  because what it stood on is not in the world data, stands where the player can use it. The
  Ship Controls of "Last Resistance" (39962) stood 6 m above the dock, on a transport ship the
  world data lacks (bez-in1x). A move marked `"retire": true` takes the captured unit out of the
  world instead (a duplicate the capture holds twice, Camp Icefury's second ship controls). A move
  with a `"rotation"` also turns the unit (`[yaw, pitch, roll]`); without one the capture's stays. A
  `"stand_state"` is the pose it is created in (StandState 9: a corpse, lying), in place of the capture's.
  Missing file: no moves.
  """
  @spec apply_moves([map()], non_neg_integer(), %{non_neg_integer() => [map()]}) :: [map()]
  def apply_moves(defs, world_id, all \\ moves()) do
    case Map.get(all, world_id, []) do
      [] ->
        defs

      moves ->
        defs
        |> Enum.map(&move(&1, moves))
        |> Enum.reject(&(&1 == :retired))
    end
  end

  defp move(%{creature_id: id, position: [_, _, _] = position} = spawn_def, moves) do
    case Enum.find(moves, &(&1.creature_id == id and near?(&1.from, position))) do
      nil -> spawn_def
      %{retire: true} -> :retired
      m -> %{spawn_def | position: m.to} |> turn(m.rotation) |> pose(m.stand_state)
    end
  end

  defp move(spawn_def, _moves), do: spawn_def

  # A move may turn the unit too: the move's own rotation replaces the capture's.
  defp turn(spawn_def, nil), do: spawn_def
  defp turn(spawn_def, rotation), do: Map.put(spawn_def, :rotation, rotation)

  defp pose(spawn_def, nil), do: spawn_def

  defp pose(spawn_def, state) do
    others = Enum.reject(spawn_def[:stat_overrides] || [], &(&1.stat_id == @stat_stand_state))
    Map.put(spawn_def, :stat_overrides, others ++ stand_state(state))
  end

  defp near?(a, b) do
    d = a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) * (x - y) end) |> Enum.sum()
    :math.sqrt(d) <= @move_near
  end

  @doc "Every world's designed moves: `%{world_id => [%{creature_id, from, to}]}`."
  @spec moves() :: %{non_neg_integer() => [map()]}
  def moves do
    case :persistent_term.get({__MODULE__, :moves}, nil) do
      nil ->
        moves = load_moves()
        :persistent_term.put({__MODULE__, :moves}, moves)
        moves

      moves ->
        moves
    end
  end

  @doc false
  def parse_moves(%{"moves" => moves}) when is_list(moves) do
    moves
    |> Enum.map(fn m ->
      %{
        world_id: m["world_id"],
        creature_id: m["creature_id"],
        from: Enum.map(m["from"], &(&1 * 1.0)),
        to: Enum.map(m["to"] || m["from"], &(&1 * 1.0)),
        rotation: m["rotation"] && Enum.map(m["rotation"], &(&1 * 1.0)),
        stand_state: m["stand_state"],
        retire: m["retire"] == true
      }
    end)
    |> Enum.group_by(& &1.world_id)
  end

  def parse_moves(_), do: %{}

  defp load_moves do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @moves_file)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse_moves(json)
    else
      _ -> %{}
    end
  end

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      spawns =
        json
        |> parse()
        |> Map.merge(load_hand_written(@scenery_file), fn _world, a, b -> a ++ b end)
        |> Map.merge(load_hand_written(@wurm_tunnels_file), fn _world, a, b -> a ++ b end)
        |> Map.merge(load_hand_written(@relic_labs_file), fn _world, a, b -> a ++ b end)
        |> Map.merge(load_hand_written(@crashed_ships_file), fn _world, a, b -> a ++ b end)

      Logger.info("[Spawns] #{Enum.sum(for {_, l} <- spawns, do: length(l))} designed spawns")
      spawns
    else
      error ->
        Logger.warning("[Spawns] No designed spawns (#{path}): #{inspect(error)}")
        %{}
    end
  end

  # `designed_scenery.json`: units the client's world shows that neither the captures nor the
  # generator have, written by hand (the Dominion ships of Camp Icefury), in the generator's
  # entry shape. A separate file, so regenerating `designed_spawns.json` cannot drop them.
  # `wurm_tunnels.json`, `relic_labs.json` and `crashed_ships.json` are written by hand the same way. Missing file: none.
  defp load_hand_written(file) do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> file)

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      _ -> %{}
    end
  end
end
