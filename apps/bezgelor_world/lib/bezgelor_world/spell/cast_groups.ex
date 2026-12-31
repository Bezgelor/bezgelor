defmodule BezgelorWorld.Spell.CastGroups do
  @moduledoc """
  The units some quest, path, event and item spells are for. The client casts a spell with a cast group
  (Spell4Base `targetGroupIdCastGroup`) only at a unit of that TargetGroup. Our extracted tables do not have the
  column yet, so the groups of the spells listed here are written down (derived: the client's tables, build 16042).
  They are those aimed at one unit (Spell4TargetMechanics `targetType` 1) that send it away, use it or keep it
  busy, take a share of its maximum health, change its side or open it to a Moment of Opportunity, and whose group
  names creatures. The Charge Retractor (40934), which flies the caster to a Charge Target, is listed as well.
  A challenge's ability has its own rule.
  The tool of a path mission that counts what it lands on (42385, `BezgelorData.Paths.counted_by_tool/0`) is listed too.
  """

  alias BezgelorData.Paths

  # Spell4 id => TargetGroup id.
  @groups %{
    # A share of maximum health taken (SapVital).
    26_477 => 1606,
    36_050 => 3936,
    # Sent away (DespawnUnit).
    24_501 => 2125,
    30_840 => 2593,
    34_626 => 3687,
    35_436 => 3699,
    35_865 => 3766,
    36_071 => 3794,
    36_679 => 3950,
    38_065 => 4066,
    38_083 => 4067,
    39_999 => 4529,
    41_780 => 4763,
    42_735 => 5506,
    43_117 => 5708,
    45_764 => 6525,
    46_055 => 3950,
    47_442 => 6967,
    69_084 => 8895,
    74_654 => 10_973,
    # Used or kept busy (Activate, SetBusy).
    32_541 => 3059,
    32_748 => 3123,
    39_908 => 3548,
    42_691 => 5456,
    # Counted by a path mission (the Probebots of "SWAT: Eyes and Ears Everywhere", 2424).
    42_385 => 5282,
    # Damage by a share of maximum health.
    8_298 => 890,
    26_967 => 5210,
    27_434 => 2738,
    27_648 => 2270,
    28_097 => 1984,
    28_785 => 2168,
    29_855 => 2423,
    30_193 => 2448,
    32_565 => 3102,
    33_961 => 3353,
    34_435 => 10_844,
    34_684 => 3570,
    34_695 => 4639,
    36_075 => 3832,
    36_328 => 4474,
    39_797 => 4437,
    40_175 => 4564,
    40_945 => 4713,
    40_999 => 4792,
    41_260 => 4912,
    41_337 => 10_323,
    41_664 => 5010,
    42_744 => 5516,
    43_269 => 5799,
    44_484 => 6264,
    48_329 => 6557,
    55_204 => 7964,
    64_944 => 8755,
    66_447 => 8755,
    75_774 => 11_116,
    75_933 => 12_137,
    # Another side (FactionSet).
    26_688 => 1704,
    36_212 => 3829,
    40_662 => 4646,
    41_663 => 5007,
    43_164 => 5751,
    # The caster flown to the unit (ForcedMove).
    40_934 => 4771,
    # A Moment of Opportunity.
    27_862 => 2279,
    29_949 => 2407,
    36_456 => 3880,
    42_891 => 5622,
    58_522 => 8192,
    75_094 => 10_888
  }

  @doc "Is `spell4_id` one of the listed spells?"
  @spec listed?(non_neg_integer()) :: boolean()
  def listed?(spell4_id), do: is_map_key(@groups, spell4_id)

  @doc "The listed spells and their TargetGroups."
  @spec groups() :: %{non_neg_integer() => non_neg_integer()}
  def groups, do: @groups

  @doc """
  May a player cast `spell4_id` at a unit of `creature_id` (nil for a player)? A spell that is not listed, and one whose
  group our tables do not have, asks nothing.
  """
  @spec allows?(non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def allows?(spell4_id, creature_id) do
    case Map.get(@groups, spell4_id) do
      nil ->
        true

      group ->
        units = Paths.target_group_creatures(group)
        units == [] or creature_id in units
    end
  end
end
