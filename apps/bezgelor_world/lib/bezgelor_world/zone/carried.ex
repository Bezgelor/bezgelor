defmodule BezgelorWorld.Zone.Carried do
  @moduledoc """
  A player's use of a unit in water is not cancelled by movement while the player is carried by
  the water (designed; docs/design/designed-values.md, "A unit use in water is not cancelled by
  movement while the player is carried").

  The Control Panel into the Wreck of the Novus (Creature2 35175) stands under water. Its
  activate spell 38995 has a 2 s bar and Spell4 propertyFlags 0x200 (Stationary), so movement
  past the first second and past 1 m cancels it (`Spell.Caster.grace_moved/3`); a player carried
  by water drifts further than that, so the press nearly always died.

  The rule keeps a Stationary cast that is a use of a unit (`activate_unit` in the pending cast
  is an id) and a single cast; an ability, an item, a mount or a channel never follows it, in or
  out of a fight. All four conditions must hold, and everything else stays as it is:

    1. the zone knows the player as swimming (`info[:swim]`, `Zone.Breath.mode/4`), in water: the
       map has the point under water (`BezgelorData.Water.depth/2` is `{:ok, d}` with d > 0), or it
       knows none there (`:unknown`) and the unit is one that stands in water which is a prop
       (`@in_prop_water`);
    2. the last StateFlags the client sent (`info[:move_state]`, from SetState) are known and
       have no Move bit (0x02, NexusForever StateFlags.Move). Not known counts as today;
    3. the player is still within the use range of THAT unit: 3D distance <=
       `Zone.ReachLog.reach(:activate, creature_id) + Zone.ReachLog.slack()` (5 m + 1 m for the
       panel);
    4. the unit still exists.
  """

  import Bitwise

  alias BezgelorData.Water
  alias BezgelorWorld.Zone.{Creatures, ReachLog}

  # NexusForever StateFlags.Move.
  @move 0x02

  # Units that stand in water the map does not have, because it is a prop: the Control Panel
  # into the Wreck of the Novus (its map areas hold no water surface).
  @in_prop_water [35_175]

  @doc """
  Whether a use of unit `unit_id` should be kept through movement: the player is carried by water
  and still within reach of the unit. `state` is the zone's, after the movement; `depth` says how
  deep a point is (`BezgelorData.Water.depth/2`).
  """
  @spec carried?(
          map(),
          non_neg_integer(),
          non_neg_integer(),
          (non_neg_integer(), tuple() -> {:ok, float()} | :unknown)
        ) :: boolean()
  def carried?(state, guid, unit_id, depth \\ &Water.depth/2) do
    with %{swim: _, move_state: flags} when is_integer(flags) and band(flags, @move) == 0 <-
           Map.get(state.player_info, guid),
         %{position: {_, _, _} = from} <- Map.get(state.entities, guid),
         %{entity: %{creature_id: creature_id, position: {_, _, _} = at}}
         when is_integer(creature_id) <-
           Creatures.get(state.zone_creatures, unit_id, System.monotonic_time(:millisecond)),
         true <- distance(from, at) <= ReachLog.reach(:activate, creature_id) + ReachLog.slack() do
      in_water?(depth.(Map.get(state, :zone_id), from), creature_id)
    else
      _ -> false
    end
  end

  defp in_water?({:ok, metres}, _creature_id), do: metres > 0
  defp in_water?(:unknown, creature_id), do: creature_id in @in_prop_water

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
