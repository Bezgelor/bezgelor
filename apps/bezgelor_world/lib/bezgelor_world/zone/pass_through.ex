defmodule BezgelorWorld.Zone.PassThrough do
  @moduledoc """
  Whether a player's movement went through a pass-through unit: inert scenery that an
  objective says to move through (`BezgelorWorld.Quest.ObjectiveRules.pass_through_unit?/1`:
  the Primal Manifestations of the New Player Experience, the stasis fields of "Stasis,
  Interrupted", the Loftite Crystals, the Weave Knots, the Whimfibers).

  The client sends nothing for it. Such a unit has no activate spell and no activation
  prompt, and in player report 60 (a Dominion Medic jumping through the Primal
  Manifestations of "Deconstruct the Construct", 10523) the minute between accepting the
  quest and filing the report holds 128 ClientEntityCommand packets and no other message
  about any unit. So the server reads it from movement: each ClientEntityCommand's last
  SetPosition, as for the speed pads (`BezgelorWorld.Zone.SpeedPads`).

  ## The rule

  The unit is a column: a vertical cylinder about its spawn point. A player moving from A
  to B (two position updates) passes through it when the segment A-B enters the column
  (`crossed?/4`), so a player who runs or jumps through it between two updates still
  counts. The column's radius is the unit's hit radius (Creature2ModelInfo.hitRadius x
  Creature2.modelScale, NexusForever's InitialiseHitRadius; a creature that names no model
  has the unit default 1.0, scaled, as `SpeedPads` reads a pad) plus 2.0 m: the
  player's own hit radius (1.0, the unit default) and 1.0 m of slack. It reaches
  8.0 m above and below the spawn point. It is a column rather than a sphere because
  the spawn point is not where the player meets the unit: the Primal Manifestations stand
  4.7 to 5.1 m below the walkway the player crosses them on (the quest's own direction
  markers, WorldLocation2 51698 to 51700 of QuestDirection 2488, are that far straight
  above each spawn, and report 60 was filed standing at that height), and a jump takes the
  player further up; the stasis-field soldiers float 3 to 6 m above the ground. Both
  numbers are designed (docs/design/designed-values.md, Quests).

  A target that an objective's means reaches (`BezgelorWorld.Quest.ObjectiveRules.means_target?/1`:
  the Ripe Bingberries of "Bringing in the Harvest", 2581) is a sphere of the same radius about its
  spawn point instead. The berries hang one above another in a tree, and on a recording of the live
  game (2016-06-04, https://www.youtube.com/watch?v=SmNwsCNnzAQ, 25:47 to 25:50) a player hanging
  above one gets nothing until the fall takes them into it.

  A unit that bursts as it is taken (`BezgelorWorld.Quest.ObjectiveRules.bursting_unit?/1`: the Eldan Energy Shards of
  "Tresayne's Late Arrival", 7759) is a narrower column, of its hit radius alone (2.0 m): on a recording of the live
  game (https://www.youtube.com/watch?v=Tqs8uenz6b4, 23:44 to 23:57) a jump over one shard takes it and leaves the one
  2.7 m from it, which a column of 4.0 m would take as well.

  A unit that a collection step has the player touch (`BezgelorWorld.Quest.ObjectiveRules.touched_unit?/1`: the Loftite
  Crystals of "Denser than Diamonds", 6184 and 6545) is taken where its model hangs (`body_trigger/1`): a crystal's is 2.3
  to 5.6 m over its spawn point, and on a recording of the live game a rider who passes over one leaves it
  (https://www.youtube.com/watch?v=0TpuU-roO4M&t=1104). It breaks at the touch of any player, with the step open or not
  (`breaks?/1`), as the one the rider there touches before the quest is taken does (&t=1086).

  A step longer than 20 m in one update is a relocation (a teleport, a projector),
  not a run: only where it ends counts.

  ## Units taken by touch

  A few units are not scenery the player passes through but things the player picks up by
  touching them: the Algoroc Loftite Crystal (13120), the Golden Plushie of the SuperMall's
  Bargain Basement (68341) and the Golden Skull of The Gauntlet (49375, objective 1957 "Jump to
  collect Golden Skulls"). Such a unit is taken for everybody: the first player whose movement
  crosses it takes it, and it is despawned (`taken_by_touch?/1`). A unit that is `:gated` is taken
  only while an objective credits it (`BezgelorWorld.Zone.ActivityHooks.crediting/4`): a shopper
  who runs through the store before the count is open (or after it is done) takes nothing, and the
  unit stays. Its trigger is a sphere about the spawn point (`touch_trigger/1`), not a column: the
  Golden Plushies float at every height between the knee and the ceiling, so a column of 8 m would
  take every plushie above or below the player at once. The sphere's radius is the ring a plushie
  floats in (about 1.0 m in the recordings) plus the player's own hit radius (1.0 m, the radius the
  zone gives a player), 2.0 m (designed, docs/design/designed-values.md); the Golden Skull has the
  same sphere. A unit taken by touch
  that is `gated?/1` has no key: a press of it (ClientActivateUnit) is ignored (`touch_only?/1`).

  The Aquaplasm Sample (59003, "Aqua Hysteria" 9374) is the third: it hangs 23 m over an Ikthian Vent whose spell throws
  the player up past it, and a recording shows it burst as they reach it
  (https://www.youtube.com/watch?v=27IZASXYfq4&t=5204). An open step of the player's quest credits it. The player flies
  straight up from where they stood to open the vent, up to 5 m beside it, so its trigger is a flat column: that
  radius, and the player's own height above and below it.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.SpeedPads

  # The player's own hit radius plus 1.0 m of slack, added to the unit's.
  @reach 2.0
  # How far above and below the unit's spawn point its column reaches.
  @height 8.0
  # A longer step is a relocation, not movement.
  @max_step 20.0

  # Units taken by touch, and whether an objective has to credit them for the touch to take them.
  @taken_by_touch %{13_120 => :always, 68_341 => :gated, 49_375 => :gated, 59_003 => :gated}
  # Creatures whose trigger is a sphere of the unit's hit radius plus the player's own.
  @touch_sphere [68_341, 49_375]
  # Creatures whose trigger is a column of this radius, that far above and below them.
  @touch_column %{59_003 => {5.0, 2.0}}
  # The ring a Golden Plushie floats in, measured in the recordings (about 1.0 m, +-0.4 m), and the
  # player's own hit radius (1.0 m: the radius the zone gives a player): the touch sphere's radius.
  @touch_ring 1.0
  @player_radius 1.0

  # The crystals that float over their spawn points, by the display group they wear: their tip and top over it at scale 1.
  # The first from the vertices of the client's model (PRP_Floating_EldanPowerCrystal_000.m3, display 22275); the second
  # (_001.m3, display 23182) as the crystal 35884, which wears it at 0.9, was measured in the client.
  @floating_crystals %{24_862 => {2.9, 6.9}, 25_769 => {3.0, 7.1}}
  @player_height 1.9

  @doc "Is creature `creature_id` a unit taken by touch, for everybody (see the moduledoc)?"
  @spec taken_by_touch?(non_neg_integer()) :: boolean()
  def taken_by_touch?(creature_id), do: Map.has_key?(@taken_by_touch, creature_id)

  @doc """
  Does a touch break `creature_id`, for everybody: a pickup of the speed pads (`BezgelorWorld.Zone.SpeedPads.pickup?/1`) or a
  unit that a collection step has the player touch (`BezgelorWorld.Quest.ObjectiveRules.touched_unit?/1`)? It is no target
  and hangs at its own height (`BezgelorWorld.Zone.SceneProps.mark/2`); taken, it dies, and its remains leave when the break
  is over (`BezgelorWorld.Zone.Creatures.despawn_unit/2`).
  """
  @spec breaks?(non_neg_integer() | nil) :: boolean()
  def breaks?(creature_id),
    do: SpeedPads.pickup?(creature_id) or ObjectiveRules.touched_unit?(creature_id)

  @doc "Is a touch of `creature_id` counted only while an objective (an event's, a challenge's, a quest's) credits the unit?"
  @spec gated?(non_neg_integer()) :: boolean()
  def gated?(creature_id), do: Map.get(@taken_by_touch, creature_id) == :gated

  @doc "Is `creature_id` taken by touch and by nothing else (a press of it counts for nothing)?"
  @spec touch_only?(non_neg_integer()) :: boolean()
  def touch_only?(creature_id), do: gated?(creature_id)

  @doc "The zone's pass-through units without the entry of unit `unit_id`: a plushie taken is not looked at again."
  @spec drop(map(), non_neg_integer()) :: map()
  def drop(state, unit_id) do
    Map.put(
      state,
      :inert_units,
      Enum.reject(Map.get(state, :inert_units) || [], fn {_, {id, _, _}} -> id == unit_id end)
    )
  end

  @doc """
  The trigger of a unit taken by touch that has a sphere (`{:sphere, radius}`) or a column (`{radius, height}`) of its
  own, else `nil` (the Loftite Crystal's sphere is `BezgelorWorld.Zone.SpeedPads.radius/1`'s).
  """
  @spec touch_trigger(non_neg_integer()) :: {:sphere, float()} | {float(), float()} | nil
  def touch_trigger(creature_id) when creature_id in @touch_sphere,
    do: {:sphere, @touch_ring + @player_radius}

  def touch_trigger(creature_id), do: Map.get(@touch_column, creature_id)

  @doc """
  The zone's pass-through units with the unit `unit_id` of `creature_id` standing at `position`
  added, when it is one with a touch trigger (`touch_trigger/1`): a unit a script or a spell brings after the
  zone has loaded (a restocked Golden Plushie, a vent's Aquaplasm Sample) is touched like one placed at the start. The entries
  of units of that kind that are gone (despawned, or no longer in the zone) are dropped at the same
  time, so a station restocked again and again does not make every movement step scan the dead.
  """
  @spec index_spawned(map(), non_neg_integer(), non_neg_integer(), tuple()) :: map()
  def index_spawned(state, unit_id, creature_id, position) do
    case touch_trigger(creature_id) do
      nil ->
        state

      trigger ->
        entry = {position, {unit_id, creature_id, trigger}}
        live = Enum.reject(Map.get(state, :inert_units) || [], &gone?(state, &1))
        Map.put(state, :inert_units, [entry | live])
    end
  end

  # An entry of a unit with a touch trigger of its own whose unit has gone from the zone.
  defp gone?(state, {_position, {unit_id, creature_id, _trigger}}) do
    touch_trigger(creature_id) != nil and
      case state do
        %{zone_creatures: %{creatures: creatures}} ->
          case Map.get(creatures, unit_id) do
            nil -> true
            creature -> Map.get(creature, :despawned, false)
          end

        _ ->
          false
      end
  end

  @doc """
  The trigger of a unit that a collection step has the player touch (`BezgelorWorld.Quest.ObjectiveRules.touched_unit?/1`)
  and how far over the spawn point its centre is: `{lift, trigger}`. The floating crystals hang over their spawn points, so
  theirs is a column about the crystal itself: from the feet of a player whose head meets its tip to those of one who
  stands on its top, and across the crystal's hit radius plus the player's own. Any other unit has a sphere about its
  spawn point.
  """
  @spec body_trigger(non_neg_integer()) ::
          {float(), {:sphere, float()} | {float(), float()}}
  def body_trigger(creature_id) do
    case floating_body(creature_id) do
      {tip, top} ->
        low = tip - @player_height
        {(low + top) / 2, {hit_radius(creature_id) + @player_radius, (top - low) / 2}}

      nil ->
        {0.0, {:sphere, radius(creature_id)}}
    end
  end

  # The crystal's tip and top over the spawn point, at the creature's own scale.
  defp floating_body(creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         {tip, top} <- @floating_crystals[Map.get(creature, :creature2DisplayGroupId)] do
      scale = Map.get(creature, :modelScale) || 1.0
      {tip * scale, top * scale}
    else
      _ -> nil
    end
  end

  @doc "The hit radius of `creature_id` plus `reach/0`: the radius of a column, and of a means target's sphere (see the moduledoc)."
  @spec radius(non_neg_integer()) :: float()
  def radius(creature_id), do: hit_radius(creature_id) + @reach

  @doc "The reach added to a unit's hit radius: the player's own hit radius and the slack."
  @spec reach() :: float()
  def reach, do: @reach

  @doc "How far above and below its spawn point a unit's column reaches."
  @spec height() :: float()
  def height, do: @height

  @doc "The creature's hit radius (`BezgelorWorld.Spell.Unit.hit_radius/1`)."
  @spec hit_radius(non_neg_integer()) :: float()
  def hit_radius(creature_id), do: Unit.hit_radius(creature_id)

  @doc """
  Did the movement from `from` to `to` enter the column of radius `radius` about the spawn
  point `unit` (`height` above and below it, `#{@height}` m by default; an approach unit's is
  `BezgelorWorld.Quest.ObjectiveRules.approach_height/1`)? A step longer than `#{@max_step}` m
  counts only where it ends.
  """
  @spec crossed?(tuple(), tuple(), tuple(), float(), float()) :: boolean()
  def crossed?(from, to, unit, radius, height \\ @height) do
    from = movement_start(from, to)
    {fx, fy, fz} = from
    {tx, ty, tz} = to
    {ux, uy, uz} = unit

    case horizontal_span({fx - ux, fz - uz}, {tx - fx, tz - fz}, radius) do
      nil ->
        false

      {t0, t1} ->
        # Height along the segment is linear: the span's lowest and highest points.
        y0 = fy + t0 * (ty - fy)
        y1 = fy + t1 * (ty - fy)
        min(y0, y1) <= uy + height and max(y0, y1) >= uy - height
    end
  end

  # The side of a square of the unit index (`index/1`).
  @square 32.0
  # Slack added to the widest unit's reach, so a unit on a square's edge is never left out.
  @square_margin 1.0

  @doc """
  A square index of the zone's pass-through units (the `{spawn position, {unit id, creature id,
  trigger}}` entries of `Zone.Instance`'s `:inert_units`), for `near/4`: the entries by the
  #{trunc(@square)} m square of ground they stand in, and how far from a movement a unit can be
  crossed at all (the widest trigger's radius, a column's or a sphere's). It keeps the list it
  was built from, so it is never read for another one.
  """
  @spec index([tuple()]) :: map()
  def index(units) do
    widest =
      Enum.reduce(units, 0.0, fn {_position, {_unit_id, _creature_id, trigger}}, widest ->
        max(widest, trigger_radius(trigger))
      end)

    %{
      units: units,
      squares:
        units
        |> Enum.with_index()
        |> Enum.group_by(fn {{{x, _, z}, _unit}, _order} -> {square(x), square(z)} end),
      reach: widest + @square_margin
    }
  end

  defp trigger_radius({:sphere, radius}), do: radius / 1
  defp trigger_radius({radius, _height}), do: radius / 1

  defp square(v), do: floor(v / @square)

  @doc """
  The entries of `units` that the movement from `from` to `to` can cross, in the list's order:
  those of the squares about the movement's two ends, widened by the index's reach. A unit is
  crossed only within its trigger's radius sideways of the movement (`crossed?/5`, and a sphere's
  distance from it), so every unit left out is one no test would find crossed. With no index, or
  an index built from another list, all of `units`.
  """
  @spec near(map() | nil, [tuple()], tuple(), tuple()) :: [tuple()]
  def near(%{units: indexed, squares: squares, reach: reach}, units, {x1, _, z1}, {x2, _, z2})
      when indexed === units do
    xs = square(min(x1, x2) - reach)..square(max(x1, x2) + reach)//1
    zs = square(min(z1, z2) - reach)..square(max(z1, z2) + reach)//1

    found =
      if Range.size(xs) * Range.size(zs) > map_size(squares) do
        # A movement across much of the map (a relocation): fewer squares hold units than its box covers.
        for {_square, entries} <- squares, entry <- entries, do: entry
      else
        for x <- xs, z <- zs, entry <- Map.get(squares, {x, z}, []), do: entry
      end

    found |> List.keysort(1) |> Enum.map(&elem(&1, 0))
  end

  def near(_index, units, _from, _to), do: units

  @doc "Start of the movement segment, or the destination alone for a relocation."
  @spec movement_start(tuple(), tuple()) :: tuple()
  def movement_start(from, to), do: if(distance(from, to) > @max_step, do: to, else: from)

  # The part {t0, t1} of the segment `offset + t * delta` (t in 0..1, horizontal x and z
  # relative to the unit) within `radius` of the unit, or nil.
  defp horizontal_span({ox, oz}, {dx, dz}, radius) do
    a = dx * dx + dz * dz
    c = ox * ox + oz * oz - radius * radius

    if a == 0 do
      # No horizontal movement (standing, or jumping straight up): all of it or none.
      if c <= 0, do: {0.0, 1.0}
    else
      b = 2 * (ox * dx + oz * dz)
      disc = b * b - 4 * a * c

      if disc >= 0 do
        root = :math.sqrt(disc)
        t0 = max((-b - root) / (2 * a), 0.0)
        t1 = min((-b + root) / (2 * a), 1.0)
        if t0 <= t1, do: {t0, t1}
      end
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
