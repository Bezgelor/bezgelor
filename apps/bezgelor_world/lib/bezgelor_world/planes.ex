defmodule BezgelorWorld.Planes do
  @moduledoc """
  Which units share a plane: the world (1) and the Void (4), Void Slip's (GitHub #1039).

  A ChangePlane aura (Spell4Effects type 133, `Spell.AuraEffects`) says in which planes its holder is seen and which
  it sees, as bit masks; without one a unit is in plane 1 and sees plane 1. Between a player and a creature, either way
  round, one rule holds: what the one does reaches the other, and the one sees the other, only when a plane the first
  sees is one the second is seen in (`sees?/2`). So a player in the Void (4, 4) and an ordinary creature (1, 1) neither
  see nor reach each other, and a creature a spell has added to the Void (79236 "Add Boss to Void": 5, 5) goes on as
  before.

  Players among themselves are not asked (`reaches?/2`), nor is what belongs to a player: its pets and bots, its traps
  and the creatures it summoned are in every plane. So are doors, lifts, vehicles and housing, which a player stands on,
  passes through or sits in.

  Only a creature is hidden: what is alive, can fight or be spoken to. Any other unit (`thing?/1`) is seen in every
  plane, for with a wall, a cage or a floor gone from the client a player would walk through it or fall. It can be used
  and hit from the Void, but sees only its own planes, so what it does to a player (a hazard, a bomb) does not reach one
  there.

  Designed, docs/design/designed-values.md, "The Void and creatures".
  """

  import Bitwise

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  @type planes :: {non_neg_integer(), non_neg_integer()}

  @world {1, 1}
  @everywhere {0xFF, 0xFF}

  # NexusForever EntityType: Vehicle, Door, Mount, Platform, Plug, Residence, StructuredPlug, Pet, DestructibleDoor,
  # SimpleCollidable, HousingMannequin, HousingHarvestPlug, HousingPlant.
  @bodies [3, 4, 7, 11, 15, 16, 17, 24, 30, 32, 33, 34, 35]

  # The entity types a creature comes in: NonPlayer, Simple, AiTurret.
  @creature_types [0, 10, 13]
  # Creature2 unitRaceId of what has no life: none, and the six UnitRace rows without a sound for drawing aggro.
  @lifeless_races [0, 37, 40, 268, 269, 270, 293]
  # Creature2ArcheType of an object.
  @object_archetype 29
  # Creature2 uiFlags objects have: any one of them will do. (0x20 hides the nameplate, Zone.SceneProps.)
  @object_ui_flags 0x202F
  # Things whose row does not say so: an energy field of the Grim Slave Pen, Grancor's Cage and an attack ship (a living
  # race), and what holds a player until it is destroyed: the Tether Anchors, Limbo Infomatrix's Intestinal Wall and
  # Kuralak's Pulsating Cocoon.
  @named_things [17_931, 46_289, 36_051, 33_916, 58_782, 48_283, 53_535]

  @doc "The planes of a unit no aura has moved."
  @spec world() :: planes()
  def world, do: @world

  @doc "Does who sees `viewer`'s planes see a unit that is in `unit`'s (`{seen_in, sees}` both)?"
  @spec sees?(planes(), planes()) :: boolean()
  def sees?({_, sees}, {seen_in, _}), do: (sees &&& seen_in) != 0

  @doc """
  The planes of a creature of the zone: every plane for what belongs to a player or carries one, else its auras'. A
  thing (`thing?/1`) is seen in every plane and sees its auras'.
  """
  @spec of_creature(map()) :: planes()
  def of_creature(creature_state) do
    {seen_in, sees} = own(creature_state)
    if seen_in != 0xFF and thing?(creature_state), do: {0xFF, sees}, else: {seen_in, sees}
  end

  @doc "`of_creature/1` for a question of what the creature sees: without a look at whether it is a thing."
  @spec own(map()) :: planes()
  def own(creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    if Map.get(spawn_def, :entity_type) in @bodies or Map.has_key?(creature_state, :platform) or
         players?(spawn_def),
       do: @everywhere,
       else: Auras.planes(Map.get(creature_state, :auras) || %{})
  end

  @doc "Does who sees `viewer`'s planes see this creature of the zone?"
  @spec shows?(planes(), map()) :: boolean()
  def shows?(viewer, creature_state),
    do: sees?(viewer, own(creature_state)) or thing?(creature_state)

  @doc """
  Is a unit of the zone a thing, not a creature? A door (one a script opens and shuts too); a scene's prop and a body
  (`Zone.SceneProps`); the anchor a Tether placed, whichever row it has (`Zone.TetherAnchors`); a unit of an entity type no creature has; and by its Creature2 row one without a living race,
  unless it is neither an object by its archetype nor shown as one (a Freebot, a vendor's bot). A unit without a row is a
  creature.
  """
  @spec thing?(map()) :: boolean()
  def thing?(creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    cond do
      Map.has_key?(creature_state, :door_open) -> true
      Map.has_key?(spawn_def, :ore_wurm) -> false
      spawn_def[:scene_prop] == true or spawn_def[:corpse] == true -> true
      Map.has_key?(spawn_def, :tether_anchor) -> true
      (spawn_def[:entity_type] || 0) not in @creature_types -> true
      true -> creature_state |> Map.get(:entity) |> creature_id() |> thing_row?()
    end
  end

  defp creature_id(%{creature_id: id}), do: id
  defp creature_id(_entity), do: nil

  defp thing_row?(id) when id in @named_things, do: true

  defp thing_row?(id) when is_integer(id) do
    case Store.get(:creatures, id) do
      {:ok, %{race_id: race, archetype_id: archetype, creation_type: type}} ->
        type not in @creature_types or
          (race in @lifeless_races and (archetype == @object_archetype or shown_as_object?(id)))

      _ ->
        false
    end
  end

  defp thing_row?(_id), do: false

  defp shown_as_object?(id) do
    case Store.get_creature_full(id) do
      {:ok, %{uiFlags: flags}} -> (flags &&& @object_ui_flags) != 0
      _ -> false
    end
  end

  # A pet or bot (Zone.Pets), a trap (Zone.Traps), a summoned creature (Zone.Summons), a ground cast's unit
  # (Spell.FieldUnit) or a dropped weapon (Zone.SubdueHooks) of a player.
  defp players?(spawn_def) do
    match?(%{pet: %{owner: _}}, spawn_def) or
      Enum.any?([:trap, :summon, :field_unit, :owner], &EntityId.player?(Map.get(spawn_def, &1)))
  end

  @doc """
  Does what unit `caster` does reach unit `target` (`Spell.Unit` maps; a unit without `:planes` is in the world)?
  Asked of a player and a creature only, either way round.
  """
  @spec reaches?(map(), map()) :: boolean()
  def reaches?(%{type: a} = caster, %{type: b} = target)
      when (a == :player and b == :creature) or (a == :creature and b == :player),
      do: sees?(of_unit(caster), of_unit(target))

  def reaches?(_caster, _target), do: true

  defp of_unit(unit), do: Map.get(unit, :planes) || @world

  @doc "The spell pipeline's `world` (`Spell.Caster`) without the units that what `caster` does cannot reach."
  @spec reachable(map(), map()) :: map()
  def reachable(world, caster) do
    keep = &reaches?(caster, &1)

    world
    |> wrap(:units_near, fn near -> fn at, radius -> Enum.filter(near.(at, radius), keep) end end)
    |> wrap(:units_near_where, fn near ->
      fn at, radius, wanted? -> Enum.filter(near.(at, radius, wanted?), keep) end
    end)
    |> wrap(:players, fn players -> fn -> Enum.filter(players.(), keep) end end)
    |> wrap(:unit, fn lookup ->
      fn guid ->
        case lookup.(guid) do
          %{} = unit -> if keep.(unit), do: unit
          other -> other
        end
      end
    end)
  end

  defp wrap(world, key, fun) do
    case world do
      %{^key => f} when is_function(f) -> Map.put(world, key, fun.(f))
      _ -> world
    end
  end
end
