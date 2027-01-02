defmodule BezgelorWorld.Zone.ZoneAuras do
  @moduledoc """
  The auras a place itself gives: the low gravity and the space helmets of Farside, the Halon Ring and
  Palaver Point, and the low gravity of Fragment Zero's surface. A player there has them without anybody casting
  them, and loses them on leaving.

  **Which spells, and where.** The client's tables hold the spells and name no caster for them, and no
  world or zone row has a gravity or an atmosphere, so the server puts them on. Where a spell holds is
  read from its own row (`Spell4.prerequisiteIdTargetCast`, the same as its persistence prerequisite: a
  list of WorldZones it holds in or not in). Such a list says "not in Moragg's Vault" and not "in the
  Halon Ring", so each spell also has the zones its name and tooltip speak of (`auras/0`); the two
  together are the place (docs/design/designed-values.md, "Zone auras").

  **When.** `Zone.Instance` asks `missing/2` where the answer can change: a player joins the map (login,
  relog, a world change), the client reports another WorldZone or a teleport within the world names one, and a player wakes from death. An aura goes within 250 ms of the
  player leaving its place, on the check the zone runs for every aura that lasts on a condition
  (`Zone.PlayerAuras.check_persistence/3`, with `left?/2` for the zones above).

  A mission that has such auras on its whole map (Outpost M-13, the helmet of Fragment Zero) puts them on by its script.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.LiveEventAuras

  @farside 1421
  @halon_ring 1068
  @palaver_point 3519
  @fragment_zero 3180

  # Farside's open ground: the Farside Surface and the two landings at the Bio-Domes, the zones that the
  # row of Farside's helmet (Prerequisite 30088) names as airless. The low gravity's own row only leaves
  # out the hold of the Dustrunner (3016).
  @farside_surface [1412, 2086, 2087]

  # `{spell4_id, world_id, the WorldZones it holds in (with every zone inside them)}`.
  @auras [
    # EVA XR-51 (the space helmet), Farside Low Gravity.
    {34_329, @farside, @farside_surface},
    {32_477, @farside, @farside_surface},
    # EVA XR-51, Halon Ring Low Gravity, and in the Augmentation Control Room 68 the Halon Ring Gravity
    # that takes the low gravity back (four times a quarter).
    {72_576, @halon_ring, [866]},
    {51_514, @halon_ring, [866]},
    {45_404, @halon_ring, [2061]},
    # Palaver Point Low Gravity.
    {87_500, @palaver_point, [6016]},
    # Fragment Zero Low Gravity: the asteroid's surface (4620, with the landing 4619 inside it), not its three
    # closed wings (the Incubation Complex 4621, the Biomatics Chamber 4622, the Life-Overseer's Creche 4623).
    {77_905, @fragment_zero, [4620]}
  ]

  @zones Map.new(@auras, fn {spell, _world, zones} -> {spell, zones} end)

  @doc "The zone auras: `{spell4_id, world_id, world_zone_ids}`."
  @spec auras() :: [{pos_integer(), pos_integer(), [pos_integer()]}]
  def auras, do: @auras

  @doc "The zone auras a player of world `world_id` (its zone's `player_info`) should have now and has not."
  @spec missing(map() | nil, non_neg_integer()) :: [pos_integer()]
  def missing(%{character: character, caster: _} = info, world_id) do
    # As `Zone.Instance` gives it to the persistence check: the zone the client last reported.
    unit = %{world_zone_id: info[:world_zone_id] || Map.get(character, :world_zone_id)}

    case for({spell, ^world_id, zones} <- @auras, holds?(spell, zones, unit), do: spell) do
      [] -> []
      spells -> spells -- LiveEventAuras.on_or_coming(info)
    end
  end

  def missing(_info, _world_id), do: []

  @doc "Is `aura` a zone aura whose zones the holder (its spell unit) has left?"
  @spec left?(map(), map()) :: boolean()
  def left?(%{spell4_id: spell}, unit) when is_map_key(@zones, spell),
    do: not inside?(@zones[spell], unit)

  def left?(_aura, _unit), do: false

  @doc "Is `aura` one of the zone auras?"
  @spec zone_aura?(map()) :: boolean()
  def zone_aura?(aura), do: is_map_key(@zones, Map.get(aura, :spell4_id))

  defp holds?(spell, zones, unit) do
    inside?(zones, unit) and
      Prerequisite.met?(
        Map.get(Store.get_spell4_aura(spell), :prerequisiteIdTargetPersistence, 0),
        unit
      )
  end

  defp inside?(zones, unit), do: Enum.any?(zones, &Prerequisite.in_zone?(&1, unit))
end
