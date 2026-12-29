defmodule BezgelorWorld.Planes do
  @moduledoc """
  The planes a unit is in: the world (mask 1) and the Void (mask 4), GitHub #1039.

  A unit's planes are `{seen_in, sees}`, the two masks of a ChangePlane row (Spell4 effect 133): Void Slip's rows have 4
  and 4, "[Dungeon] Generic - Add Boss to Void" (79236) 5 and 5, and a unit under no such aura is in plane 1 and sees
  plane 1. One rule reads them, `reach?/2`: `from` sees `to` when a plane `from` sees is one `to` is seen in. It says

    * which units a player's client is shown (`Zone.Instance`: the creature view and the pairs of `Zone.PlayerViews`).
      The server has to do it: the client keeps the first mask of ServerPlaneVisibility (0x0172) and never reads it
      (written to +0x6754), and reads the second (+0x6758) only for prerequisite type 232, the Void's sky;
    * which units a cast, a missile or a creature's attention can reach (`Spell.Caster`, `Sight`, `Zone.CreatureCombat`).
      An aura that is on a unit already goes on ticking.

  What has no plane of its own: a player's pet is where its owner is (`:owner_planes` of its state), and everything
  that is not a fighting unit (doors, clickables, harvest nodes, platforms, the units that stand for a prop of the map,
  a cast's field unit) is in every plane. A door or a lift taken from the client would leave the map's own prop, or
  nothing underfoot. Both are guesses (docs/design/designed-values.md, "The planes of the Void").
  """

  import Bitwise

  alias BezgelorWorld.Spell.Auras

  @type planes :: {non_neg_integer(), non_neg_integer()}

  @world {1, 1}
  @void {4, 4}
  @every {0xFF, 0xFF}

  # NexusForever's EntityType: NonPlayer and AiTurret, the types of the units that live and fight.
  @living [0, 13]

  @doc "The planes of a unit under no ChangePlane aura."
  @spec world() :: planes()
  def world, do: @world

  @doc "The Void's."
  @spec void() :: planes()
  def void, do: @void

  @doc "Does a unit in planes `from` see, and so reach, one in planes `to`?"
  @spec reach?(planes(), planes()) :: boolean()
  def reach?({_, sees}, {seen_in, _}), do: band(sees, seen_in) != 0

  @doc "The same for two `Spell.Unit` snapshots (`:planes`, the world's when absent). A unit always reaches itself."
  @spec unit_reaches?(map(), map()) :: boolean()
  def unit_reaches?(%{guid: guid}, %{guid: guid}), do: true
  def unit_reaches?(from, to), do: reach?(of_unit(from), of_unit(to))

  @doc "The planes a `Spell.Unit` snapshot carries."
  @spec of_unit(map()) :: planes()
  def of_unit(unit), do: Map.get(unit, :planes, @world)

  @doc "The planes of a creature, from its zone state."
  @spec of_creature(map()) :: planes()
  def of_creature(%{owner_planes: planes}), do: planes

  def of_creature(%{auras: auras} = creature) when map_size(auras) > 0 do
    case Auras.planes(auras) do
      @world -> standing(creature)
      planes -> planes
    end
  end

  def of_creature(creature), do: standing(creature)

  defp standing(%{platform: _}), do: @every

  defp standing(%{spawn_def: %{active_prop_id: prop}}) when is_integer(prop) and prop > 0,
    do: @every

  defp standing(%{spawn_def: %{field_unit: field}}) when field != nil, do: @every

  defp standing(%{spawn_def: %{entity_type: type}}) when is_integer(type) and type not in @living,
    do: @every

  defp standing(_creature), do: @world
end
