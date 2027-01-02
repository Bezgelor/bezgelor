defmodule BezgelorWorld.Zone.SpawnOverlap do
  @moduledoc """
  Two spawns of one creature at one spot are two units drawn on top of each other:
  the client shows them flickering, and a click can land on either. This finds them
  (pure functions over spawn definitions, the shape of `creature_spawns.json`
  entries) and says which one to keep.

    * a designed spawn (`designed: true`, `BezgelorWorld.DesignedSpawns`) that lands
      within 1 m of a spawn of the same creature in the world data: the captured
      one is retail's, the designed one goes (`@designed_radius`);
    * two captured spawns of the same creature and entity type within 5 cm
      (`@capture_radius`): one unit captured twice, the later one goes. Captured
      units further apart than that are separate units, even when only 0.5 m
      apart (the captures have 156 such pairs, for example creature 16623 twice, 0.5 m apart vertically), and stay.

    * two captured spawns of *different* creatures that are copies of one NPC (`variant_of`,
      `BezgelorWorld.Zone.Creatures.variant_key/1`: the same name, and the same visibility
      prerequisite, activate spells and TargetGroups when it has any; no quest, no server gate),
      same entity type, within 5 cm: one spawn point the capture saw with
      each of the creatures retail picks from (the Levian Bay soldiers of "Q5865 - Moving
      Dominion Soldier", Human 47165 and Mechari 47167, three pairs on the same spots and the
      same patrol paths, report 2003; Auroria's refugees, Illium's visitors, Grimvault's soldiers;
      the Lowborn Citizens of Quarantine, #3027). The later one goes, unless it alone has a
      checklist number (`quest_checklist_idx`): the Captured Operatives of the Soldier mission 1844
      stand in pairs, one numbered and one not, and the mission counts by number.
      Two that the capture tells apart are two units and both stay: units with a number of their own
      that are not on one path (Elderoot Refuge's circuits 34412 and 34413, two parts of one machine), and
      units of one patrol with a part of their own, captured on one point of its path with a different
      place in the formation each (`spline_config`: Grimvault's Final Light Guards 65541 and 65542).
      The patrols of units with no part (the Sylvan Glade Guards 34274 and 36925, 19 more) show one
      unit for each point as long as no unit walks at its place in the formation (#2541): with both,
      one would walk inside the other.
      Only with a `variant_of` function (`overlaps/2`); `overlaps/1` has none.

  Two spawns bound to different world props (each with its own `active_prop_id`) are never
  an overlap: the client draws each in place of its own prop.

  `BezgelorWorld.Zone.Creatures` drops the later one at load and logs it under
  `[Spawns]`; a test over every world (`spawn_overlap_test.exs`) keeps the data clean,
  so the load-time drop is a safety net, not the fix.
  """

  @designed_radius 1.0
  @capture_radius 0.05

  @type spawn_def :: map()

  @doc "The radius (metres) within which a designed spawn counts as a captured one."
  def designed_radius, do: @designed_radius

  @doc "The radius (metres) within which two captured spawns count as one unit."
  def capture_radius, do: @capture_radius

  @doc """
  Overlapping pairs `{kept, dropped, distance}` among `defs`. A designed spawn is
  always the one dropped; of two captured spawns the later one.
  """
  @spec overlaps([spawn_def()], (non_neg_integer() -> term() | nil) | nil) ::
          [{spawn_def(), spawn_def(), float()}]
  def overlaps(defs, variant_of \\ nil) do
    for {kept, dropped, d} <- indexed_overlaps(defs, variant_of),
        do: {elem(kept, 0), elem(dropped, 0), d}
  end

  @doc "`defs` without the spawns `overlaps/2` drops, and the dropped pairs for logging."
  @spec reject_overlapping([spawn_def()], (non_neg_integer() -> term() | nil) | nil) ::
          {[spawn_def()], [{spawn_def(), spawn_def(), float()}]}
  def reject_overlapping(defs, variant_of \\ nil) do
    pairs = indexed_overlaps(defs, variant_of)
    dropped = MapSet.new(pairs, fn {_kept, {_def, index}, _d} -> index end)

    kept =
      defs
      |> Enum.with_index()
      |> Enum.reject(fn {_def, index} -> MapSet.member?(dropped, index) end)
      |> Enum.map(&elem(&1, 0))

    {kept, for({{k, _}, {d, _}, dist} <- pairs, do: {k, d, dist})}
  end

  defp indexed_overlaps(defs, variant_of) do
    indexed = Enum.with_index(defs)

    same =
      indexed
      |> Enum.group_by(fn {s, _i} -> s.creature_id end)
      |> Enum.flat_map(fn {_creature, group} -> group_overlaps(group) end)

    same ++ variant_overlaps(indexed, same, variant_of)
  end

  # Copies of one NPC under different creature ids at one captured spawn point. A spawn already
  # dropped as a same-creature overlap is left out, so no spawn is dropped twice.
  defp variant_overlaps(_indexed, _same, nil), do: []

  defp variant_overlaps(indexed, same, variant_of) do
    dropped = MapSet.new(same, fn {_kept, {_def, index}, _d} -> index end)

    indexed
    |> Enum.reject(fn {s, i} -> MapSet.member?(dropped, i) or Map.get(s, :designed, false) end)
    |> Enum.flat_map(fn {s, _i} = e ->
      case variant_of.(s.creature_id) do
        nil -> []
        key -> [{key, e}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {key, group} -> variant_group_overlaps(group, key) end)
  end

  defp variant_group_overlaps(group, _key) when length(group) < 2, do: []

  defp variant_group_overlaps(group, key) do
    sorted = Enum.sort_by(group, fn {s, i} -> {hd(s.position), i} end)

    {pairs, _gone} =
      sorted
      |> Enum.with_index()
      |> Enum.reduce({[], MapSet.new()}, fn {{a, ai} = ia, k}, {acc, gone} ->
        if MapSet.member?(gone, ai) do
          {acc, gone}
        else
          sorted
          |> Enum.drop(k + 1)
          |> Enum.take_while(fn {t, _} -> hd(t.position) - hd(a.position) <= @capture_radius end)
          |> Enum.reduce({acc, gone}, fn {b, bi} = ib, {acc, gone} ->
            d = distance(a.position, b.position)

            if not MapSet.member?(gone, ai) and not MapSet.member?(gone, bi) and
                 b.creature_id != a.creature_id and
                 d <= @capture_radius and
                 Map.get(a, :entity_type) == Map.get(b, :entity_type) and
                 not on_other_props?(a, b) and not told_apart?(a, b, key) do
              {kept, drop} = keep_one(ia, ib)
              {[{kept, drop, d} | acc], MapSet.put(gone, elem(drop, 1))}
            else
              {acc, gone}
            end
          end)
        end
      end)

    Enum.reverse(pairs)
  end

  # Does the capture say these are two units? Places in a formation decide when there is a path: two
  # with the same place on one path would walk inside each other, whatever their numbers. So would any
  # two while the places are not applied (#2541), so for units with no part of their own, whose key is
  # the name alone, they do not count yet.
  defp told_apart?(a, b, key) do
    case {path_place(a), path_place(b)} do
      {nil, nil} ->
        numbered?(a) and numbered?(b) and a.quest_checklist_idx != b.quest_checklist_idx

      {place_a, place_b} ->
        place_a != place_b and not is_binary(key)
    end
  end

  defp path_place(%{spline_config: %{spline_id: id} = path}),
    do: {id, Map.get(path, :fx) || 0, Map.get(path, :fy) || 0, Map.get(path, :fz) || 0}

  defp path_place(_spawn), do: nil

  # Of two copies: the one with a checklist number when the other has none, else the first captured.
  defp keep_one({a, ai} = ia, {b, bi} = ib) do
    case {numbered?(a), numbered?(b)} do
      {true, false} -> {ia, ib}
      {false, true} -> {ib, ia}
      _ -> if ai < bi, do: {ia, ib}, else: {ib, ia}
    end
  end

  # 255 (or nothing) is "no number"; an uncaptured column reads 0 on every unit, which decides nothing.
  defp numbered?(spawn), do: Map.get(spawn, :quest_checklist_idx) not in [nil, 255]

  # A group is one creature's spawns in one world: small (a handful, sometimes a few
  # hundred for ambient critters), so comparing neighbours after sorting by x is cheap.
  defp group_overlaps(group) when length(group) < 2, do: []

  defp group_overlaps(group) do
    group
    |> Enum.sort_by(fn {s, i} -> {hd(s.position), i} end)
    |> scan([])
  end

  defp scan([], acc), do: Enum.reverse(acc)

  defp scan([{s, _} = a | rest], acc) do
    [x | _] = s.position

    found =
      rest
      |> Enum.take_while(fn {t, _} -> hd(t.position) - x <= @designed_radius end)
      |> Enum.flat_map(fn b -> pair(a, b) end)

    scan(rest, Enum.reverse(found, acc))
  end

  # `a` and `b` are `{spawn_def, index}`; the result is `[{kept, dropped, distance}]`
  # or `[]`. Equal captured spawns drop the one with the higher index (the later one).
  defp pair({a, ai} = ia, {b, bi} = ib) do
    d = distance(a.position, b.position)
    a_designed = Map.get(a, :designed, false)
    b_designed = Map.get(b, :designed, false)

    cond do
      on_other_props?(a, b) ->
        []

      a_designed and not b_designed and d <= @designed_radius ->
        [{ib, ia, d}]

      b_designed and not a_designed and d <= @designed_radius ->
        [{ia, ib, d}]

      d <= @capture_radius and a_designed == b_designed and
          Map.get(a, :entity_type) == Map.get(b, :entity_type) ->
        if ai < bi, do: [{ia, ib, d}], else: [{ib, ia, d}]

      true ->
        []
    end
  end

  # Each stands in place of a different world prop (ActivePropId): the client draws each one
  # where its own prop was, so they are two things however close (the two faces of Camp
  # Icefury's Barrier Control Panel, props 1121016 and 866696, 9 cm apart, back to back).
  defp on_other_props?(a, b) do
    pa = Map.get(a, :active_prop_id) || 0
    pb = Map.get(b, :active_prop_id) || 0
    pa > 0 and pb > 0 and pa != pb
  end

  defp distance([x1, y1, z1], [x2, y2, z2]) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end
end
