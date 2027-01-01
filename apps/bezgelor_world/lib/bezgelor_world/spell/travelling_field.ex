defmodule BezgelorWorld.Spell.TravellingField do
  @moduledoc """
  A field that moves: the Engineer's Electro-Drill (GitHub #2911).

  The ability (87977 and its tiers) proxies "Electro-Drill - Aura" (Spell4Base 63032: 87970, tiers 87991 to
  87998) at the caster. The client's tables make that spell a drill that runs along the ground:

    * its base has castMethod 10 (Aura) and a positional unit (`Spell.FieldUnit`), Creature2 67771 "Hostile
      Invisible Unit for Fields (0 hit radius) (Very Fast Move Updates)";
    * its ForcedMove row aims at the primary target, that unit: kind 3 (forward), 30 m (dataBits01 and 02),
      4000 ms (dataBits03). The ability's own telegraph (16374) is the lane it takes, from 1 m to 30 m ahead;
    * its area (TelegraphDamage 16373) is placed on the primary target (targetTypeFlags 0x2) for those 4000 ms;
    * its Proxy row aims at the units in that area (targetFlags 0x4) and casts the damage (87979) at each. The
      row has no tick, so a foe is hit once, when the drill reaches it.

  The area is looked at where the drill is, so this module only says where that is. How the zone looks is
  `Spell.Caster`'s (`send_field/9`).

  The drill goes over a ridge, but its damage is a cast of the Engineer's at the foe, a targeted hit like any other
  (`BezgelorWorld.Sight`): with the terrain between the Engineer and the foe it does not land.
  """

  import Bitwise

  alias BezgelorCore.Telegraph
  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.Spell.SupportEffects

  # Electro-Drill - Aura. Registered in the semantic registry (spell_effects.json, ForcedMove).
  @bases [63_032]

  @effect_forced_move 0x03
  @move_ahead 3
  @target_primary 0x02

  # The path is sampled this often (metres), well under the area's size, so nobody is passed over between two looks.
  @step 0.5
  # A caster this near the terrain stands on it, and the drill follows it; otherwise (a floor, a bridge) it keeps
  # the caster's height.
  @on_ground 2.0

  @type vec3 :: {float(), float(), float()}

  @doc "Is this spell a field that moves?"
  @spec travels?(map()) :: boolean()
  def travels?(%{base_spell_id: base}), do: base in @bases
  def travels?(_spell4), do: false

  @doc "How far the spell's field goes and in how long, `{metres, ms}` (its ForcedMove row), or nil."
  @spec travel(map()) :: {float(), pos_integer()} | nil
  def travel(%{id: spell4_id} = spell4) do
    if travels?(spell4) do
      Enum.find_value(Store.get_spell4_effects(spell4_id), fn row ->
        distance = SupportEffects.bits_to_float(Map.get(row, :dataBits02) || 0)
        ms = Map.get(row, :dataBits03) || 0

        if Map.get(row, :effectType) == @effect_forced_move and
             Map.get(row, :dataBits00) == @move_ahead and
             band(Map.get(row, :targetFlags) || 0, @target_primary) != 0 and distance > 0 and
             ms > 0,
           do: {distance, ms}
      end)
    end
  end

  @doc """
  Where the field is on its way from `from` along `yaw`: `[{ms since it set off, position}]`, without the start,
  ending where it stops. It follows the terrain of world `world_id` when `from` is on it.
  """
  @spec path({float(), pos_integer()}, vec3(), float(), non_neg_integer() | nil) :: [
          {pos_integer(), vec3()}
        ]
  def path({distance, ms}, from, yaw, world_id) do
    count = ceil(distance / @step)

    points =
      for i <- 1..count,
          do: Telegraph.point_for_telegraph(from, yaw + :math.pi() / 2, distance * i / count)

    points
    |> on_ground(from, world_id)
    |> Enum.with_index(1)
    |> Enum.map(fn {point, i} -> {round(ms * i / count), point} end)
  end

  defp on_ground(points, {x0, y0, z0}, world_id) do
    with map when is_binary(map) <- world_id && Terrain.map_name(world_id),
         [ground | heights] when is_number(ground) <-
           Terrain.heights(map, [{x0, z0} | for({x, _y, z} <- points, do: {x, z})]),
         true <- abs(y0 - ground) <= @on_ground do
      Enum.zip_with(points, heights, fn {x, y, z}, height -> {x, height || y, z} end)
    else
      _ -> points
    end
  end
end
