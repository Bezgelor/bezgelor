defmodule BezgelorWorld.Sight do
  @moduledoc """
  Who can see and reach whom in a fight: one rule for a creature attacking a player and
  for a player attacking a creature (owner reports 36, 37 and 51, "something invisible is
  hitting me"; designed, docs/design/designed-values.md, Combat: creatures).

    * **In view.** A client knows a creature only once it was sent the creature's
      ServerEntityCreate, which `BezgelorProtocol.CreatureView` sends within
      #{200} units of the player (farther for a unit spawned with `far_view`) and never for a unit the zone keeps from that player
      (a visibility gate, a used-up quest object: `Zone.Instance.hidden_units/2`). A
      creature does not aggro on, keep fighting or hit a player it is not in view of
      (`in_view?/3`, `Zone.CreatureCombat`, `Spell.Caster`).
    * **Line of sight.** Over the terrain (`BezgelorData.Terrain`, the client's own
      heightmaps): the terrain under the line between the two units' eyes
      (#{1.5} m above where they stand) must not rise more than #{0.5} m above it
      (`clear?/3`). Only the terrain is looked at, not buildings, props or water; a unit
      more than #{1.0} m under the terrain (a cave, a room under a hill) is out of what
      the heightmap describes, so the line is taken as clear, as it is with no terrain
      file. A creature does not aggro across a ridge, a stationary one gives up a target
      behind one, and a targeted spell's hit does not land through one, either way (but for the
      exceptions `Spell.Caster` makes, as for the kill of a run-over): checked
      when the cast executes and, for a hit the client times (a swing that connects at its
      Hit, a missile in flight: `Spell.HitTiming`), again as it lands, where both stand then
      (`Zone.Instance`; not what a unit's own activate spell does to it, `Spell.Caster` `own_use?/3`). A player whose hit the terrain stops is sent CastResult
      Caster_Needs_LoS (0xA6), which the client shows as "Your target must be within line of
      sight"; a creature's simply misses.
    * **Reach.** A targeted spell (the primary target of a cast between a player and a
      creature hostile to each other) lands only within its Spell4 range (for the use of
      a unit, the range of the unit's row when that is more) plus both hit radii plus #{3.0} m for the time a position update takes (`reaches/4`), checked at
      each execution: a player who walks out of range during a cast is not hit, and a
      player's cast does not land on a creature out of its range either. A spell with no
      range is held to the view range.

  Telegraphs normally hit what is inside their shape. Projected Spirit's line also
  leaves out an ally behind ground that stops its dash: out of sight from the start of
  the dash, with a step on the way too steep to dash over (`steep?/3`). A gentle mound
  hides an ally as well, but the dash crosses it.
  """

  alias BezgelorData.Terrain
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.Zone.Creatures

  @type vec3 :: {number(), number(), number()}

  @eye_height 1.5
  @terrain_margin 0.5
  @under_terrain 1.0
  @step 1.0
  # `steep?/3`: more rise than this (m) for each metre along the line, 45 degrees (and a
  # millimetre, so that rounding does not make a slope of just that steep).
  @steep_rise 1.0
  # The most parts a line is sampled in, twice the view range: beyond it the samples lie further apart.
  @max_steps 400
  @reach_margin 3.0

  @doc "The distance within which a player is sent a creature (`CreatureView.view_range/0`)."
  @spec view_range() :: float()
  def view_range, do: CreatureView.view_range()

  @doc "The margin added to a spell's range and the hit radii (`reaches/4`)."
  @spec reach_margin() :: float()
  def reach_margin, do: @reach_margin

  @doc """
  Does the client of `viewer` (`%{position: vec3, unseen: MapSet}`, the player) know the
  creature `guid` at `position`: within the view range (`within`, of a unit seen from farther) and not kept from it?
  """
  @spec in_view?(map(), non_neg_integer(), vec3(), float()) :: boolean()
  def in_view?(viewer, guid, position, within \\ view_range()) do
    not MapSet.member?(Map.get(viewer, :unseen) || MapSet.new(), guid) and
      distance(viewer.position, position) <= within
  end

  @doc """
  Is the line of sight between units standing at `from` and `to` in world `world_id`
  clear of terrain? True without a world, without terrain for its map, or when either
  unit is under the terrain (see the module doc).
  """
  @spec clear?(non_neg_integer() | nil, vec3(), vec3()) :: boolean()
  def clear?(nil, _from, _to), do: true

  def clear?(world_id, {fx, fy, fz} = from, {tx, ty, tz} = to) do
    n = parts(from, to)

    with true <- n >= 2,
         map when is_binary(map) <- Terrain.map_name(world_id) do
      samples = for i <- 1..(n - 1), do: i / n

      points = [
        {fx, fz},
        {tx, tz} | Enum.map(samples, &{fx + (tx - fx) * &1, fz + (tz - fz) * &1})
      ]

      [from_ground, to_ground | heights] = Terrain.heights(map, points)

      under?(fy, from_ground) or under?(ty, to_ground) or
        line_above?(samples, heights, fy + @eye_height, ty + @eye_height)
    else
      _ -> true
    end
  end

  @doc """
  Does the terrain on the line from `from` to `to` in world `world_id` have a step too
  steep to dash over: more than #{1.0} m of rise for each metre along the line, between
  two samples about a metre apart? Only a rise counts, not a drop. False without a world
  or without terrain for its map.
  """
  @spec steep?(non_neg_integer() | nil, vec3(), vec3()) :: boolean()
  def steep?(nil, _from, _to), do: false

  def steep?(world_id, {fx, _, fz} = from, {tx, _, tz} = to) do
    n = max(parts(from, to), 1)

    case Terrain.map_name(world_id) do
      map when is_binary(map) ->
        most = @steep_rise * horizontal(from, to) / n

        map
        |> Terrain.heights(for(i <- 0..n, do: {fx + (tx - fx) * i / n, fz + (tz - fz) * i / n}))
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.any?(fn [a, b] -> is_number(a) and is_number(b) and b - a > most + 0.001 end)

      _ ->
        false
    end
  end

  # How many parts of about a metre a line is sampled in.
  defp parts(from, to), do: min(trunc(horizontal(from, to) / @step), @max_steps)

  # The terrain at each sample (t along the line) is at most the margin above the line
  # between the eyes; no terrain there is no obstacle.
  defp line_above?(samples, heights, eye_from, eye_to) do
    samples
    |> Enum.zip(heights)
    |> Enum.all?(fn
      {_t, nil} -> true
      {t, h} -> h <= eye_from + (eye_to - eye_from) * t + @terrain_margin
    end)
  end

  defp under?(_y, nil), do: false
  defp under?(y, ground), do: y < ground - @under_terrain

  @doc """
  Does `caster`'s spell `spell4` reach its primary target `target` (Spell.Unit maps with
  `position`, `hit_radius`, `type` and a player's `unseen`) in world `world_id`? `:ok`,
  or why not: `{:out_of_range, distance, reach}`, `:out_of_view` (the player does not see
  the creature) or `:no_line_of_sight`.
  """
  @spec reaches(map(), map(), map(), non_neg_integer() | nil) ::
          :ok | {:out_of_range, float(), float()} | :out_of_view | :no_line_of_sight
  def reaches(caster, target, spell4, world_id) do
    d = distance(caster.position, target.position)
    reach = range(spell4) + radius(caster) + radius(target) + @reach_margin

    cond do
      not player_sees_creature?(caster, target) -> :out_of_view
      d > reach -> {:out_of_range, d, reach}
      not clear?(world_id, caster.position, target.position) -> :no_line_of_sight
      true -> :ok
    end
  end

  # The player of the pair knows the creature of the pair.
  defp player_sees_creature?(%{type: :player} = player, %{type: :creature} = creature),
    do:
      CreatureView.shown_to?(creature, player.guid) and
        in_view?(player, creature.guid, creature.position, seen_within(creature))

  defp player_sees_creature?(%{type: :creature} = creature, %{type: :player} = player),
    do: player_sees_creature?(player, creature)

  defp player_sees_creature?(_a, _b), do: true

  # A unit spawned with `far_view` is sent from farther off (`Zone.Creatures.far_range/1`).
  defp seen_within(creature), do: max(Creatures.far_range(creature) || 0.0, view_range())

  # A spell with no range (0) is held to the view range.
  defp range(spell4) do
    case Map.get(spell4 || %{}, :max_range) do
      r when is_number(r) and r > 0 -> r / 1
      _ -> view_range()
    end
  end

  defp radius(unit), do: (Map.get(unit, :hit_radius) || 1.0) / 1

  defp horizontal({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
