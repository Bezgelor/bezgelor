defmodule BezgelorWorld.Script.EncounterOwnSpellTest do
  @moduledoc """
  Which encounters cast a spell on themselves whose DespawnUnit row is for the unit it was cast at (GitHub #1598):
  they keep the script flag `no_despawn_unit`, so their own spell does not take them out of the fight.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.EncounterSpec

  test "the bosses their own spell would send away" do
    kept =
      for {source, spec} <- EncounterSpec.load_instance_encounters(),
          EncounterSpec.outlives_own_spell?(spec),
          uniq: true,
          do: source

    # Devour Flesh 41010; Supercell 73285 and Annihilation Orb 53769; Frost Waves 62567; Unstable Vision 52776
    # (veteran); Fist of Vengeance 54914.
    assert Enum.sort(kept) == [
             "datascape.json#frostbringer_warlock",
             "datascape.json#guardian_air",
             "siege-of-tempest-refuge.json#sg-dominion-esper",
             "skullcano.json#tugga",
             "war-of-the-wilds.json#champion-dominion-esper_cc",
             "war-of-the-wilds.json#champion-exile-esper_cc"
           ]
  end

  test "a unit whose own spell is meant to end it still goes" do
    specs = EncounterSpec.load_instance_encounters()

    # A Magma Totem's Magma Plume and a Bomb-O-Tron's Explosion name the caster; Thunderfoot's Spore Cloud is a
    # passive helper that goes with its cloud.
    for source <- [
          "skullcano.json#tugga-totem",
          "skullcano.json#thunderfoot-spore",
          "protogames-academy.json#bomb-o-tron"
        ] do
      assert [_ | _] = found = for({^source, spec} <- specs, do: spec)
      refute Enum.any?(found, &EncounterSpec.outlives_own_spell?/1), source
    end
  end
end
