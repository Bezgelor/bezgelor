defmodule BezgelorProtocol.StandingSpells do
  @moduledoc """
  Spells a creature wears from the moment it is created (`ServerEntityCreate`'s SpellInit list).

  The client asks for a spell on its target (here prerequisite 7900 of the melter, a type 15 prerequisite) before it
  lets the player cast the tool, and it shows the spell's lasting visual from the create packet. So the eight frozen
  animals of Whitevale ("Finding Frozen Fuzzies" 5367 and "Thawing Out the Wildlife" 5061) are created with Deep
  Freeze 28262 "Deep Freeze - Suspended Animation" (Spell4Effects 48594, a Fluff effect with no duration) on
  themselves. The cast id is derived from the unit's guid and never stored: no real cast reaches it (casts count up
  from 1), so it is the same for every viewer and after every respawn.

  And the captives in the Mind of the Globellum ("Psychic Rescue in Progress" 9063 and 9122) with Psionic Bondage 70359
  (Spell4Effects 178395, a Fluff effect with no duration), whose visuals are a blue ghost's look and a pose
  (Spell4VisualGroup 16309). The quest's ability takes that very spell off the one it frees (SpellForceRemove, Spell4Effects
  178852 and 178858). In two retail recordings every captive has the look, also for a player who comes in long after:
  https://www.youtube.com/watch?v=QpPGjBrFrPQ&t=517 and https://www.youtube.com/watch?v=pELeR-F4CAE&t=1370 (GitHub #4073).
  A spell that takes a unit's standing spell off (`BezgelorWorld.Zone.Creatures.remove_auras/5`) ends it for everybody
  until the unit is back (`Creatures.thaw/2`). The animals' ice ends for the player who thaws them alone (`thaws?/1`).
  """

  import Bitwise, only: [bor: 2, band: 2]

  @deep_freeze 28_262
  @bondage {70_359, 178_395}

  # The units and their standing spell's effect: {spell4_id, spell4_effect_id}.
  @spells %{
    19_950 => {28_262, 48_594},
    19_968 => {28_262, 48_594},
    19_969 => {28_262, 48_594},
    19_970 => {28_262, 48_594},
    22_764 => {28_262, 48_594},
    22_765 => {28_262, 48_594},
    22_766 => {28_262, 48_594},
    22_767 => {28_262, 48_594},
    52_900 => @bondage,
    52_901 => @bondage,
    52_902 => @bondage,
    52_903 => @bondage,
    52_904 => @bondage,
    52_905 => @bondage,
    52_906 => @bondage,
    52_907 => @bondage,
    52_908 => @bondage,
    52_909 => @bondage,
    52_910 => @bondage,
    52_911 => @bondage
  }

  @doc "The spell a creature wears, `{spell4_id, effect_id}`, or nil."
  @spec of(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()} | nil
  def of(creature_id), do: Map.get(@spells, creature_id)

  @doc "Is the creature a frozen animal, whose ice ends for the player who thaws it alone (`BezgelorWorld.Zone.Thaw`)?"
  @spec thaws?(non_neg_integer()) :: boolean()
  def thaws?(creature_id), do: match?({@deep_freeze, _}, of(creature_id))

  @doc "The cast id of the standing spell on `guid`: a number no ordinary cast reaches."
  @spec cast_id(non_neg_integer()) :: non_neg_integer()
  def cast_id(guid), do: bor(0xF000_0000, band(guid, 0x0FFF_FFFF))

  @doc "The SpellInit entries of a creature's create, empty for any creature with no standing spell."
  @spec spell_inits(non_neg_integer(), non_neg_integer()) :: [map()]
  def spell_inits(creature_id, guid) do
    case of(creature_id) do
      {spell4_id, effect_id} ->
        cast = cast_id(guid)

        [
          %{
            caster_id: guid,
            target_id: guid,
            server_unique_id: cast,
            spell4_id: spell4_id,
            targets: [
              %{
                unit_id: guid,
                target_flags: 1,
                instance_count: 1,
                effects: [
                  %{spell4_effect_id: effect_id, effect_unique_id: cast, time_remaining: -1}
                ]
              }
            ]
          }
        ]

      nil ->
        []
    end
  end
end
