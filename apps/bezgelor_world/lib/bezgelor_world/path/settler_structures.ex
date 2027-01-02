defmodule BezgelorWorld.Path.SettlerStructures do
  @moduledoc """
  What a Settler improvement puts up beside its depot while it stands: the buff station, the bank
  box, the mortar team. The client has no table of them: the server spawns them.

  **Derived** (docs/design/designed-values.md, "Paths"): the structure of a tier is the creature
  whose activation spell is the tier's display spell (PathSettlerImprovement.spell4IdDisplay) and
  whose description starts "Settler Template - Improvement", "Settler Template Improvement" or
  "Settler Improvement" ("Settler Template - Improvement - Activate - Max Health - Tier1": 25864,
  the Basic Max Health Station of the Maximum Health Booster). When several are, the one whose
  description names the tier ("Tier2" for the second), then the builder's faction ("Exile",
  "Dominion" or "Dom"), then the lowest id.

  Where the client names none (a display spell with no effect, or a structure of several units),
  `priv/data/settler_structures.json` does, each entry with its basis and provenance: by display
  spell the bank box (40755) and the mailbox (40752) of every hub, and the Grimvault's Bomber Probe
  Dispenser (48041) and Pell (53503), whose own spell gives a bar with the display spell on it; by
  group the Exile Mortar Strike Team, the Militia Outpost, the Aurin War Council. A group's
  entry goes first, then the rule above, then the spell's.

  **Reference**: the vendors, banks, mailboxes, taxis and guards of the other tiers the client names
  nothing for (their display spells, "Merchant - Settler Improvemnt - JGP - Tier 1" 40746 and its kin,
  have no effects) are where Jabbithole's users saw them beside the depot:
  `priv/data/settler_structure_sightings.json`, written by
  `tools/ground_truth/jabbithole_settler_structures.py` (Quartermaster Dorne 35745 beside the Pikefall
  Expedition depot in Algoroc). Each unit stands at its sighting, on the terrain where that is within
  2 units of the sighting's height; a Platform stands at its sighting's own height, and a unit seen on its deck stands on
  the deck (`on_deck?/2`). A tier the file has no units for at this depot puts up the unit
  every sighted tier of its display spell was, where they all agree (the file's `display_spells`: the
  Settler Digital Bank Box 18838 of all 41 sighted banks, display spell 40755), on the ring below; else
  nothing.

  **Designed**: where it stands. At the group's display point (`worldLocation2IdDisplayPoint`)
  when that is more than 3 units from the depot and no other depot of the world stands nearer to it; else
  on a ring of `radius/0` units round the depot, each group of the depot at its own angle (groups in id
  order).
  Groups of one depot that share such a point stand on the same ring round the point. On the terrain
  where that is at most 6 units above or below the depot's height, 0.5 below for a depot that stands
  on a floor above its own terrain; else at the depot's height (a depot in an interior, such as
  Star-Comm Station's in Levian Bay, stands under the terrain). Each unit of a structure stands at its
  offset from that place, facing the depot.
  """

  alias BezgelorData.{Store, Terrain}

  # The effect type that puts up an ActionBarShortcutSet (`dataBits00`).
  @action_bar_set 23
  @radius 7.0
  @display_point_apart 3.0
  @key {__MODULE__, :index}
  # A sighted structure belongs to the depot spawn it was seen beside (the file names its position).
  @same_depot 5.0
  # The terrain gives a sighting's height only this close to it (a unit on a platform keeps its own).
  @ground_snap 2.0
  # The deck of each sighted Platform: how far over its origin a player stands, and half its width. From the client's
  # collision mesh of Creature2DisplayInfo 23789 (4.9 and 8.3) at the scale of the Creature2.
  @decks %{
    34_500 => {4.9, 8.3},
    49_885 => {4.9, 8.3},
    49_886 => {4.9, 8.3},
    56_743 => {4.9, 8.3},
    53_626 => {3.67, 6.2},
    56_413 => {3.67, 6.2}
  }
  # Sightings are in whole units: every unit seen on a deck is within this of it (ten of ten, 0.1 to 0.9).
  @sighting_error 1.0
  # A structure on the ring round its depot takes the terrain up to this many units above or below the
  # depot's height (a slope 7 units away), else the depot's height (`ring_ground/5`).
  @ring_snap 6.0
  # ... but terrain only this far below it when the depot stands on a floor (`ring_ground/5`).
  @ring_drop 0.5
  # A depot stands on a floor, not on the terrain, when it is more than this above its own terrain:
  # of the depots with a station, 233 are within 0.7 of it and 23 are 1.0 or more above.
  @on_terrain 0.75

  @doc "The ring round the depot the structures stand on (units)."
  def radius, do: @radius

  @doc """
  Build the tables now: the creature index (every Creature2 row), the two data files and the depots' places.
  `BezgelorWorld.Warmup` calls it at start-up, so that the first depot a player builds on after a
  start does not read them inside its zone. An empty table (the client tables not yet loaded) is
  not kept, so the next look builds it again.
  """
  @spec warm() :: :ok
  def warm do
    index()
    overrides()
    sightings()
    display_spells()
    depots()
    :ok
  end

  @doc """
  The units of a group's structure for `tier` (0-3) built by a player of `faction_id`:
  `[{creature_id, dx, dz}]`, `[]` when it has none.
  """
  @spec units(map(), non_neg_integer(), non_neg_integer() | nil) :: [
          {pos_integer(), number(), number()}
        ]
  def units(group, tier, faction_id \\ nil) do
    case Map.get(overrides().groups, group.id) do
      nil ->
        case derived(group, tier, faction_id) do
          [] -> agreed(group, tier)
          units -> units
        end

      units ->
        units
    end
  end

  @doc """
  Is the tier's display spell one the player gets by using the structure? It is when it is the activation spell of the
  unit that stands for the tier ("Settler Template - Improvement - Activate - Max Health - Tier1" 25864 for 31494, a
  2 s cast within 3 units): 1373 of the client's tiers, whose buffs last 10 to 60 minutes by their own rows. The
  buffs of one stack group (383: health, shield, evasion, resistance) take each other's place, so that cast on
  everyone near the depot they changed places every 30 s, and a selector took the bar again from a player who had
  just chosen (report 3305). False for a tier with no such unit: an "Aura Buff" (27380, 31165) reaches who is near.

  It is also when it is a button of the bar its structure gives: the Bomber Probe Dispenser's 48041 is a bomb the
  player throws where they aim, and the Pell's Life Drain 53503 an attack on their target. Cast on everyone near the
  depot, it put the bomb at their own feet.
  """
  @spec cast_by_use?(map(), non_neg_integer()) :: boolean()
  def cast_by_use?(group, tier) do
    spell = display_spell(group, tier)

    Map.has_key?(index(), spell) or
      Enum.any?(derived(group, tier, nil), fn {id, _, _} -> gives_button?(id, spell) end)
  end

  # Does the creature's activation spell put up a bar with `spell` on it (shortcut types 6, 7 and 10 name a Spell4)?
  defp gives_button?(creature_id, spell) do
    with {:ok, %{spell4IdActivate00: activation}} when is_integer(activation) and activation > 0 <-
           Store.get(:creatures_full, creature_id) do
      for(
        %{effectType: @action_bar_set, dataBits00: set} <- Store.get_spell4_effects(activation),
        do: set
      )
      |> Enum.any?(fn set ->
        Enum.any?(
          0..11,
          &match?({type, ^spell} when type in [6, 7, 10], Store.action_bar_shortcut(set, &1))
        )
      end)
    else
      _ -> false
    end
  end

  @doc """
  Where each unit of the structure stands: `[{creature_id, {x, y, z}, yaw}]`, from the depot's
  position, in `world_id`.
  """
  @spec placed(map(), [map()], {number(), number(), number()}, non_neg_integer(), [tuple()]) :: [
          {pos_integer(), {float(), float(), float()}, float()}
        ]
  def placed(group, depot_groups, {dx, _dy, dz} = depot, world_id, units) do
    {px, py, pz} = place(group, depot_groups, depot, world_id)
    drop = ring_drop(world_id, own_point(group, depot, world_id) || depot)

    for {creature, ox, oz} <- units do
      x = px + ox
      z = pz + oz
      y = ring_ground(world_id, x, py, z, drop)
      {creature, {x * 1.0, y * 1.0, z * 1.0}, :math.atan2(dx - x, dz - z)}
    end
  end

  @doc """
  Where each unit of a tier's structure stands beside the depot at `depot_pos` in `world_id`:
  `[{creature_id, {x, y, z}, yaw}]`, facing the depot. The units Jabbithole's users saw beside this
  depot when the file has them, else `units/3` placed by `placed/5`.
  """
  @spec stand(
          map(),
          non_neg_integer(),
          non_neg_integer() | nil,
          [map()],
          {number(), number(), number()},
          non_neg_integer()
        ) :: [{pos_integer(), {float(), float(), float()}, float()}]
  def stand(group, tier, faction_id, depot_groups, {dx, _dy, dz} = depot_pos, world_id) do
    case sighted(group.id, tier, world_id, depot_pos) do
      [] ->
        case chosen_place(group.id, world_id, depot_pos) do
          {px, py, pz} ->
            for {creature, ox, oz} <- units(group, tier, faction_id) do
              x = px + ox
              z = pz + oz
              {creature, {x * 1.0, py * 1.0, z * 1.0}, :math.atan2(dx - x, dz - z)}
            end

          nil ->
            placed(group, depot_groups, depot_pos, world_id, units(group, tier, faction_id))
        end

      units ->
        for {creature, {x, _y, z}} = unit <- units do
          {creature, {x * 1.0, sighted_height(world_id, unit, units) * 1.0, z * 1.0},
           :math.atan2(dx - x, dz - z)}
        end
    end
  end

  # (a Platform hangs over the terrain, or its foot is in it)
  defp sighted_height(world_id, {creature, {x, y, z}} = unit, units) do
    if is_map_key(@decks, creature), do: y, else: deck_under(unit, units) || ground(world_id, x, y, z)
  end

  # The height of the deck a sighted unit was seen on, or nil.
  defp deck_under({creature, {x, y, z}}, units) do
    Enum.find_value(units, fn {platform, {px, py, pz}} ->
      with {over, half} <- not is_map_key(@decks, creature) && @decks[platform],
           true <- abs(py + over - y) <= @sighting_error,
           true <- distance({px, 0.0, pz}, {x, 0.0, z}) <= half + @sighting_error do
        py + over
      else
        _ -> nil
      end
    end)
  end

  @doc """
  Does this unit of `stand/6` stand on the deck of a Platform of the same structure? It keeps its height there: the client
  would set it down on the terrain.
  """
  @spec on_deck?({pos_integer(), {float(), float(), float()}, float()}, [tuple()]) :: boolean()
  def on_deck?({creature, position, _yaw}, structure),
    do: deck_under({creature, position}, for({c, at, _} <- structure, do: {c, at})) != nil

  @doc """
  The units Jabbithole's users saw for a group's `tier` beside the depot at `depot_pos` in
  `world_id`: `[{creature_id, {x, y, z}}]`, `[]` when the file has none there.
  """
  @spec sighted(
          pos_integer(),
          non_neg_integer(),
          non_neg_integer(),
          {number(), number(), number()}
        ) ::
          [{pos_integer(), {number(), number(), number()}}]
  def sighted(group_id, tier, world_id, depot_pos) do
    sightings()
    |> Map.get({group_id, tier}, [])
    |> Enum.find_value([], fn {world, depot, units} ->
      if world == world_id and distance(depot, depot_pos) <= @same_depot, do: units
    end)
  end

  # A place a tester chose for a group's structure beside one depot (`places` in
  # `settler_structures.json`), where no one saw it and the ring put it in a prop the server does not
  # know of (Fort Vigilance's crates): `{x, y, z}` or nil.
  defp chosen_place(group_id, world_id, depot_pos) do
    overrides()
    |> Map.get(:places, [])
    |> Enum.find_value(fn {g, w, depot, pos} ->
      if g == group_id and w == world_id and distance(depot, depot_pos) <= @same_depot, do: pos
    end)
  end

  # A ring unit's height: terrain up to `@ring_snap` above `y` (a slope rising 7 units away), and up
  # to `drop` below it (`ring_drop/2`).
  defp ring_ground(world_id, x, y, z, drop) do
    case Terrain.height_at(world_id, x, z) do
      h when is_number(h) and h - y <= @ring_snap and y - h <= drop -> h
      _ -> y
    end
  end

  # How far below its centre (the depot, or the display point) the ring takes the terrain. A centre on
  # its own terrain: as far as above it, a slope falls as it rises. A centre on a floor: terrain further
  # below than `@ring_drop` is under that floor. At Fort Vigilance (48020, Wilderrun) the terrain 4.4
  # units below the depot's platform put the Harvest Guide in the ground, and 2 units below it the
  # Travel Speed Booster under the platform's edge (playtest).
  defp ring_drop(world_id, {x, y, z}) do
    case Terrain.height_at(world_id, x, z) do
      h when is_number(h) and abs(y - h) <= @on_terrain -> @ring_snap
      _ -> @ring_drop
    end
  end

  # The terrain's height where it is near `y`, else `y`: a depot in an interior (Star-Comm Station in
  # Levian Bay, the Elder Vault, 300 units under the hill) stands under the terrain, whose height there
  # is the hilltop's.
  defp ground(world_id, x, y, z, snap \\ @ground_snap) do
    case Terrain.height_at(world_id, x, z) do
      h when is_number(h) and abs(h - y) <= snap -> h
      _ -> y
    end
  end

  @doc "The place of a group's structure in `world_id` (before each unit's offset)."
  @spec place(map(), [map()], {number(), number(), number()}, non_neg_integer()) ::
          {float(), float(), float()}
  def place(group, depot_groups, depot, world_id) do
    {x, y, z} =
      case own_point(group, depot, world_id) do
        nil ->
          ring(group, depot_groups, depot)

        point ->
          case Enum.filter(depot_groups, &(point_id(&1) == point_id(group))) do
            [_, _ | _] = sharing -> ring(group, sharing, point)
            _ -> point
          end
      end

    {x * 1.0, y * 1.0, z * 1.0}
  end

  # The group's display point where it is a place of its own and this depot's, else nil. However far it is,
  # the client names it. Some groups name a point beside another depot, though: 2488 to 2493 of 56601 and
  # 56602 each other's, Farside's 28999 to 29003 that of the depot's other place. Players saw the units of
  # two such groups beside the depot they were built at (1045 and 2465, 6 and 33 units from it; their
  # points are 167 and 207 away), so the point of another depot is not taken.
  defp own_point(group, depot, world_id) do
    with {_, _, _} = point <- display_point(group),
         apart when apart > @display_point_apart <- distance(point, depot),
         false <- another_depots?(point, apart, depot, world_id) do
      point
    else
      _ -> nil
    end
  end

  # Does another depot of the world stand nearer to `point` than this one, `apart` units from it?
  defp another_depots?(point, apart, depot, world_id) do
    depots()
    |> Map.get(world_id, [])
    |> Enum.any?(&(distance(&1, point) < apart and distance(&1, depot) > @same_depot))
  end

  # Each of `groups` at its own angle round `centre`.
  defp ring(group, groups, {cx, cy, cz}) do
    ids = groups |> Enum.map(& &1.id) |> Enum.sort()
    index = Enum.find_index(ids, &(&1 == group.id)) || 0
    angle = 2 * :math.pi() / max(length(ids), 1) * index
    {cx + :math.cos(angle) * @radius, cy, cz + :math.sin(angle) * @radius}
  end

  defp point_id(group), do: Map.get(group, :worldLocation2IdDisplayPoint)

  defp display_point(group) do
    with id when is_integer(id) and id > 0 <- point_id(group),
         {:ok, wl} <- Store.get_world_location(id) do
      {wl.position0, wl.position1, wl.position2}
    else
      _ -> nil
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  # -- the derived rule ------------------------------------------------------------------------

  defp derived(group, tier, faction_id) do
    with spell when is_integer(spell) <- display_spell(group, tier) do
      case Map.get(index(), spell, []) do
        [] -> Map.get(overrides().spells, spell, [])
        candidates -> [{pick(candidates, tier, faction_id), 0, 0}]
      end
    else
      _ -> []
    end
  end

  # The unit every sighted tier of the display spell was (the sightings file's "display_spells"), for a
  # tier no one saw beside its depot: the Settler Digital Bank Box 18838 of "Bank Box - Settler
  # Improvement - JGP - Tier 1" (40755), seen as that box at all 41 sighted depots.
  defp agreed(group, tier) do
    with spell when is_integer(spell) <- display_spell(group, tier),
         creature when is_integer(creature) <- Map.get(display_spells(), spell) do
      [{creature, 0, 0}]
    else
      _ -> []
    end
  end

  defp display_spell(group, tier) do
    with key when is_atom(key) <- tier_key(tier),
         improvement_id when is_integer(improvement_id) and improvement_id > 0 <-
           Map.get(group, key),
         {:ok, improvement} <- Store.get(:path_settler_improvements, improvement_id),
         spell when is_integer(spell) and spell > 0 <- Map.get(improvement, :spell4IdDisplay) do
      spell
    else
      _ -> nil
    end
  end

  defp tier_key(0), do: :pathSettlerImprovementIdTier00
  defp tier_key(1), do: :pathSettlerImprovementIdTier01
  defp tier_key(2), do: :pathSettlerImprovementIdTier02
  defp tier_key(3), do: :pathSettlerImprovementIdTier03
  defp tier_key(_), do: nil

  defp pick(candidates, tier, faction_id) do
    tier_tag = ~r/\bTier ?#{tier + 1}\b/i
    side = faction_word(faction_id)

    candidates
    |> Enum.sort_by(fn {id, description} ->
      {if(Regex.match?(tier_tag, description), do: 0, else: 1),
       if(side && Regex.match?(side, description), do: 0, else: 1), id}
    end)
    |> hd()
    |> elem(0)
  end

  # The designers wrote the side three ways: "Exile"/"Exile1", "Dominion", and "Dom"/"DOM"
  # (the Harvest Guides 23081/25852/25854 say "Tier1 Dom").
  defp faction_word(167), do: ~r/\bExile/i
  defp faction_word(166), do: ~r/\bDom(inion)?\b/i
  defp faction_word(_), do: nil

  # display spell -> [{creature_id, description}] of the Settler improvement creatures it activates
  defp index do
    case :persistent_term.get(@key, nil) do
      nil ->
        index =
          for c <- Store.list(:creatures_full),
              description = Map.get(c, :description) || "",
              settler_improvement?(description),
              spell <- [Map.get(c, :spell4IdActivate00), Map.get(c, :spell4IdActivate01)],
              is_integer(spell) and spell > 0,
              reduce: %{} do
            acc -> Map.update(acc, spell, [{c[:ID], description}], &[{c[:ID], description} | &1])
          end

        if index != %{}, do: :persistent_term.put(@key, index)
        index

      index ->
        index
    end
  end

  defp settler_improvement?(description),
    do:
      String.starts_with?(description, [
        "Settler Template - Improvement",
        # Two of the Grimvault: 47490 (Bazooka Dispenser) and 47566 (Corruptive Aura).
        "Settler Template Improvement",
        "Settler Improvement"
      ])

  # world_id -> the places of its depots, from the world's spawns
  defp depots do
    key = {__MODULE__, :depots}

    case :persistent_term.get(key, nil) do
      nil ->
        creatures =
          MapSet.new(Store.list(:path_settler_improvement_groups), & &1.creature2IdDepot)

        depots =
          for zone <- Store.get_all_spawn_zones(),
              spawn <- zone.creature_spawns,
              MapSet.member?(creatures, spawn.creature_id),
              [x, y, z] = spawn.position,
              reduce: %{} do
            acc -> Map.update(acc, zone.world_id, [{x, y, z}], &[{x, y, z} | &1])
          end

        if depots != %{}, do: :persistent_term.put(key, depots)
        depots

      depots ->
        depots
    end
  end

  # {group_id, tier} -> [{world_id, depot {x, y, z}, [{creature_id, {x, y, z}}]}]
  defp sightings do
    key = {__MODULE__, :sightings}

    case :persistent_term.get(key, nil) do
      nil ->
        sightings =
          with {:ok, body} <-
                 File.read(
                   Path.join(
                     Application.app_dir(:bezgelor_data, "priv/data"),
                     "settler_structure_sightings.json"
                   )
                 ),
               {:ok, %{"groups" => groups}} <- Jason.decode(body) do
            Enum.reduce(groups, %{}, fn g, acc ->
              [dx, dy, dz] = g["depot"]

              units =
                for %{"creature_id" => c, "position" => [x, y, z]} <- g["units"],
                    do: {c, {x, y, z}}

              Map.update(
                acc,
                {g["group_id"], g["tier"]},
                [{g["world_id"], {dx, dy, dz}, units}],
                &(&1 ++ [{g["world_id"], {dx, dy, dz}, units}])
              )
            end)
          else
            _ -> %{}
          end

        :persistent_term.put(key, sightings)
        sightings

      sightings ->
        sightings
    end
  end

  # display spell -> creature_id, from the sightings file's "display_spells"
  defp display_spells do
    key = {__MODULE__, :display_spells}

    case :persistent_term.get(key, nil) do
      nil ->
        spells =
          with {:ok, body} <- File.read(sightings_path()),
               {:ok, %{"display_spells" => rows}} <- Jason.decode(body) do
            Map.new(rows, &{&1["display_spell"], &1["creature_id"]})
          else
            _ -> %{}
          end

        :persistent_term.put(key, spells)
        spells

      spells ->
        spells
    end
  end

  defp sightings_path,
    do:
      Path.join(
        Application.app_dir(:bezgelor_data, "priv/data"),
        "settler_structure_sightings.json"
      )

  defp overrides do
    key = {__MODULE__, :overrides}

    case :persistent_term.get(key, nil) do
      nil ->
        overrides =
          with {:ok, body} <-
                 File.read(
                   Path.join(
                     Application.app_dir(:bezgelor_data, "priv/data"),
                     "settler_structures.json"
                   )
                 ),
               {:ok, %{"groups" => groups, "display_spells" => spells} = json} <- Jason.decode(body) do
            %{
              groups: units_by(groups, "group_id"),
              spells: units_by(spells, "spell4_id"),
              places:
                for p <- Map.get(json, "places", []) do
                  [dx, dy, dz] = p["depot"]
                  [x, y, z] = p["position"]
                  {p["group_id"], p["world_id"], {dx, dy, dz}, {x, y, z}}
                end
            }
          else
            _ -> %{groups: %{}, spells: %{}}
          end

        if overrides != %{}, do: :persistent_term.put(key, overrides)
        overrides

      overrides ->
        overrides
    end
  end

  defp units_by(entries, key) do
    Map.new(entries, fn e -> {e[key], Enum.map(e["units"], fn [c, x, z] -> {c, x, z} end)} end)
  end
end
