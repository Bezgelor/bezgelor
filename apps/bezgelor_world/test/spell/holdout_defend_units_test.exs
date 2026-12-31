defmodule BezgelorWorld.Spell.HoldoutDefendUnitsTest do
  @moduledoc """
  The units a Soldier holdout asks the player to protect can't be hurt by players,
  and don't turn on them (reports 83, 716, 1195, 1270: a stray area hit made an
  Injured Survivor attack the Soldier, and the holdout was lost).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.Foes

  # Northern Wilds holdout 33's Injured Survivor and Crimson Isle 1766's Dominion
  # Scientist: "Generic Soldier Faction - Friendly" 1086, neutral to both player factions.
  @survivor %{type: :creature, faction: 1086, creature_id: 13_142}
  @scientist %{type: :creature, faction: 1086, creature_id: 32_070}
  # Farside 2248's boss, the Tanglevine Hag, has "Defend" in its description but is of the
  # aggressive soldier faction 1084: a foe, left fightable.
  @hag %{type: :creature, faction: 1084, creature_id: 43_403}

  defp player(faction), do: %{type: :player, faction: faction, reputation: %{}}

  test "neither player faction can hurt a unit to be defended, nor it them" do
    for unit <- [@survivor, @scientist], faction <- [166, 167] do
      refute Faction.units_hostile?(player(faction), unit)
      refute Faction.units_hostile?(unit, player(faction))
    end
  end

  test "nor can a player's pet (an Engineer's bot), and the survivor does not turn on it" do
    pet = %{type: :creature, faction: 167, owner_guid: 0x2000_0001, reputation: %{}}
    refute Faction.units_hostile?(pet, @survivor)
    refute Faction.units_hostile?(@survivor, pet)
  end

  # Quest 3928's kill-or-use objective names holdout 33's survivors, so once a player can't
  # hurt them they would count as quest foes and be turned hostile.
  test "a unit to be defended is never turned into a quest foe" do
    refute Foes.turn?(player(167), @survivor)
  end

  test "the aggressive creature among them can still be fought" do
    assert Faction.units_hostile?(player(167), @hag)
  end

  test "a holdout's attacker can still be fought" do
    # Mission 156's Yeti boss.
    yeti = %{type: :creature, faction: 219, creature_id: 15_614}
    assert Faction.units_hostile?(player(167), yeti)
  end
end
