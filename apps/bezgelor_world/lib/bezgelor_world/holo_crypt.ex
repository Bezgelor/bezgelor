defmodule BezgelorWorld.HoloCrypt do
  @moduledoc """
  Where "Wake at Holo-Crypt" takes a dead player, and the first place `/c stuck`
  tries in the open world. Pure functions over the static data.

  ## What retail had

  Holo-Crypts were Eldan resurrection structures in the camps and towns of each
  zone and at checkpoints inside instances; the server picked the nearest one
  the player could use (patch notes: "Exile Players who die near Darkbite in
  the Verdant Vale will now wake at the Holocrypt in Camp Virdian", 2014-07-31;
  Datascape "players ... will now be able to unlock new holocrypts after
  defeating certain mini-bosses", 2014-07-01; Skullcano "Upon entering
  Mordechai's terraformer room, players now unlock a holocrypt just outside").
  Which one a player woke at was the server's: the client tables have no
  graveyard table. The structures themselves are props of the client's maps, one
  model everywhere, and recordings show players waking beside it.

  ## What is used here (nearest first)

  **Open world** (`open_world/1`), the nearest Holo-Crypt the player's side may use:

    1. the structures of the client's maps (`apps/bezgelor_data/priv/data/holo_crypts.json`,
       made by `tools/holo_crypts/generate.py`), each with the spot beside it where
       the player wakes and, where it has one, its side (derived or a guess);
    2. the Holo-Crypt units of the world's spawns (Creature2 rows named
       "Holo-Crypt", from NexusForever's retail capture; two of the
       Dominion's stand in Wilderrun): reference.

  Only where the player's region has none for them, the Transmat Terminals their
  faction may use stand in (guess, `docs/design/designed-values.md` "Death"): Illium
  has no Holo-Crypt in the client's map.

  The search is first made within the player's region, the top zone over the
  WorldZone they are in (`BezgelorData.ZoneMap` places the player; each candidate has
  the WorldZone of its spawn or terminal, or the map's zone at its place when it has
  none). Only when the region holds no candidate, or the player's zone is unknown, is
  the nearest Holo-Crypt of the whole world taken, zoned or not, and a terminal only when
  the world has no Holo-Crypt for them. A world holds several regions with their own places: Galeras and Algoroc are
  both in world 51 (#1770). Within a region the smaller zones do not
  count (our choice): the button of the death window says "nearest".

  **Instance** (`instance/2`), the nearest of the checkpoints the group has
  reached:

    1. the instance's start;
    2. the Holo-Crypts its public event objectives name ("Enable the Invoker's
       Holocrypt", Stormtalon's Lair objective 4867 at WorldLocation2 20740),
       once the objective succeeded: derived;
    3. the place of each boss the group has defeated (the objective of an
       encounter in the instance data succeeded, `checkpoints/1`): designed,
       after the patch notes above. In a dungeon also after its event is over
       (`Zone.DeathHooks`); an adventure's events are its chapters, and only the
       running one's count.

  An instance whose data places its Holo-Crypts (`routes.holocrypts`, Protogames
  Academy) uses those alone: the player wakes in front of the nearest
  (`docs/design/designed-values.md`). A station with an `after` objective counts once that
  objective has succeeded, and one with `until` until that one has (Evil from the Ether: the part of the
  ship the group has reached and can still walk to), or the first of several (an objective is no longer
  known once its event is gone, so the Bay of Betrayal names one of the main event beside it).

  Returns `{:ok, location, label}` with a teleport location, or nil.
  """

  alias BezgelorData.Instances, as: InstanceData
  alias BezgelorData.Store
  alias BezgelorData.ZoneMap
  alias BezgelorWorld.BindPoint

  require Logger

  # Creature2 rows whose name is "Holo-Crypt" or "Holocrypt" (the client's
  # Creature2 and LocalizedText tables), excluding the loot chests named
  # "Holo-Crypt Full of ...".
  @holo_crypt_creatures [
    32_097,
    32_450,
    32_496,
    33_306,
    36_495,
    38_605,
    38_613,
    38_614,
    47_640,
    47_882,
    47_883,
    48_746,
    50_009,
    54_994,
    58_374,
    69_024,
    71_140,
    72_366,
    73_134
  ]

  # The side whose Holo-Crypt the unit is, as its Creature2 row says ("Holocrypt - Wilderrun - Tract 1 - Dominion
  # Holocrypt"); the others are anybody's.
  @unit_sides %{
    38_605 => :dominion,
    38_613 => :dominion,
    38_614 => :dominion,
    47_640 => :dominion,
    47_882 => :dominion,
    47_883 => :exile
  }

  # Instance objective texts that name a Holo-Crypt.
  @named ~r/holo-?crypt/i

  # Instances whose rooms are islands: a player who woke in a finished room would be cut off from the group, so the dead
  # wake at the start (the Ultimate Protogames).
  @islands [2980]

  # Boss objectives whose place (the client's marker) is not on the floor: the floor's height there, read from the
  # client's map with `tools/placement_check`. Blade-Wind, Selene, Breeze-Binder, the Skywing Stormmother.
  @floors %{312 => -10.6, 492 => -785.8, 556 => -31.1, 800 => -883.7}

  # The place of "Bigtime" Zorgg is inside a landing pad.
  @blocked [1377]

  @doc "Creature2 ids of the Holo-Crypt units."
  def creature_ids, do: @holo_crypt_creatures

  @doc """
  The nearest open-world Holo-Crypt, in the player's region first (see the
  moduledoc). `ctx`: `world_id`, `position`, `faction_id`; tests may pass `crypts`,
  `terminals` and `player_zone` (nil when the zone is unknown; otherwise the zone
  is read from the map files, `BezgelorData.ZoneMap`).
  """
  @spec open_world(map()) :: {:ok, map(), String.t()} | nil
  def open_world(ctx) do
    crypts =
      for c <- Map.get_lazy(ctx, :crypts, fn -> world_crypts(ctx.world_id) end),
          c[:side] in [nil, side(ctx[:faction_id])] do
        zone = candidate_zone(ctx.world_id, c.position, c[:zone_id])
        wake = location(ctx.world_id, c[:wake] || c.position, c[:yaw] || 0.0)
        # (the zone goes with it, as a terminal's does: else the player kept the one they died in)
        {c.position, if(zone, do: Map.put(wake, :zone_id, zone), else: wake), "the Holo-Crypt", zone}
      end

    # (the terminals are asked for only where the region, or the world, has no Holo-Crypt for the player)
    zone = player_zone(ctx)

    nearest_in_region(crypts, zone, ctx.position) ||
      nearest_in_region(terminals(ctx), zone, ctx.position) ||
      nearest(crypts, ctx.position) ||
      nearest(terminals(ctx), ctx.position)
  end

  defp side(166), do: :dominion
  defp side(167), do: :exile
  defp side(_faction_id), do: nil

  defp terminals(ctx) do
    Map.get_lazy(ctx, :terminals, fn -> Map.values(BindPoint.all()) end)
    |> Enum.filter(&(&1.world_id == ctx.world_id and BindPoint.faction_allowed?(&1, ctx[:faction_id])))
    |> Enum.map(fn t ->
      zone = candidate_zone(t.world_id, t.position, t[:zone_id])
      label = "the Holo-Crypt at #{t.name || "a Transmat Terminal"}"
      {t.position, BindPoint.arrival(t), label, zone}
    end)
  end

  @doc """
  The nearest Holo-Crypt of an instance the group has reached. `ctx`:
  `world_id`, `position`; `succeeded?` is a function telling whether a public
  event objective succeeded. Tests may pass `instance` (the instance document).
  """
  @spec instance(map(), (non_neg_integer() -> boolean())) :: {:ok, map(), String.t()} | nil
  def instance(ctx, succeeded?) do
    doc = Map.get_lazy(ctx, :instance, fn -> InstanceData.for_world(ctx.world_id) end)

    start =
      case InstanceData.start(doc) do
        %{position: position, yaw: yaw} -> [{position, location(ctx.world_id, position, yaw), "the start of this place"}]
        _ -> []
      end

    checkpoints =
      for {id, position} <- checkpoints(doc),
          succeeded?.(id),
          do: {position, location(ctx.world_id, position, 0.0), "a Holo-Crypt of this place"}

    stations(doc, ctx, succeeded?) ||
      nearest(start ++ checkpoints ++ tutorial_arrivals(doc, ctx), ctx.position)
  end

  # The Holo-Crypts the instance's data places (`routes.holocrypts`): the nearest, `wake_m` in front
  # of it and facing away from it (the model's forward is -Z).
  defp stations(
         %{"routes" => %{"holocrypts" => %{"stations" => [_ | _] = stations} = crypts}},
         ctx,
         succeeded?
       ) do
    ahead = (crypts["wake_m"] || 0) / 1

    candidates =
      for %{"position" => [x, y, z]} = s <- stations,
          s["after"] == nil or succeeded?.(s["after"]),
          not Enum.any?(List.wrap(s["until"]), succeeded?) do
        yaw = (s["yaw"] || 0) / 1
        at = {Float.round(x - :math.sin(yaw) * ahead, 2), y / 1, Float.round(z - :math.cos(yaw) * ahead, 2)}
        {{x / 1, y / 1, z / 1}, location(ctx.world_id, at, yaw), "the Holo-Crypt of this place"}
      end

    nearest(candidates, ctx.position)
  end

  defp stations(_doc, _ctx, _succeeded?), do: nil

  @doc """
  The arrival places of a tutorial instance's stages (the `tutorial.locations`
  of its instance data) the player's faction uses: a location a faction's side
  names (`combat_location: "combat_exile"`) belongs to that faction only. A
  player who dies in a later stage of the New Player Experience wakes at that
  stage's arrival, not back at the cryo start (the stages are separate places
  of one map, so the nearest arrival is the stage's own).
  """
  @spec tutorial_arrivals(map() | nil, map()) :: [{tuple(), map(), String.t()}]
  def tutorial_arrivals(%{"tutorial" => %{"locations" => %{} = locations} = t}, ctx) do
    own = BezgelorWorld.Tutorial.faction_key(ctx[:faction_id])
    named = Map.new(t["factions"] || %{}, fn {key, side} -> {key, side_locations(side)} end)
    mine = Map.get(named, own, MapSet.new())

    others =
      named |> Map.delete(own) |> Map.values() |> Enum.reduce(MapSet.new(), &MapSet.union/2)

    for {key, %{"position" => [x, y, z]} = l} <- locations,
        l["world_id"] in [nil, ctx.world_id],
        MapSet.member?(mine, key) or not MapSet.member?(others, key) do
      position = {x / 1, y / 1, z / 1}
      yaw = (l["yaw"] || 0) * :math.pi() / 180
      arrival = Map.put(location(ctx.world_id, position, yaw), :zone_id, l["zone_id"] || 0)
      {position, arrival, "the start of #{l["label"] || key}"}
    end
  end

  def tutorial_arrivals(_doc, _ctx), do: []

  # The location keys a faction's side of the tutorial names (its string values).
  defp side_locations(side) when is_map(side),
    do: for({_, v} <- side, is_binary(v), into: MapSet.new(), do: v)

  defp side_locations(_), do: MapSet.new()

  @doc """
  The Holo-Crypt checkpoints of an instance document, `[{objective_id, position}]`: the objectives that name a
  Holo-Crypt and those of its bosses (`encounters[].objective_id`) the data gives a place.
  """
  @spec checkpoints(map() | nil) :: [{non_neg_integer(), {float(), float(), float()}}]
  def checkpoints(%{"world_id" => world_id}) when world_id in @islands, do: []

  def checkpoints(doc) do
    doc = doc || %{}
    bosses = MapSet.new(doc["encounters"] || [], & &1["objective_id"])

    for %{"objective_id" => id, "position" => [x, y, z]} = o <- doc["objectives"] || [],
        is_integer(id) and id not in @blocked,
        MapSet.member?(bosses, id) or Regex.match?(@named, o["text"] || client_text(id)),
        do: {id, {x / 1, Map.get(@floors, id, y / 1), z / 1}}
  end

  # The objective's English text from the client's tables: the instance data names an objective by its id alone, since
  # it holds none of the client's texts (GitHub #3124: without this no objective was a checkpoint). "" without them.
  defp client_text(id) when is_integer(id) do
    with {:ok, %{localizedTextId: text_id}} <- Store.get_public_event_objective(id),
         {:ok, text} when is_binary(text) <- BezgelorData.get_text(text_id) do
      text
    else
      _ -> ""
    end
  end

  defp client_text(_id), do: ""

  # -- helpers ---------------------------------------------------------------------

  @doc "Read every world's Holo-Crypts now (at boot), so that no revive has to."
  def warm do
    all()
    :ok
  end

  defp world_crypts(world_id) do
    Map.get(all(), world_id, [])
  rescue
    _ -> []
  end

  # `%{world_id => [crypt]}` of every world: the client maps' structures and the spawned units, read
  # once: both are static data, and a world's whole spawn term is copied to whoever reads it.
  defp all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        ids = MapSet.new(@holo_crypt_creatures)
        zones = BezgelorData.Store.get_all_spawn_zones()
        units = Map.new(zones, &{&1.world_id, crypts_of(&1.creature_spawns, ids)})
        found = Map.merge(map_crypts(), units, fn _world, structures, units -> structures ++ units end)
        # Static data not loaded yet: don't cache.
        if zones != [], do: :persistent_term.put({__MODULE__, :all}, found)
        found

      found ->
        found
    end
  end

  @doc "The Holo-Crypts of the client's maps (`holo_crypts.json`): `%{world_id => [crypt]}`."
  @spec map_crypts() :: %{non_neg_integer() => [map()]}
  def map_crypts do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/holo_crypts.json")

    with {:ok, body} <- File.read(path),
         {:ok, %{"crypts" => rows}} <- Jason.decode(body) do
      rows |> Enum.map(&map_crypt/1) |> Enum.group_by(& &1.world_id)
    else
      error ->
        Logger.warning("[HoloCrypt] No Holo-Crypts of the maps (#{path}): #{inspect(error)}")
        %{}
    end
  end

  defp map_crypt(%{"world_id" => world_id, "wake" => %{"position" => wake, "yaw" => yaw}} = row) do
    position = to_tuple(row["position"])

    %{
      prop: row["prop"],
      world_id: world_id,
      position: position,
      wake: to_tuple(wake),
      yaw: yaw / 1,
      side: %{"dominion" => :dominion, "exile" => :exile}[row["side"]],
      zone_id: candidate_zone(world_id, position, nil)
    }
  end

  defp crypts_of(spawns, ids) do
    for s <- spawns, MapSet.member?(ids, s.creature_id) do
      {x, y, z} = to_tuple(s.position)
      %{position: {x, y, z}, yaw: yaw_of(s), zone_id: Map.get(s, :area_id), side: @unit_sides[s.creature_id]}
    end
  end

  defp yaw_of(%{rotation: [yaw | _]}) when is_number(yaw), do: yaw / 1
  defp yaw_of(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw_of(_), do: 0.0

  defp to_tuple([x, y, z]), do: {x / 1, y / 1, z / 1}
  defp to_tuple({x, y, z}), do: {x / 1, y / 1, z / 1}

  defp location(world_id, position, yaw),
    do: %{world_id: world_id, position: position, rotation: {yaw / 1, 0.0, 0.0}}

  # Candidates: `{position, location, label}`, or `{position, location, label, zone_id}` for
  # open-world ones.
  defp nearest([], _position), do: nil

  defp nearest(candidates, position) do
    candidate = Enum.min_by(candidates, &distance(elem(&1, 0), position))
    {:ok, elem(candidate, 1), elem(candidate, 2)}
  end

  # A candidate's WorldZone: its spawn's or bind point's (`zone`), else the map's at its place.
  # Nil when neither knows it; such a candidate is still in the world-nearest fallback.
  defp candidate_zone(_world_id, _position, zone) when is_integer(zone) and zone > 0, do: zone

  defp candidate_zone(world_id, position, _zone) do
    case ZoneMap.zone_at(world_id, position) do
      {:ok, zone} ->
        zone

      _ ->
        key = {__MODULE__, :no_zone_logged, world_id}

        unless :persistent_term.get(key, false) do
          :persistent_term.put(key, true)
          Logger.debug(
            "[HoloCrypt] a candidate in world #{world_id} has no WorldZone; " <>
              "it is taken in the world-nearest fallback only"
          )
        end

        nil
    end
  end

  # The WorldZone the player stands in: `ctx.player_zone` when given (nil = unknown), else the map's.
  defp player_zone(ctx) do
    Map.get_lazy(ctx, :player_zone, fn ->
      case ZoneMap.zone_at(ctx.world_id, ctx.position) do
        {:ok, zone} -> zone
        _ -> nil
      end
    end)
  end

  # The nearest candidate of the player's region (`region/1`): nil when it holds none, or the player's zone is
  # unknown.
  defp nearest_in_region(_candidates, nil, _position), do: nil

  defp nearest_in_region(candidates, zone, position) do
    region = region(zone)

    for(candidate <- candidates, elem(candidate, 3) != nil, region(elem(candidate, 3)) == region, do: candidate)
    |> nearest(position)
  end

  # The top zone over a WorldZone (Celestion over The Verdant Vale), itself where it has no parent.
  defp region(zone), do: List.last(zone_chain(zone))

  # The WorldZone and its parents, nearest first (`zones.parent_zone_id`); [] for no zone.
  defp zone_chain(zone), do: zone_chain(zone, [], 0)

  defp zone_chain(zone, acc, depth) when is_integer(zone) and zone > 0 and depth < 12 do
    case Store.get(:zones, zone) do
      {:ok, row} -> zone_chain(Map.get(row, :parent_zone_id), [zone | acc], depth + 1)
      :error -> Enum.reverse([zone | acc])
    end
  end

  defp zone_chain(_zone, acc, _depth), do: Enum.reverse(acc)

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
