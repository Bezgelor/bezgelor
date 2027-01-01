defmodule BezgelorProtocol.StandingSpells do
  @moduledoc """
  Spells a creature wears from the moment it is created (`ServerEntityCreate`'s SpellInit list).

  The client asks for a spell on its target (here prerequisite 7900 of the melter, a type 15 prerequisite) before it
  lets the player cast the tool, and it shows the spell's lasting visual from the create packet. So the eight frozen
  animals of Whitevale ("Finding Frozen Fuzzies" 5367 and "Thawing Out the Wildlife" 5061) are created with Deep
  Freeze 28262 "Deep Freeze - Suspended Animation" (Spell4Effects 48594, a Fluff effect with no duration) on
  themselves. The cast id is derived from the unit's guid and never stored: no real cast reaches it (casts count up
  from 1), so it is the same for every viewer and after every respawn.

  The Everstar Grove's Elderoot Tendrils (52367) are created in their burrow the same way: 54551 "Elderoot Tendril
  Burrow" (Spell4Effects 129346, a Fluff effect with no duration), whose visual is the looping animation "Default_Cast_Burrow_Loop"
  of their own model. It is taken off as one strikes and put on again after (`BezgelorWorld.Zone.Hazards`, `surfaced/2`).
  """

  import Bitwise, only: [bor: 2, band: 2]

  # The frozen animals, the buried tendrils and their standing spell's effect: {spell4_id, spell4_effect_id}.
  @spells %{
    19_950 => {28_262, 48_594},
    19_968 => {28_262, 48_594},
    19_969 => {28_262, 48_594},
    19_970 => {28_262, 48_594},
    22_764 => {28_262, 48_594},
    22_765 => {28_262, 48_594},
    22_766 => {28_262, 48_594},
    22_767 => {28_262, 48_594},
    52_367 => {54_551, 129_346}
  }

  @doc "The spell a creature wears, `{spell4_id, effect_id}`, or nil."
  @spec of(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()} | nil
  def of(creature_id), do: Map.get(@spells, creature_id)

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
