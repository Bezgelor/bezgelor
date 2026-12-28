defmodule BezgelorData.StandingAuras do
  @moduledoc """
  Units that carry an aura for as long as they stand: a Spell4 of the Aura cast method that never ends, whose telegraph
  and visual lie round the unit for everybody who sees it, also for a player who comes long after the unit was there.
  A script can end it (`over/2`); the unit has it again when it comes back.

  The client tables hold the aura, but no column of Creature2 names it. Each entry says what links the two.

  `BezgelorProtocol.CreatureView` shows the aura with the unit, `BezgelorWorld.Zone.Hazards` strikes the players and
  player-owned units in one that harms, `BezgelorWorld.Zone.AirCircles` gives a swimmer in one its air. All name it by `cast_id/1`: to the client it is one cast that stays open.
  """

  import Bitwise

  @auras %{
    # Soulrot Canister ("Wilderrun - 2 - Q7907 - Soulrot Survivor - Soulrot Canister"): 69079 "Q7907 - Damage Aura", in the
    # client's texts "Soulrot Mist": a circle of 5 m (TelegraphDamage 10876), purple mist (VisualEffect 34137) and damage
    # every 500 ms. The canister's archived page lists it (https://datacube.nexus/#/creatures/12580). A retail recording shows
    # the red circle and the mist round every canister: https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1641 (GitHub #3644).
    38_434 => 69_079,
    # Tank of Compressed Air ("Q4528 - Tank of Compressed Air - Tremor Ridge"): 80551 "Permanent Breath - Aura", in the
    # client's texts "Breathable Air Bubbles": a circle of 5 m (TelegraphDamage 15296) and 0.8 off BreathDecay. Two retail
    # recordings show the green circle round every tank, the buff's icon in it and the breath coming back:
    # https://www.youtube.com/watch?v=VULJ704FuK4&t=1475 and https://www.youtube.com/watch?v=46Jcn6LOS1M&t=3950 (GitHub #3466).
    17_014 => 80_551,
    # The frozen animals of "Thawing Out the Wildlife" (5061): Warm-Weather Jabbit, Pumera, Girrok and Razortail. 28262
    # "Deep Freeze", in the client's texts "This creature is frozen in suspended animation.": its one row is the block of ice.
    # Nothing in Creature2 names it, the Aurin Frost Melter (28356) does: its target must be under 28262 (Prerequisite 7900),
    # and the client asks that itself before it sends the cast. A retail recording shows every animal in the ice with the
    # aura's icon at its frame: https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130 (GitHub #1236).
    19_950 => 28_262,
    19_968 => 28_262,
    19_969 => 28_262,
    19_970 => 28_262
  }

  # Cast ids count up from 1 (`BezgelorWorld.Spell.Caster`); a unit id is unique and below this bit for a creature.
  @cast_bit 0x8000_0000

  @doc "Every entry: `%{creature_id => spell4_id}`."
  @spec all() :: %{pos_integer() => pos_integer()}
  def all, do: @auras

  @doc "The Spell4 id of the aura a Creature2 carries, or nil."
  @spec get(non_neg_integer() | nil) :: pos_integer() | nil
  def get(creature_id), do: Map.get(@auras, creature_id)

  @doc """
  The Spell4 id of the aura a creature (its state in the zone) carries now: nil for one that has none, is dead, or lost it
  (`over/2`).
  """
  @spec worn(map()) :: pos_integer() | nil
  def worn(%{ai: %{state: :dead}}), do: nil
  def worn(%{standing_aura_over: true}), do: nil
  def worn(%{entity: entity}), do: get(Map.get(entity, :creature_id))
  def worn(_creature_state), do: nil

  @doc "The creature without its standing aura `spell4_id` until it comes back; as it is when it does not carry that one."
  @spec over(map(), pos_integer()) :: map()
  def over(creature_state, spell4_id) do
    if worn(creature_state) == spell4_id,
      do: Map.put(creature_state, :standing_aura_over, true),
      else: creature_state
  end

  @doc "The server's id of the cast that is the standing aura of unit `guid`."
  @spec cast_id(non_neg_integer()) :: pos_integer()
  def cast_id(guid), do: @cast_bit ||| (guid &&& 0x7FFF_FFFF)
end
