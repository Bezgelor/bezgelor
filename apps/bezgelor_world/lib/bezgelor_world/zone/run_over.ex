defmodule BezgelorWorld.Zone.RunOver do
  @moduledoc """
  Vehicles that run creatures over: the Corpse Rider hoverbikes of "Road Kill" (Quest2 5535 Exile, 24340; 5722
  Dominion, 46129) and of the challenge Road Rage (263), as three recordings of the retail game show them.

  A player who gets on one has that bike for their own (`Zone.Instance` `ride_parked/3`), with its own health and a bar of
  two buttons (`Zone.Mounts`). What the bike touches while it moves:

    * a creature of its `prey` is killed by the pilot's `kill` spell (38731 "Road Kill", twice the
      target's maximum health), and the bike is worn by its `wear` spell (45009 "Bike Damage", a tenth of its own).
      The kill counts for the quest as any kill does, and gives no loot and no experience (`run_over?/2`); the touch
      counts for the challenge whose target is `counts`.
      One that is running home is left alone: nothing can hurt it (`Zone.Creatures.refusal/1`);
    * a `pickup` (46219 "Health Boost") fills the bike's health, with a heart that bursts over it, and is used up.

  The client's telegraph under the bike belongs to its aura (30831 "Carmageddon Aura"), whose only working row is a
  RavelSignal to retail's quest script: the touch is worked out here. Its circle has a radius of 1 m (TelegraphDamage
  8915) round the bike's own hit radius (1.2 m); a creature is touched when its hit radius meets it. The bike is
  followed along the line it moved, as a speed pad is (`Zone.SpeedPads.crossed_sphere?/4`); of a step longer than 40 m
  (`longest_step`) only the end counts.

  Turbocharge 30761, its first button, is a dash of 30 m that the client makes by itself: of its way the server takes the
  start and the end. It hits all at once (`hit/5`): what stood in the cone before the bike at the cast (Spell4AoeTargetConstraints 302:
  30 degrees, 30 m, 30 units) is run over 300 ms later, the delay of the spell's RavelSignal row
  (`BezgelorWorld.Scripts.RoadKill.Turbocharge`). Two recordings show it: the numbers come together 0.2 s after the
  strip, over zombies still ahead of the bike and over those behind it.

  Cost: one map lookup for each move of a player who does not ride such a vehicle. For a rider the units of the six
  creatures that matter are looked at, by the zone's list of units for each creature (some 225 in Whitevale's world, not
  its 28,000): where each is now, and its distance from the step, 0.4 ms together.

  `area` is the subzone the vehicle may be used in; `BezgelorWorld.Scripts.RoadKill` takes the rider off outside it.
  Another vehicle of this kind is another record here, with its bar and its health in `Zone.Mounts`.
  docs/design/designed-values.md, "Road Kill (5535, 5722) and Road Rage (263)".
  """

  alias BezgelorCore.AI
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, PlayerChallenges, SpeedPads}

  # (`prey`: TargetGroup 2539, the Squirg Zombies of both quests and of the challenge. `wear_share`: what `wear` takes, of
  # the vehicle's maximum health.)
  @corpse_rider %{
    aura: 30_831,
    prey: [24_039, 24_040, 24_041, 24_042, 54_033],
    wear_share: 0.1,
    kill: 38_731,
    wear: 45_009,
    counts: 30_768,
    pickups: [46_219],
    reach: 2.2,
    # (30 m, and what the bike rolled on before the client reports again)
    longest_step: 40.0
  }

  @vehicles %{
    24_340 => Map.put(@corpse_rider, :area, 1252),
    46_129 => Map.put(@corpse_rider, :area, 1250)
  }

  @pickups @vehicles |> Map.values() |> Enum.flat_map(& &1.pickups) |> Enum.uniq()

  # A creature that was hit dies a moment later, when the spell lands: until then, or if it lives, not again for this long.
  @again_ms 1_000

  @doc "Is `creature_id` (of a mount, nil for none) such a vehicle?"
  @spec vehicle?(non_neg_integer() | nil) :: boolean()
  def vehicle?(creature_id), do: is_map_key(@vehicles, creature_id)

  @doc "The subzone (WorldZone) that vehicle `creature_id` belongs in, or nil."
  @spec area(non_neg_integer() | nil) :: pos_integer() | nil
  def area(creature_id), do: get_in(@vehicles, [creature_id, :area])

  @doc "The spell the rider of vehicle `creature_id` is under for the ride, or nil: its telegraph is the circle the client draws under it."
  @spec aura(non_neg_integer() | nil) :: pos_integer() | nil
  def aura(creature_id), do: get_in(@vehicles, [creature_id, :aura])

  @doc """
  The pickups that the player with zone info `info` does not see: all of them, but for the rider of such a vehicle. Their
  visibility prerequisite (18663) names the riders of the two bikes; the client does not apply it by itself, and a
  recording shows a heart go as the rider gets off.
  """
  @spec hidden(Creatures.t(), map() | nil) :: MapSet.t(non_neg_integer())
  def hidden(creatures, info) do
    case info do
      %{mount: %{creature_id: id}} when is_map_key(@vehicles, id) ->
        MapSet.new()

      _ ->
        units = Creatures.units_by_creature(creatures)
        for id <- @pickups, {unit, true} <- Map.get(units, id, %{}), into: MapSet.new(), do: unit
    end
  end

  @doc """
  Was the creature (its state in the zone) run over just now? Such a death gives no loot and no experience (`Zone.Loot`):
  two recordings show neither in the chat for the first seven and seventeen zombies. The quest counts it all the same.
  """
  @spec run_over?(map() | nil, integer()) :: boolean()
  def run_over?(%{run_over_at: at}, now), do: now - at < @again_ms
  def run_over?(_creature, _now), do: false

  @doc """
  Player `guid` moved from `from` to `to`: what its vehicle touched on the way, nearest to the start first. `effect` is
  the zone's `script_effect/2`. Nothing for a player on foot or on any other mount.
  """
  @spec moved(map(), non_neg_integer(), tuple(), tuple(), integer(), (map(), tuple() -> map())) ::
          map()
  def moved(state, guid, from, to, now, effect) do
    case state.player_info[guid] do
      %{mount: %{creature_id: creature_id} = mount} when is_map_key(@vehicles, creature_id) and not is_map_key(mount, :worn_out) ->
        vehicle = @vehicles[creature_id]

        recent =
          mount |> Map.get(:touched, %{}) |> Map.filter(fn {_, at} -> now - at < @again_ms end)

        state.zone_creatures
        |> touched(vehicle, start(vehicle, from, to), to, now)
        |> Enum.reject(fn {_, unit, _} -> is_map_key(recent, unit) end)
        |> last_health(vehicle, mount)
        |> Enum.reduce(state, &touch(&2, guid, vehicle, &1, now, effect))

      _ ->
        state
    end
  end

  @doc """
  Player `guid`'s vehicle hits `units` (guids, in the order they are hit) at once: those it can run over, but for what it
  touched already. Nothing for a player who does not ride such a vehicle.
  """
  @spec hit(map(), non_neg_integer(), [non_neg_integer()], integer(), (map(), tuple() -> map())) :: map()
  def hit(state, guid, units, now, effect) do
    case state.player_info[guid] do
      %{mount: %{creature_id: creature_id} = mount} when is_map_key(@vehicles, creature_id) and not is_map_key(mount, :worn_out) ->
        vehicle = @vehicles[creature_id]
        recent = Map.get(mount, :touched, %{})

        touched =
          for unit <- Enum.uniq(units),
              now - Map.get(recent, unit, now - @again_ms) >= @again_ms,
              %{entity: %{creature_id: id}} = creature <- [Creatures.get(state.zone_creatures, unit, now)],
              id in vehicle.prey and touchable?(:prey, creature) do
            {0, unit, :prey}
          end
          |> last_health(vehicle, mount)

        last = if worn_out?(touched, vehicle, mount), do: List.last(touched)

        # (the wear is what the rider casts on themselves)
        waits = fn
          state, {:player_cast, ^guid, %{target_id: ^guid} = wear} -> worn_out(state, guid, wear)
          state, action -> effect.(state, action)
        end

        Enum.reduce(touched, state, &touch(&2, guid, vehicle, &1, now, if(&1 == last, do: waits, else: effect)))

      _ ->
        state
    end
  end

  # The zone learns where a dash ended only when it is over, and a rider who is set down before that is set down where it
  # began. So the wear that takes the vehicle's last health waits for the dash's end; it runs over nothing more until then.
  @dash_end_ms 500

  defp worn_out(state, guid, wear) do
    ride = state.player_info[guid].mount
    Process.send_after(self(), {:worn_out, guid, ride.guid, wear}, @dash_end_ms)
    put_in(state.player_info[guid].mount, Map.put(ride, :worn_out, true))
  end

  @doc """
  The dash that took the last health of player `guid`'s vehicle is over, and its last wear lands now. A vehicle that was
  healed in the meantime, by more than that costs, rides on and runs over things again.
  """
  @spec dash_over(map(), non_neg_integer()) :: map()
  def dash_over(state, guid) do
    case state.player_info[guid] do
      %{mount: %{creature_id: creature_id, health: health, max_health: max} = mount} when is_map_key(@vehicles, creature_id) ->
        if health > wear(@vehicles[creature_id], max), do: put_in(state.player_info[guid].mount, Map.delete(mount, :worn_out)), else: state

      _ ->
        state
    end
  end

  # (`last_health/3` ends the list with the one that takes the last health)
  defp worn_out?(touched, vehicle, %{health: health, max_health: max}) when is_integer(max),
    do: health <= length(touched) * wear(vehicle, max)

  defp worn_out?(_touched, _vehicle, _mount), do: false

  defp wear(vehicle, max), do: trunc(max * vehicle.wear_share)

  # A longer step is no movement of the vehicle: only its end counts.
  defp start(%{longest_step: longest}, {x, y, z} = from, {tx, ty, tz} = to) do
    if :math.sqrt((tx - x) ** 2 + (ty - y) ** 2 + (tz - z) ** 2) <= longest, do: from, else: to
  end

  # The spells land after the step: a vehicle whose health the first ones take touches no more, or its rider, on foot by
  # then, would pay for the rest.
  defp last_health(touched, vehicle, %{health: health, max_health: max}) when is_integer(max) do
    wear = wear(vehicle, max)

    {touched, _left} =
      Enum.flat_map_reduce(touched, health, fn
        _, left when left <= 0 -> {:halt, left}
        {_, _, :pickup} = one, _left -> {[one], max}
        one, left -> {[one], left - wear}
      end)

    touched
  end

  defp last_health(touched, _vehicle, _mount), do: touched

  defp touched(creatures, vehicle, from, to, now) do
    units = Creatures.units_by_creature(creatures)

    touched =
      for {kind, ids} <- [prey: vehicle.prey, pickup: vehicle.pickups],
          id <- ids,
          reach = vehicle.reach + Unit.hit_radius(id),
          {unit, true} <- Map.get(units, id, %{}),
          %{entity: %{position: {x, _, z} = at}} = creature <- [
            Creatures.get(creatures, unit, now)
          ],
          touchable?(kind, creature),
          SpeedPads.crossed_sphere?(from, to, at, reach),
          do: {(x - elem(from, 0)) ** 2 + (z - elem(from, 2)) ** 2, unit, kind}

    Enum.sort(touched)
  end

  defp touchable?(kind, creature) do
    not AI.dead?(creature.ai) and not Map.get(creature, :despawned, false) and
      (kind == :pickup or Creatures.refusal(creature) == nil)
  end

  defp touch(state, guid, vehicle, {_, unit, kind}, now, effect) do
    case state.player_info[guid] do
      %{mount: %{} = mount} ->
        touched =
          mount |> Map.get(:touched, %{}) |> Map.filter(fn {_, at} -> now - at < @again_ms end)

        state =
          put_in(
            state.player_info[guid].mount,
            Map.put(mount, :touched, Map.put(touched, unit, now))
          )

        touch(kind, state, guid, vehicle, unit, effect)

      _ ->
        state
    end
  end

  defp touch(:pickup, state, guid, _vehicle, unit, effect),
    do: state |> effect.({:mend_vehicle, guid}) |> effect.({:despawn_unit, unit})

  defp touch(:prey, state, guid, vehicle, unit, effect) do
    marked = Creatures.update(state.zone_creatures, unit, &mark(&1, guid))

    %{state | zone_creatures: marked}
    |> effect.(
      {:player_cast, guid, %{spell4_id: vehicle.kill, target_id: unit, user_initiated: false}}
    )
    |> PlayerChallenges.ran_over(guid, vehicle.counts, effect)
    |> effect.(
      {:player_cast, guid, %{spell4_id: vehicle.wear, target_id: guid, user_initiated: false}}
    )
  end

  # One that another player hit first (`Zone.Loot`, `{player, group}`) pays as any kill of two players does.
  defp mark(%{tag: {other, _group}} = creature, guid) when other != guid, do: creature

  defp mark(creature, _guid),
    do: Map.put(creature, :run_over_at, System.monotonic_time(:millisecond))
end
