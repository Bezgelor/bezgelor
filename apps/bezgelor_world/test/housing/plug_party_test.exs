defmodule BezgelorWorld.Housing.PlugPartyTest do
  @moduledoc """
  The Marauder Cove (HousingPlugItem 536), the guests of the Lopp Party (344), the Autumn Park (565), the bags of the
  Boxing Gym (521), the Customization Station (522) and Festival Tier 1 (152), pure (#1020): the units each plug stands
  and the client data its script names. The same plugs in a residence are in `PlugPartyFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Scripts.Housing.{AutumnPark, Festival, LoppParty, MarauderCove}

  # A plug's units about {0, 0, 0}.
  defp units(plug, facing \\ 2), do: Plugs.prop_unit_spawns(7, 2, plug, facing, {0.0, 0.0, 0.0})

  defp row(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    creature
  end

  test "the plugs stand their units, inside their plot, each of the type its row has" do
    # {plug, name, half the plot's length, facings, units}
    plugs = [
      {536, "Marauder Cove", 32, 0..3, 9},
      {344, "Lopp Party", 32, [2], 34},
      {565, "Autumn Park", 16, 0..3, 2},
      {521, "Boxing Gym", 32, 0..3, 4},
      {522, "Customization Station", 16, 0..3, 2},
      {152, "Festival Tier 1", 16, 0..3, 1}
    ]

    for {plug, name, half, facings, count} <- plugs do
      assert Data.name(Data.plug(plug)) == name

      for facing <- 0..3,
          do:
            assert(
              length(units(plug, facing)) == if(facing in facings, do: count, else: 0),
              "#{name} at facing #{facing}"
            )

      for %{creature_id: id, position: [x, _, z]} = unit <- units(plug) do
        assert abs(x) < 16 and abs(z) < half, "#{id} of #{name} is off its plot"
        assert unit.entity_type == row(id)."CreationTypeEnum", "#{id} of #{name}"
        assert unit.keep_height, "#{id} of #{name}"
      end
    end
  end

  describe "the Marauder Cove" do
    test "everything of it is the client's: the units its rows name, and no other" do
      ours =
        Enum.map(units(536), & &1.creature_id) ++
          for({_, {id, _, _}} <- MarauderCove.places(), do: id)

      assert Enum.uniq(ours) |> Enum.sort() ==
               Enum.to_list(71_488..71_493) ++
                 Enum.to_list(71_523..71_526) ++ [71_535, 71_536, 71_624]

      for id <- ours, do: assert(row(id).description =~ "1x2 Marauders Cove", "#{id}")

      for {member, {_, {x, _, z}, _}} <- MarauderCove.places(),
          do: assert(abs(x) < 16 and abs(z) < 32, "#{member}")
    end

    test "four of the crew have lines the client says" do
      for {member, {id, _, _}} <- MarauderCove.places(),
          member in [:captain, :chef, :corsair, :scoundrel] do
        assert [_ | _] = Store.get_gossip_entries_for_set(row(id).gossipSetId), "#{member}"
      end
    end

    test "the crew is there with the notice that sends it away, or away with the one that calls it back" do
      assert Enum.sort(MarauderCove.members(false)) ==
               [:captain, :chef, :corsair, :eviction, :razortail, :scoundrel, :smuggler]

      assert MarauderCove.members(true) == [:recruitment]

      %{eviction: {eviction, _, _}, recruitment: {recruitment, _, _}} = MarauderCove.places()
      %{evict: evict, rally: rally} = MarauderCove.spells()

      assert {row(eviction).spell4IdActivate00, row(recruitment).spell4IdActivate00} ==
               {evict, rally}
    end

    test "each turret is bound to one of the three guns the cell draws" do
      guns = for %{creature_id: 71_526} = unit <- units(536), do: unit

      assert guns |> Enum.map(& &1.active_prop_id) |> Enum.sort() == [
               7_030_677,
               7_030_678,
               7_030_788
             ]

      # Drawn as the gun, for its firing: an invisible unit has neither the movement nor the muzzle.
      for gun <- guns, do: assert(gun.display_info == 0)
    end

    # DespawnUnit (0x61): a bottle whose spell takes it away needs a time to be back in; one without it stays.
    test "a bottle that its use takes away comes back" do
      for %{creature_id: id} = bottle <- units(536), id in [71_523, 71_524, 71_525] do
        effects = Store.get_spell4_effects(row(id).spell4IdActivate00)
        taken? = Enum.any?(effects, &(&1.effectType == 0x61))
        assert bottle.respawn_time_ms > 0 == taken?, "#{id}"
      end
    end
  end

  describe "the Lopp Party" do
    test "its guests are the client's, as many of each as were recorded, none in another's place" do
      guests = units(344)

      for %{creature_id: id} <- guests,
          do: assert(row(id).description =~ "1x2 Lopp Party", "#{id}")

      # (the fan database does not tell the males, 42324, from the females, 42325: 29 in all)
      assert %{42_324 => 15, 42_325 => 14, 42_329 => 2, 42_354 => 1, 42_355 => 1, 42_373 => 1} =
               Enum.frequencies_by(guests, & &1.creature_id)

      places = for %{position: [x, _, z]} <- guests, do: {x, z}

      for {{x, z}, i} <- Enum.with_index(places), {{u, w}, j} <- Enum.with_index(places), i < j do
        assert :math.sqrt((x - u) ** 2 + (z - w) ** 2) >= 0.9, "guests #{i} and #{j}"
      end
    end

    test "the partygoers and Pasang have lines the client says; the chief has none, and his speech is the client's" do
      for id <- [42_324, 42_325, 42_355],
          do: assert([_ | _] = Store.get_gossip_entries_for_set(row(id).gossipSetId), "#{id}")

      assert row(42_373).gossipSetId == 0

      assert LoppParty.speech() == [389_602, 389_603, 389_611]

      for id <- LoppParty.speech(),
          do: assert(BezgelorData.text_or_nil(id) not in [nil, ""], "#{id}")
    end
  end

  describe "the Autumn Park" do
    test "its animals are the client's and are fed; the second feeding wants two of the first and is the one that counts" do
      %{feed: feed, burst: burst} = AutumnPark.spells()
      animals = AutumnPark.animals()

      for {_, {id, {x, _, z}, _}} <- animals do
        assert row(id).description =~ "Autumn Park", "#{id}"
        assert row(id).spell4IdActivate00 == feed, "#{id}"
        assert abs(x) < 16 and abs(z) < 16, "#{id}"
      end

      activates? = fn spell ->
        Enum.any?(Store.get_spell4_effects(spell), &(&1.effectType == 0x07))
      end

      refute activates?.(feed)
      assert activates?.(burst)

      # "It's Only Wafer Thin" counts the use of the creatures of its TargetGroup: these.
      for id <- 7083..7086 do
        {:ok, achievement} = Store.get(:achievements, id)

        assert %{kind: :use_group} =
                 BezgelorData.AchievementTypes.info(achievement.achievementTypeId)

        for {_, {creature, _, _}} <- animals,
            do:
              assert(
                achievement.objectId in BezgelorWorld.Progress.Targets.groups(creature),
                "#{id}, #{creature}"
              )
      end
    end

    test "each bench is a seat bound to a bench the cell draws, unseen" do
      benches = units(565)
      assert Enum.map(benches, & &1.active_prop_id) == [7_306_039, 7_306_043]

      for bench <- benches do
        assert Bitwise.band(row(bench.creature_id).activationFlags, 0x200000) != 0
        assert bench.display_info == 21_780
      end
    end
  end

  test "the Boxing Gym's Punching Bag is a training dummy whose own prop it is; the Speed Bag has the client's question" do
    bag = Enum.find(units(521), &(&1.creature_id == 65_243))
    assert %{training_dummy: true, plain: false, active_prop_id: 6_101_808, display_info: 0} = bag
    assert bag.respawn_time_ms > 0
    # Neutral to both sides, so the client lets a player attack it.
    for faction <- [166, 167],
        do: assert(BezgelorWorld.Faction.can_attack?(faction, row(65_243).factionId))

    {:ok, spell} = Store.get(:spells, row(65_247).spell4IdActivate00)
    assert BezgelorWorld.Zone.ClientSideInteractions.row(spell).interactionType == 3
  end

  test "the Customization Station serves runecrafting and has a stylist" do
    assert [station, stylist] = units(522)
    runecrafting = %{tradeSkillId: BezgelorData.Tradeskills.id(:runecrafting)}
    assert BezgelorWorld.Crafting.station_serves?(station.creature_id, runecrafting)
    assert Bitwise.band(row(stylist.creature_id).activationFlags, 0x1000) != 0
  end

  test "the Festival's table has its user eat what heals and nothing more" do
    assert [%{creature_id: 39_909}] = units(152)
    {:ok, spell} = Store.get(:spells, Festival.meal())
    assert spell.description =~ "Food - Crafted Food - Basic Healing Only"
  end
end
