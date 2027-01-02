defmodule BezgelorData.CreatureAbilityKitsTest do
  @moduledoc """
  `creature_ability_kits.json` (`tools/ground_truth/creature_ability_kits.py`): abilities of
  hostile open-world creatures that `creature_abilities.json` does not list. A creature of a
  kit casts what others of its race, weapon and role are known to cast, and the record names
  them (`like`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.CreatureAbilities

  defp shipped(name, section \\ "creatures") do
    [:code.priv_dir(:bezgelor_data), "data", name]
    |> Path.join()
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!(section)
  end

  test "each record says where it is from" do
    kits = shipped("creature_ability_kits.json")
    assert map_size(kits) > 800

    for {id, rec} <- kits do
      assert rec["abilities"] != [] and Enum.all?(rec["abilities"], &is_integer/1), id

      case rec["source"] do
        "page" -> assert rec["provenance"] == "reference", id
        "kit" -> assert rec["provenance"] == "derived" and length(rec["abilities"]) <= 2, id
      end
    end
  end

  # The Dominion of the Temple of Osiric (Galeras): the Advance Scout, the Front Gunner, the Forward Dragoon, the Advance
  # Sharpshooter and the Field Commander. No page of Galeras was gathered, and too few of their kind share a spell for a
  # kit: they only swung. The archive's public copy has the abilities players saw of each.
  test "the Dominion at the Temple of Osiric has the abilities of the archive" do
    for {id, spells} <- [
          {23_773, [49_792]},
          {23_771, [51_828, 51_899]},
          {61_718, [49_792]},
          {61_719, [51_828, 51_899]},
          {61_759, [46_579, 46_984, 47_033]}
        ] do
      assert {id, CreatureAbilities.source(id), CreatureAbilities.spell_ids(id)} ==
               {id, :page, spells}
    end
  end

  test "a list of the archive's public copy names its record" do
    copied =
      for {id, %{"datacube" => record} = rec} <- shipped("creature_ability_kits.json"),
          do: {id, record, rec}

    assert length(copied) > 200

    for {id, record, rec} <- copied do
      assert is_integer(record) and rec["source"] == "page" and rec["provenance"] == "reference",
             id
    end
  end

  test "every spell of a kit is one two other creatures are known to cast" do
    known = shipped("creature_abilities.json")

    for {id, %{"source" => "kit"} = rec} <- shipped("creature_ability_kits.json"),
        spell <- rec["abilities"] do
      casters = Enum.filter(rec["like"], &(spell in known["#{&1}"]["abilities"]))
      assert length(casters) >= 2, "creature #{id}, spell #{spell}"
      assert Enum.all?(casters, &(known["#{&1}"]["source"] in ~w(ours both jabbithole))), id
    end
  end

  test "a spell held back from a creature is not on its list, and the reason says how much it takes" do
    kits = shipped("creature_ability_kits.json")
    held = shipped("creature_ability_kits.json", "held_back")
    assert map_size(held) > 100

    for {id, spells} <- held, {spell, why} <- spells do
      refute String.to_integer(spell) in (kits[id]["abilities"] || []),
             "creature #{id}, spell #{spell}"

      assert why =~
               ~r/^(one hit|a whole cast|a cast) takes \d+ % of the health at level \d+|^a cast and one of creature \d+ beside it take \d+ % |^the first 12 s take \d+ % of the health at level [1-6] in starting gear$/,
             id
    end
  end

  # Creature2 47076, Analyst Spector of Levian Bay, level 6: with either of its two abilities it took a new player's whole
  # health within 12 s. A Savannah Tracker (15756) keeps the lighter of its two.
  test "a creature a beginner meets loses what would kill them in starting gear" do
    held = shipped("creature_ability_kits.json", "held_back")
    assert Map.keys(held["47076"]) |> Enum.sort() == ["54827", "55119"]
    assert Enum.all?(Map.values(held["47076"]), &(&1 =~ "in starting gear"))
    assert CreatureAbilities.spell_ids(47_076) == []
    assert CreatureAbilities.spell_ids(15_756) == [54_827]
  end

  # The waves of Acrobatic Slam (46405), Boulder Dash (51827) and Belly Flop (45950) move outward
  # about as fast as a player runs: one who runs straight away at the first hit is struck more often than at any one place,
  # for 80.3 to 155 % of the health. The last five are ordinary creatures.
  test "no creature has a cast that keeps up with a player who runs for more than 80 % of the health" do
    held = shipped("creature_ability_kits.json", "held_back")

    runners = [
      {46_304, 51_827},
      {46_322, 46_405},
      {46_962, 46_405},
      {38_579, 46_405},
      {59_666, 46_405},
      {62_206, 46_405},
      {44_938, 45_950},
      {61_840, 45_950}
    ]

    for {id, spell} <- runners do
      refute spell in CreatureAbilities.spell_ids(id), "creature #{id}, spell #{spell}"
      assert held["#{id}"]["#{spell}"] =~ "from a player who runs along with it"
    end
  end

  # A creature with a list of its own does not wait for its neighbours' casts. A Palehusk Devil (35998) stands within 12 m
  # of 23 of the 39 places of the Palehusk Reaver (36001), a Ghostpyre Warden (62341) beside one of the two of Wawalo
  # the Firesworn (34148).
  test "a cast that kills together with one of a neighbour with a list of its own is held" do
    held = shipped("creature_ability_kits.json", "held_back")

    for {id, spell, beside} <- [{36_001, 54_299, 35_998}, {34_148, 56_073, 62_341}] do
      assert CreatureAbilities.spell_ids(id) == []
      assert held["#{id}"]["#{spell}"] =~ "a cast and one of creature #{beside} beside it"
      assert CreatureAbilities.source(beside) != :kit
    end
  end

  test "both files are read, and a creature in creature_abilities.json keeps that list" do
    for {id, rec} <- shipped("creature_abilities.json"),
        do: assert(CreatureAbilities.spell_ids(String.to_integer(id)) == rec["abilities"], id)

    # Creature2 2409, a boulderback of Algoroc with an archived page; 54901, a Corrupted Warden.
    assert CreatureAbilities.source(2409) == :jabbithole
    assert CreatureAbilities.source(54_901) == :kit
    assert CreatureAbilities.spell_ids(54_901) != []
  end

  # Spells whose damage comes at once, or whose snare lasts until the next one: Augmented Leap (58617, four phases that
  # hit the whole lane within 0.15 s: a same-level player's health), the level 50 bursts, two snares.
  test "no spell that kills in one cast, none whose crowd control never ends" do
    for {id, rec} <- shipped("creature_ability_kits.json"),
        spell <- [58617, 39430, 45117, 34050, 54817, 52718, 45218],
        do: refute(spell in rec["abilities"], "creature #{id}, spell #{spell}")
  end
end
