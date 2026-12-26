defmodule BezgelorWorld.Zone.SingleUnits do
  @moduledoc """
  Rares and quest bosses of which one stands at a time (pure).

  The spawn data of the zones the captures don't cover comes from an archive that keeps the places
  where a creature was seen, without a time: a rare that moved about became a row of copies, up to 22
  of Bugwit. `BezgelorData.SingleUnits` lists the creatures of which one is meant. `one_each/3` makes one
  spawn of all their places when a world's spawns are built; the spawn carries them (`:places`). A place
  no player can get to (a treetop, a rock pillar) is left out: the one unit would be lost there.

    * Each zone instance picks a place at random when it loads (`start/1`).
    * When the unit comes back after a kill it stands at another of its places (`next/3`,
      `Zone.Creatures.respawn/3`), not at one with a player within 15 m while another is free.
    * A unit with one place (a quest boss at its marker) comes back where it was.

  A unit with several places is built anew from its spawn when it comes back: what an ordinary respawn keeps (the `turned_from`
  mark of `Zone.QuestFoes`) is gone. No moving unit of the list is turned hostile by a quest; one that is needs it carried.

  Designed: docs/design/designed-values.md, "One rare at a time".
  """

  # A creature notices a player at 15 m at most: nobody is attacked by a rare that appears beside them.
  @clear 15.0

  # A place of the file and the spawn data's differ by rounding only.
  @same_place 1.0

  @type spawn_def :: map()
  @type position :: {number(), number(), number()}

  @doc "`defs` of world `world_id` with one spawn for each entry in place of its creature's copies."
  @spec one_each([spawn_def()], non_neg_integer(), [BezgelorData.SingleUnits.entry()] | nil) :: [
          spawn_def()
        ]
  def one_each(defs, world_id, entries \\ nil) do
    case entries || BezgelorData.SingleUnits.for_world(world_id) do
      [] ->
        defs

      entries ->
        ids = MapSet.new(entries, & &1.creature_id)
        {copies, others} = Enum.split_with(defs, &MapSet.member?(ids, &1.creature_id))
        copies = Enum.group_by(copies, & &1.creature_id)
        others ++ Enum.flat_map(entries, &unit(&1, Map.get(copies, &1.creature_id, [])))
    end
  end

  defp unit(_entry, []), do: []

  defp unit(entry, copies) do
    case entry |> places(copies) |> Enum.map(&with_time(&1, entry.respawn_time_ms)) do
      [place] -> [place]
      [place | _] = places -> [Map.put(place, :places, places)]
    end
  end

  # (One place is always left.)
  defp places(%{near: nil} = entry, copies) do
    lost? = fn copy -> Enum.any?(entry.out_of_reach, &(distance(at(copy), &1) < @same_place)) end

    case Enum.reject(copies, lost?) do
      [] -> Enum.take(copies, 1)
      places -> places
    end
  end

  defp places(%{near: points}, copies) do
    points
    |> Enum.map(fn point -> Enum.min_by(copies, &distance(at(&1), point)) end)
    |> Enum.uniq()
  end

  defp with_time(place, nil), do: place
  defp with_time(place, ms), do: Map.put(place, :respawn_time_ms, ms)

  @doc "The spawn at the place it starts from: one of its places, or itself when it has one."
  @spec start(spawn_def()) :: spawn_def()
  def start(%{places: [_ | _] = places}), do: places |> Enum.random() |> Map.put(:places, places)
  def start(spawn_def), do: spawn_def

  @doc """
  Where the unit of `spawn_def` comes back: another of its places with no player (`players`, their
  positions) near, else the same one if that is free, else any other. `random` picks from a list.
  """
  @spec next(spawn_def(), [position()], ([spawn_def()] -> spawn_def())) :: spawn_def()
  def next(%{places: places} = spawn_def, players, random \\ &Enum.random/1) do
    {here, others} = Enum.split_with(places, &(&1.position == spawn_def.position))
    free? = fn place -> not Enum.any?(players, &(distance(at(place), &1) <= @clear)) end

    [Enum.filter(others, free?), Enum.filter(here, free?), others, here]
    |> Enum.find(&(&1 != []))
    |> random.()
    |> Map.put(:places, places)
  end

  defp at(%{position: [x, y, z]}), do: {x, y, z}

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
