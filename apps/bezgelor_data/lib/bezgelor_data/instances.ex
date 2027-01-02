defmodule BezgelorData.Instances do
  @moduledoc """
  The instance research data in one format, `bezgelor.instance.v2`
  (`priv/data/instances/*.json`, master plan F4b): dungeons, adventures,
  expeditions, raids and world bosses.

  A file holds one instance, or several under `instances` (the world bosses).
  Every instance has `slug`, `name`, `kind` (dungeon, adventure, expedition,
  raid, world_boss), `world_id`, `zone_ids`, `group_size`, `lockout`,
  `entrances` (`kind`: start, open_world_portal, exit_portal, and housing_portal,
  a housing plug's portal into the instance, which has no position: it stands on
  the plots that have the plug), `spawns` and `encounters`; every spawn, ability
  and location carries a `source` label (derived, reference or guess) and a `basis`. `script` blocks inside an
  encounter are the F3 encounter scripts (`BezgelorWorld.Script.EncounterSpec`).
  The format and its generators are described in docs/dungeons/README.md;
  `tools/research/instance_v2.py` converts the older shapes.

  Maps keep their JSON (string) keys. Loaded once into `:persistent_term` on
  first use; `reload/0` re-reads the files. Change files proposed with
  Holotable (`BezgelorData.Holotable`) are applied to what is read.
  """

  require Logger

  @key {__MODULE__, :data}
  @schema "bezgelor.instance.v2"
  @labels ~w(derived reference guess)

  @type instance :: %{String.t() => term()}

  # -- queries ----------------------------------------------------------------------

  @doc "Every instance (world bosses included)."
  @spec all() :: [instance()]
  def all, do: data().all

  @doc "Read the instance files into memory now (about 200 to 400 ms), not at the first zone that needs one."
  @spec warm() :: :ok
  def warm do
    data()
    :ok
  end

  @doc "An instance by slug, or nil."
  @spec get(String.t()) :: instance() | nil
  def get(slug), do: Map.get(data().by_slug, slug)

  @doc "The instance (not a world boss) on `world_id`, or nil."
  @spec for_world(non_neg_integer() | nil) :: instance() | nil
  def for_world(world_id), do: Map.get(data().by_world, world_id)

  @doc "World boss entries."
  @spec world_bosses() :: [instance()]
  def world_bosses, do: Enum.filter(all(), &(&1["kind"] == "world_boss"))

  @doc "The file each instance came from (diagnostics, script source names)."
  @spec source_file(String.t()) :: String.t() | nil
  def source_file(slug), do: Map.get(data().files, slug)

  @doc "The kind as an atom (`:dungeon`, `:adventure`, `:expedition`, `:raid`, `:world_boss`, `:micro`, `:tutorial`, `:pvp`)."
  @spec kind(instance() | nil) :: atom() | nil
  def kind(nil), do: nil
  def kind(%{"kind" => kind}) when kind in ~w(dungeon adventure expedition raid world_boss micro tutorial pvp),
    do: String.to_atom(kind)

  def kind(_), do: nil

  @doc "The lockout period: `:none`, `:daily` or `:weekly` (`:none` when not given)."
  @spec lockout_period(instance() | nil) :: :none | :daily | :weekly
  def lockout_period(instance) do
    case get_in(instance || %{}, ["lockout", "period"]) do
      "daily" -> :daily
      "weekly" -> :weekly
      _ -> :none
    end
  end

  @doc "Maximum players (`group_size.max`), or nil."
  @spec max_players(instance() | nil) :: pos_integer() | nil
  def max_players(instance) do
    case get_in(instance || %{}, ["group_size", "max"]) do
      n when is_integer(n) and n > 0 -> n
      _ -> nil
    end
  end

  @doc """
  Where players appear inside: the first `start` entrance as `%{position: {x,
  y, z}, yaw: radians, world_location_id, source}`, or nil.
  """
  @spec start(instance() | nil) :: map() | nil
  def start(instance), do: start(instance, nil)

  @doc """
  The start for players who came through the portal unit `portal_creature_id`:
  the `start` entrance whose `for_portal` names it (the Combat Training Room's
  Healing and Tanking teleporters lead to different rooms of one map), else the
  first `start`.
  """
  @spec start(instance() | nil, non_neg_integer() | nil) :: map() | nil
  def start(instance, portal_creature_id) do
    starts = entrances(instance, "start")

    entrance =
      Enum.find(starts, fn e -> portal_creature_id != nil and e["for_portal"] == portal_creature_id end) ||
        List.first(starts)

    location(entrance)
  end

  @doc """
  The start of one team of a PvP map (`team` 0 Red, 1 Blue: an entrance's
  `team`, as NexusForever's `map_entrance` rows); the first start when the
  instance has none for the team, or `team` is nil.
  """
  @spec team_start(instance() | nil, non_neg_integer() | nil) :: map() | nil
  def team_start(instance, nil), do: start(instance)

  def team_start(instance, team) do
    starts = entrances(instance, "start")
    (Enum.find(starts, &(&1["team"] == team)) || List.first(starts)) |> location()
  end

  @doc "The open-world portal leading in (its world and position), or nil."
  @spec open_world_entrance(instance() | nil) :: map() | nil
  def open_world_entrance(instance) do
    case instance |> entrances("open_world_portal") |> Enum.find(&is_list(&1["position"])) do
      nil -> nil
      e -> e |> location() |> Map.put(:world_id, e["world_id"])
    end
  end

  @doc """
  Every open-world portal leading in that has a position (its world and position), in the
  document's order. An instance may have one per faction, on each faction's continent, or both on
  one world, each naming its faction (`faction`, the entry's `faction_id` here; nil for either).
  """
  @spec open_world_entrances(instance() | nil) :: [map()]
  def open_world_entrances(instance) do
    for e <- entrances(instance, "open_world_portal"), is_list(e["position"]) do
      e |> location() |> Map.put(:world_id, e["world_id"]) |> Map.put(:faction_id, e["faction"])
    end
  end

  defp entrances(nil, _kind), do: []
  defp entrances(instance, kind), do: Enum.filter(instance["entrances"] || [], &(&1["kind"] == kind))

  defp location(nil), do: nil

  defp location(%{"position" => [x, y, z]} = e) do
    %{
      position: {x / 1, y / 1, z / 1},
      yaw: (e["yaw"] || 0) * :math.pi() / 180,
      world_location_id: e["world_location_id"],
      source: e["provenance"],
      # (a start on a platform's deck, its Creature2 id: wherever that platform has flown, the same place on it)
      on_platform: e["on_platform"]
    }
  end

  defp location(_), do: nil

  @doc """
  Portal units named by the instance data, by Creature2 id:
  `%{slug, world_id, direction: :enter | :exit, instance_portal_id}`, and for a
  portal walked into, the optional `trigger_radius` (metres round the unit's
  centre) and `triggers` (`[%{position: {x, y, z}, radius}]`: further places
  that use the portal, where players stand to walk into it;
  `BezgelorWorld.Zone.PortalPads`).
  """
  @spec portals() :: %{non_neg_integer() => map()}
  def portals, do: data().portals

  @doc """
  Spawns of an instance at a difficulty (`:normal` or `:veteran`):
  `%{id, creature_id, position: {x, y, z}, yaw: radians, role, encounter}`.
  Veteran uses the veteran Creature2 row where the data has one; a spawn whose
  `"normal"` is null stands only in the veteran document.
  """
  @spec spawns(instance() | nil, :normal | :veteran) :: [map()]
  def spawns(nil, _difficulty), do: []

  def spawns(instance, difficulty) do
    for %{"position" => [x, y, z]} = s <- instance["spawns"] || [],
        creature_id = creature(s["creature_id"], difficulty),
        is_integer(creature_id) do
      %{
        id: s["id"],
        creature_id: creature_id,
        position: {x / 1, y / 1, z / 1},
        yaw: (s["yaw"] || 0) * :math.pi() / 180,
        # (a unit placed tipped over, degrees in the file: a journal lying flat on a desk)
        pitch: (s["pitch"] || 0) * :math.pi() / 180,
        roll: (s["roll"] || 0) * :math.pi() / 180,
        role: s["role"],
        encounter: s["encounter"],
        phase: s["phase"] || 0,
        entity_type: s["entity_type"] || default_entity_type(creature_id),
        display_info: s["display_info"],
        outfit_info: s["outfit_info"],
        faction1: s["faction1"],
        faction2: s["faction2"],
        level: s["level"],
        # A unit drawn in place of a world prop of the map (ServerEntityCreate's ActivePropId),
        # and a door that stands open from the start.
        active_prop_id: s["active_prop_id"],
        open: s["open"] == true,
        # (the StandState the unit is created in: an animated prop's look, 3 State0, 4 State1, 5 State2)
        stand_state: s["stand_state"],
        # (how long after its death it is back, in ms; without it a killed unit stays dead: `Zone.InstanceHooks`)
        comes_back_ms: s["comes_back_ms"],
        # (the unit's entry of a checklist objective, ServerEntityCreate's QuestChecklistIdx: 0 to 31; the client draws
        # the unit by whether the objective's bitmask holds that bit, Infestation's vents open or closed)
        quest_checklist_idx: s["quest_checklist_idx"],
        # (the way the unit walks, at its model's pace: points [x, y, z], and whether it goes round or back and forth)
        patrol: s["patrol"],
        patrol_mode: if(s["patrol_mode"] == "back_and_forth", do: :back_and_forth, else: :cyclic),
        # (sent at its own height: a console on a wall, which the client would otherwise set on the floor)
        keep_height: s["keep_height"] == true,
        # (a Platform unit, entity type 11, that a script moves with the players who stand on it)
        carries: s["carries"] == true,
        # (`false`: its end gives no experience, a rock blown out of a garden)
        experience: s["experience"] != false,
        # (drawn larger or smaller: ServerEntityCreate's SetScale on top of the Creature2 modelScale; a unit set in a map
        # prop drawn at a scale of its own, Kel Voreth's forges in their frames)
        scale: s["scale"],
        # (the creature this one stands in for, at the same difficulty: it leaves when this spawn's phase brings this one in)
        replaces: creature(s["replaces"], difficulty),
        # (a staged fight the instance places: such spawns square off and trade blows while idle,
        # `Zone.Sparring`, whatever their factions)
        spar: s["spar"] == true,
        # (a Platform unit players stand on, `BezgelorWorld.Zone.Platforms`: `%{"parked" => true}` stays where it
        # is spawned, until a script sends it off along its `spline` (`mode`, `speed`; `Zone.Platforms.launch/3`);
        # `fall_grace_ms`, how long after a player steps off it no fall counts, `Zone.FallDamage`)
        platform: s["platform"]
      }
    end
  end

  @doc """
  The spawns of one public event phase (expeditions: the rooms an event
  spawns as it goes; see `tools/research/expedition_phases.py`). Phase 0
  stands from the start and is part of `spawns/2` as well.
  """
  @spec phase_spawns(instance() | nil, :normal | :veteran, non_neg_integer()) :: [map()]
  def phase_spawns(instance, difficulty, phase),
    do: Enum.filter(spawns(instance, difficulty), &(&1.phase == phase))

  @doc "The spawns of one event of an adventure (its `adventure` block), of every variant and step; none for another event."
  @spec event_spawns(instance() | nil, non_neg_integer()) :: [map()]
  def event_spawns(instance, event_id) do
    variants =
      get_in(instance || %{}, ["adventure", "events", to_string(event_id), "variants"]) || []

    phases = for v <- variants, {_step, phase} <- v["phases"] || %{}, uniq: true, do: phase
    if phases == [], do: [], else: Enum.filter(spawns(instance, :normal), &(&1.phase in phases))
  end

  @doc "The phases an instance's spawns are in, ascending."
  @spec phases(instance() | nil) :: [non_neg_integer()]
  def phases(instance), do: instance |> spawns(:normal) |> Enum.map(& &1.phase) |> Enum.uniq() |> Enum.sort()

  @doc """
  Whether the instance's creatures come from the world's spawn capture
  (`creature_spawns.json`) rather than its `spawns` list.
  """
  @spec world_spawns?(instance() | nil) :: boolean()
  def world_spawns?(instance), do: (instance || %{})["spawn_source"] == "world_spawns"

  @doc """
  The encounters' boss Creature2 ids (both difficulties) to their encounter id:
  killing one defeats the encounter (lockouts, saved progress). An encounter of
  several units (a raid council, the Phagetech Prototypes) may name them in
  `defeated_by` (Creature2 ids; its script kills them together at the end).
  """
  @spec encounter_creatures(instance() | nil) :: %{non_neg_integer() => String.t()}
  def encounter_creatures(nil), do: %{}

  def encounter_creatures(instance) do
    for e <- instance["encounters"] || [],
        id = e["id"] || e["name"],
        creature_id <- creature_ids(e["creature_id"]) ++ Enum.filter(List.wrap(e["defeated_by"]), &is_integer/1),
        into: %{},
        do: {creature_id, id}
  end

  @doc """
  Every creature an expedition's waves send at the players, normal and veteran rows both: the `creatures` of the
  `shiphand` block's `waves`, and those of its `holdouts` (each wave of `waves`, or of every one of the `variants`).
  Not the friend an `escort` walks, nor the eggs of `death_spawns`: they are in the same block and nobody's foes.
  """
  @spec wave_attackers() :: MapSet.t(pos_integer())
  def wave_attackers do
    for %{"shiphand" => shiphand} <- all(),
        creature <- pack_creatures(shiphand["waves"]) ++ holdout_creatures(shiphand["holdouts"]),
        id <- creature_ids(creature),
        into: MapSet.new(),
        do: id
  end

  defp pack_creatures(waves), do: Enum.flat_map(waves || [], &(&1["creatures"] || []))

  defp holdout_creatures(holdouts) do
    for h <- holdouts || [],
        waves <- h["variants"] || [h["waves"] || []],
        wave <- waves,
        %{"creature" => creature} <- wave,
        do: creature
  end

  # A spawn that names no entity type of its own is a CollectableUnit (EntityType 8) when its
  # Creature2 is one (CreationTypeEnum 8), and otherwise left to the zone (NonPlayer). The
  # client gives such a creature the Collect activation (WildStar64.exe 0x140479560: Creature2
  # CreationTypeEnum 8 sets entry 26 "Collect" of the activation table at 0x140c48150), and that
  # activation's handler (0x14039d640 -> 0x14039d0f0) goes ahead only when 0x1403a6440 accepts the
  # unit: loot pending on it, or an entity type of 1 or 8. Sent as NonPlayer, the Cargo Crates of
  # They Came from Fragment Zero! (67965, objective 4431) offered the cursor and did nothing.
  # Only this kind: the other creation types (Simple objects, vehicles) work as the zone spawns them.
  @collectable_unit 8

  defp default_entity_type(creature_id) do
    case BezgelorData.Store.get(:creatures, creature_id) do
      {:ok, %{creation_type: @collectable_unit}} -> @collectable_unit
      _ -> nil
    end
  rescue
    # (the data store is not loaded: the instance documents read on their own)
    ArgumentError -> nil
  end

  @doc """
  The normal Creature2 rows a veteran row stands for: the instance documents pair them as
  `%{"normal" => n, "veteran" => v}` (under `creature_id`, `creature`, `creatures` or `spawn`).
  `[]` for a row that is no veteran twin. A kill objective names the normal rows (TargetGroups
  such as Fragment Zero's 12254 list no veteran Skeech), so the kill of a veteran twin counts as
  its normal row's (`BezgelorWorld.Zone.PublicEvents.creature_killed/4`).
  """
  @spec normal_rows(non_neg_integer()) :: [non_neg_integer()]
  def normal_rows(creature_id), do: Map.get(data().normal_rows, creature_id, [])

  @twin_keys ~w(creature_id creature creatures spawn)

  defp twin_index(all) do
    all
    |> Enum.flat_map(&twins(&1, nil))
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp twins(%{} = map, parent) do
    own =
      case map do
        %{"normal" => n, "veteran" => v} when parent in @twin_keys and is_integer(n) and is_integer(v) and n != v -> [{v, n}]
        _ -> []
      end

    own ++ Enum.flat_map(map, fn {k, v} -> twins(v, k) end)
  end

  defp twins(list, parent) when is_list(list), do: Enum.flat_map(list, &twins(&1, parent))
  defp twins(_, _), do: []

  defp creature(%{} = ids, :veteran), do: ids["veteran"] || ids["normal"]
  # `"normal": null` names a veteran-only spawn: the client has no normal row (Fragment Zero's X-825 Exploder)
  defp creature(%{"normal" => nil}, _), do: nil
  defp creature(%{} = ids, _), do: ids["normal"] || ids["veteran"]
  defp creature(id, _) when is_integer(id), do: id
  defp creature(_, _), do: nil

  defp creature_ids(%{} = ids), do: ids |> Map.take(["normal", "veteran"]) |> Map.values() |> Enum.filter(&is_integer/1)
  defp creature_ids(id) when is_integer(id), do: [id]
  defp creature_ids(_), do: []

  # -- validation -------------------------------------------------------------------

  @doc """
  Problems with an instance's data: missing required keys, and spawns,
  abilities, entrances or encounters without a derived/reference/guess label.
  `[]` when it is valid.
  """
  @spec validate(instance()) :: [String.t()]
  def validate(instance) do
    slug = instance["slug"] || "?"

    required =
      for key <- ~w(schema slug name kind world_id entrances spawns encounters),
          not Map.has_key?(instance, key),
          do: "#{slug}: missing #{key}"

    schema = if instance["schema"] == @schema, do: [], else: ["#{slug}: schema is not #{@schema}"]

    labels =
      Enum.flat_map(instance["spawns"] || [], &label_error(slug, "spawn #{&1["id"]}", &1)) ++
        Enum.flat_map(instance["entrances"] || [], &label_error(slug, "entrance #{&1["label"]}", &1)) ++
        Enum.flat_map(instance["encounters"] || [], fn e ->
          Enum.flat_map(e["abilities"] || [], &label_error(slug, "#{e["id"]} ability #{&1["name"]}", &1))
        end)

    required ++ schema ++ labels
  end

  defp label_error(_slug, _what, %{"provenance" => source}) when source in @labels, do: []
  defp label_error(slug, what, _), do: ["#{slug}: #{what} has no derived/reference/guess source"]

  # -- loading ----------------------------------------------------------------------

  @doc "Re-read the files."
  @spec reload() :: :ok
  def reload do
    :persistent_term.put(@key, load())
    :ok
  end

  @doc """
  An instance as its file has it, without the Holotable change files applied
  (what those files are checked against), or nil.
  """
  @spec source(String.t()) :: instance() | nil
  def source(slug) do
    Path.wildcard(Path.join(dir(), "*.json"))
    |> Enum.flat_map(&read/1)
    |> Enum.find(&(&1["slug"] == slug))
  end

  defp data do
    case :persistent_term.get(@key, nil) do
      nil ->
        data = load()
        :persistent_term.put(@key, data)
        data

      data ->
        data
    end
  end

  defp dir, do: Application.app_dir(:bezgelor_data, "priv/data/instances")

  defp load do
    entries =
      for path <- Path.wildcard(Path.join(dir(), "*.json")) |> Enum.sort(),
          instance <- read(path),
          do: {Path.basename(path), instance}

    # Merged Holotable change files (priv/data/instances/holotable) apply on top.
    entries = Enum.map(entries, fn {file, i} -> {file, BezgelorData.Holotable.apply_files(i)} end)
    all = Enum.map(entries, &elem(&1, 1))

    %{
      all: all,
      by_slug: Map.new(all, &{&1["slug"], &1}),
      by_world:
        all
        |> Enum.reject(&(&1["kind"] == "world_boss"))
        |> Enum.reverse()
        |> Map.new(&{&1["world_id"], &1}),
      files: Map.new(entries, fn {file, i} -> {i["slug"], file} end),
      portals: portal_index(all),
      normal_rows: twin_index(all)
    }
  end

  defp read(path) do
    with {:ok, body} <- File.read(path),
         {:ok, %{} = doc} <- Jason.decode(body) do
      case doc do
        %{"instances" => list} when is_list(list) -> list
        %{"schema" => @schema} -> [doc]
        _ -> warn(path, "not #{@schema}")
      end
    else
      error -> warn(path, inspect(error))
    end
  end

  defp warn(path, why) do
    Logger.warning("[Instances] #{Path.basename(path)} not loaded: #{why}")
    []
  end

  defp portal_index(all) do
    for i <- all,
        e <- i["entrances"] || [],
        is_integer(e["creature_id"]),
        e["kind"] in ["open_world_portal", "exit_portal", "housing_portal"],
        into: %{} do
      {e["creature_id"],
       %{
         slug: i["slug"],
         world_id: i["world_id"],
         direction: if(e["kind"] == "exit_portal", do: :exit, else: :enter),
         instance_portal_id: e["instance_portal_id"],
         # `"dialog": false`: the portal takes the player in without the game
         # mode dialog (the Combat Training Room has no difficulties).
         dialog: e["dialog"] != false
       }
       |> with_trigger_radius(e["trigger_radius"])
       |> with_triggers(e["triggers"])}
    end
  end

  defp with_trigger_radius(portal, r) when is_number(r) and r > 0,
    do: Map.put(portal, :trigger_radius, r / 1)

  defp with_trigger_radius(portal, _), do: portal

  defp with_triggers(portal, list) when is_list(list) do
    triggers =
      for %{"position" => [x, y, z], "radius" => r} <- list,
          is_number(r) and r > 0,
          do: %{position: {x / 1, y / 1, z / 1}, radius: r / 1}

    if triggers == [], do: portal, else: Map.put(portal, :triggers, triggers)
  end

  defp with_triggers(portal, _), do: portal
end
