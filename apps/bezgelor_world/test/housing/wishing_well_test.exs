defmodule BezgelorWorld.Housing.WishingWellTest do
  @moduledoc """
  The Wishing Well (HousingPlugItem 213; #1020), pure: the unit the plug stands in its fountain, the client
  data the well's script names (its bar, its wishes, its units, letters and lines), what a wish's roll brings
  and the day's wish of a character. The well in a residence is in `PlugFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Housing.{Plugs, Wishes}
  alias BezgelorWorld.Scripts.Housing.WishingWell

  # Spell4EffectType ActionBarSet.
  @action_bar_set 23

  describe "the well" do
    test "the Wishing Well stands its well at eight places inside the fountain's rim, at every facing" do
      assert Data.name(Data.plug(213)) == "Wishing Well"

      for facing <- 0..3 do
        assert [%{kind: :wishing_well, creature_id: 39_042, places: places}] =
                 Plugs.prop_units(213, facing)

        assert length(places) == 8
      end

      wells = Plugs.prop_unit_spawns(7, 2, 213, 1, {1456.0, -714.75, 1488.0})
      assert length(wells) == 8

      # Around the fountain's centre (the prop's place: the plot's centre - 0.26, + 0.05), 5.5 m out,
      # 1 m up, every 45 degrees.
      {cx, cz} = {1455.74, 1488.05}

      angles =
        for well <- wells do
          assert %{entity_type: 0, display_info: 21_780, plain: true, creature_id: 39_042} = well
          assert well.housing == %{residence_id: 7, plot: 2, plug_id: 213, kind: :wishing_well}
          [x, y, z] = well.position
          assert_in_delta :math.sqrt((x - cx) ** 2 + (z - cz) ** 2), 5.5, 0.01
          assert_in_delta y, -713.75, 0.001
          :math.atan2(x - cx, z - cz)
        end

      steps =
        angles
        |> Enum.sort()
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [a, b] -> b - a end)

      for step <- steps, do: assert_in_delta(step, :math.pi() / 4, 0.01)

      # Wherever the player stands at the rim (6.2 m out at its narrowest, 8.3 m at its widest), a well
      # is within the use's 5 m.
      for r <- [6.6, 9.0], deg <- 0..355//5 do
        a = deg * :math.pi() / 180
        {px, pz} = {cx + r * :math.sin(a), cz + r * :math.cos(a)}

        nearest =
          wells
          |> Enum.map(fn %{position: [x, _, z]} -> :math.sqrt((x - px) ** 2 + (z - pz) ** 2) end)
          |> Enum.min()

        assert nearest <= 4.5,
               "#{r} m out at #{deg} degrees: the nearest well is #{nearest} m away"
      end
    end

    test "the well is a NonPlayer unit used with Activate (5 m), drawn as the invisible man" do
      {:ok, well} = Store.get_creature_full(WishingWell.well())
      assert well.spell4IdActivate00 == 116
      assert well.activateSpellMaxRange == 10.0
      assert Map.get(well, :CreationTypeEnum, 0) == 0
      assert {:ok, %{max_range: 5.0}} = Store.get(:spells, 116)

      # (InvisibleMan.m3, the plugs' other invisible units, with a hit radius of 1)
      assert {:ok, %{scale: 1.0, hitRadius: 1.0}} = Store.get(:creature_display_infos, 21_780)
    end

    test "the script binds the residences' world" do
      assert WishingWell.__script__().type == :map
      assert WishingWell.__script__().ids == [BezgelorWorld.Housing.world_id()]
    end
  end

  describe "the client data the script names" do
    test "the bar is ActionBarShortcutSet 369: Love, Riches, Fame and Cancel" do
      assert [%{effectType: @action_bar_set, dataBits00: 369}] =
               Enum.filter(
                 Store.get_spell4_effects(WishingWell.bar()),
                 &(&1.effectType == @action_bar_set)
               )

      buttons = for index <- 0..3, do: Store.action_bar_shortcut(369, index)
      assert buttons == [{6, 41_210}, {6, 41_214}, {6, 41_215}, {6, 71_488}]

      assert WishingWell.wish(41_210) == :love
      assert WishingWell.wish(41_214) == :riches
      assert WishingWell.wish(41_215) == :fame
      assert WishingWell.wish(71_488) == nil
      assert WishingWell.cancel() == 71_488
    end

    test "every letter comes from its Wishing Well unit and both its texts exist" do
      names = %{
        secret_admirer: "Secret Admirer",
        old_flame: "Old Flame",
        credit_bureau: "Credit Associate",
        fan: "Anonymous Fan"
      }

      for {letter, {sender, subject, message}} <- WishingWell.letters() do
        {:ok, creature} = Store.get_creature_full(sender)
        assert creature.description =~ "Housing - 1x1 Wishing Well - #{names[letter]}"
        assert {:ok, _} = BezgelorData.get_text(subject)
        assert {:ok, _} = BezgelorData.get_text(message)
      end

      assert BezgelorData.get_text(414_929) |> elem(1) =~ "Protostar Credit Bureau"
      assert BezgelorData.get_text(414_915) == {:ok, "To my Dearest Beloved"}
    end

    test "the Skug, the Groupies, the Stalker, the piles and the chest are the well's units" do
      for {id, name} <- [
            {39_043, "Friendly Skug"},
            {39_117, "Groupie 1"},
            {39_118, "Groupie 2"},
            {39_120, "Psychotic Stalker"},
            {48_464, "Gold Pile 0"},
            {48_465, "Gold Pile 1"},
            {48_470, "Chest"}
          ] do
        {:ok, creature} = Store.get_creature_full(id)
        assert creature.description =~ "Housing - 1x1 Wishing Well - #{name}"
      end

      {:ok, stalker} = Store.get_creature_full(39_120)
      assert {stalker.minLevel, stalker.maxLevel} == {1, 50}
      assert BezgelorData.get_text(359_736) == {:ok, "If I can't have you, no one will!"}
      assert BezgelorData.get_text(359_741) == {:ok, "Now I'm the famous one!"}
    end
  end

  describe "what a wish brings" do
    test "the first two outcomes 40% each, the last 20%; the small gold pile below 0.6" do
      assert Enum.map([0.0, 0.39, 0.4, 0.79, 0.8, 0.99], &WishingWell.outcome(:love, &1)) ==
               [:skug, :skug, :secret_admirer, :secret_admirer, :old_flame, :old_flame]

      assert Enum.map([0.0, 0.39, 0.4, 0.79, 0.8, 0.99], &WishingWell.outcome(:fame, &1)) ==
               [:fan, :fan, :groupie, :groupie, :stalker, :stalker]

      assert Enum.map(
               [0.0, 0.39, 0.4, 0.59, 0.6, 0.79, 0.8, 0.99],
               &WishingWell.outcome(:riches, &1)
             ) ==
               [
                 :credit_bureau,
                 :credit_bureau,
                 :gold_pile_0,
                 :gold_pile_0,
                 :gold_pile_1,
                 :gold_pile_1,
                 :chest,
                 :chest
               ]
    end

    test "money: 75 copper in the Credit Bureau's letter, 1 silver, 2 silver 50 and 5 silver" do
      assert WishingWell.credits(:letter) == 75
      assert Enum.map([48_464, 48_465, 48_470], &WishingWell.credits/1) == [100, 250, 500]
    end

    test "a point away from the well or toward it, on the level" do
      assert WishingWell.away({10.0, 5.0, 0.0}, {0.0, 9.0, 0.0}, 2.5) == {12.5, 5.0, 0.0}
      assert WishingWell.toward({10.0, 5.0, 0.0}, {0.0, 9.0, 0.0}, 1.5) == {8.5, 5.0, 0.0}
      # Standing on the well, any way will do.
      assert WishingWell.away({0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, 1.0) == {-1.0, 0.0, 0.0}
    end
  end

  describe "the day's wish" do
    test "one wish a day for each character, whichever well" do
      id = 900_000 + System.unique_integer([:positive])
      on_exit(fn -> Wishes.forget(id) end)
      today = ~D[2026-12-21]

      refute Wishes.wished?(id, today)
      assert Wishes.claim(id, today) == :ok
      assert Wishes.wished?(id, today)
      assert Wishes.claim(id, today) == :already

      # Another character is free to wish; the next day so is this one.
      assert Wishes.claim(id + 1, today) == :ok
      Wishes.forget(id + 1)
      refute Wishes.wished?(id, Date.add(today, 1))
      assert Wishes.claim(id, Date.add(today, 1)) == :ok
      assert Wishes.claim(id, Date.add(today, 1)) == :already
    end

    test "the wish comes back at the dailies' reset, 10:00 UTC, not at midnight" do
      assert Wishes.day(~U[2026-12-21 10:00:00Z]) == ~D[2026-12-21]
      assert Wishes.day(~U[2026-12-22 00:00:00Z]) == ~D[2026-12-21]
      assert Wishes.day(~U[2026-12-22 09:59:59Z]) == ~D[2026-12-21]
      assert Wishes.day(~U[2026-12-22 10:00:00Z]) == ~D[2026-12-22]
    end
  end
end
