defmodule BezgelorWorld.Zone.ClientSideInteractionsTest do
  @moduledoc """
  The client's CSIResponse codes and the time limits read from its ClientSideInteraction rows
  (docs/research/2026-10-11-npe.md, section 11).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.ClientSideInteractions

  test "the answers: 3 started, 1 succeeded, 0 failed, 2 cancelled; never-sent codes fail" do
    assert ClientSideInteractions.answer(3) == :started
    assert ClientSideInteractions.answer(1) == :succeeded
    assert ClientSideInteractions.answer(0) == :failed
    assert ClientSideInteractions.answer(2) == :cancelled
    for code <- 4..7, do: assert(ClientSideInteractions.answer(code) == :failed)

    for answer <- [:started, :succeeded, :failed, :cancelled],
        do: assert(ClientSideInteractions.answer(ClientSideInteractions.code(answer)) == answer)
  end

  defp spell(id) do
    {:ok, spell} = Store.get(:spells, id)
    spell
  end

  test "a spell's row comes from its Spell4Base clientSideInteractionId" do
    # Construct the Moodie Fear Fetish: RapidTappingInverse, 3000 threshold, 20 s.
    assert %{id: 345, interactionType: 7, duration: 20_000} = ClientSideInteractions.row(spell(34_608))
    # A Departures Terminal: YesNo, 60 s.
    assert %{id: 356, interactionType: 4, duration: 60_000} = ClientSideInteractions.row(spell(34_680))
    # Not a CSI spell.
    assert ClientSideInteractions.row(%{id: 1, base_spell_id: 1}) == nil
  end

  test "the time limit after the start: the row's duration and a 2 s grace; none for Memory" do
    assert ClientSideInteractions.time_limit(spell(34_608)) == 22_000
    assert ClientSideInteractions.time_limit(spell(34_680)) == 62_000
    # A Memory window (ClientSideInteraction 383, interactionType 5): the client's limit skips it.
    assert %{interactionType: 5} = ClientSideInteractions.row(spell(36_197))
    assert ClientSideInteractions.time_limit(spell(36_197)) == nil
  end

  describe "a unit with several activate spells behind prerequisites" do
    # CH521 - Wiggleroot Radish (Challenge 521, Everything's Coming Up Radishes): slot 00 38434
    # behind 12972 (aura 38432 >= 2 stacks), 01 38433 behind 12970 (== 1), 02 37176 with none.
    # The client casts the first slot whose prerequisite holds (WildStar64.exe 0x14046c580).
    @radish 33_717

    defp radish_spells(stacks) do
      {:ok, creature} = Store.get_creature_full(@radish)
      unit = %{aura_stacks: if(stacks > 0, do: %{38_432 => stacks}, else: %{}), auras: if(stacks > 0, do: [38_432], else: [])}
      ClientSideInteractions.activate_spells(creature, unit)
    end

    test "no Gardner's Grip stack: the first pull, 37176, comes first" do
      assert hd(radish_spells(0)) == 37_176
    end

    test "one stack: the second pull, 38433, comes first" do
      assert hd(radish_spells(1)) == 38_433
    end

    test "two or more stacks: the third pull, 38434, comes first" do
      assert hd(radish_spells(2)) == 38_434
      assert hd(radish_spells(5)) == 38_434
    end

    test "without a unit no prerequisite is read: the first slot with a spell" do
      {:ok, creature} = Store.get_creature_full(@radish)
      assert hd(ClientSideInteractions.activate_spells(creature, nil)) == 38_434
    end
  end

  describe "a unit's refusal of a player who lacks what its use takes" do
    # The patients of "The Medical Station" 4760: the wounded (28131 treats, 44914 "... Fail" refuses) and the critical
    # (28132, 44916). The dispenser and the paddles of the quest give the auras the treatments ask for.
    test "is the \"... Fail\" spell of the four patients, and no other spell of any unit" do
      refusals =
        for creature <- Store.list(:creatures_full),
            i <- 0..3,
            spell = Map.get(creature, :"spell4IdActivate0#{i}") || 0,
            spell > 0,
            ClientSideInteractions.refusal?(creature, spell),
            do: {Map.get(creature, :ID) || Map.get(creature, :id), spell}

      assert Enum.sort(refusals) == [{17_589, 44_914}, {19_718, 44_916}, {56_190, 44_914}, {56_191, 44_916}]
    end

    test "is lifted by the unit that hands the tool over" do
      tools = fn id -> id |> Store.get_creature_full() |> elem(1) |> ClientSideInteractions.tools() end
      for wounded <- [17_589, 56_190], do: assert(tools.(wounded) == [17_478])
      for critical <- [19_718, 56_191], do: assert(tools.(critical) == [17_602])
      assert tools.(22_858) == []
    end

    test "marks the cast" do
      zone = %{creatures: %{1 => %{entity: %{creature_id: 17_589}}, 2 => %{entity: %{creature_id: 22_858}}}}
      assert %{activate_unit: 1, activate_refused: true} = ClientSideInteractions.request(44_914, 1, 5, zone)
      refute Map.has_key?(ClientSideInteractions.request(28_131, 1, 5, zone), :activate_refused)
      # The Teleport Pad Power Controls (5349): nothing gives the aura their counting slot asks for, so the use counts.
      refute Map.has_key?(ClientSideInteractions.request(29_659, 2, 5, zone), :activate_refused)
    end
  end

  describe "a slot whose prerequisite cannot be decided" do
    # Prerequisite 13017 (Eldan Security Mine 33548, slot 00 38506) has types 69 and 160, which the
    # evaluator has no rule for: `met?/2` reads that as false, but the slot stays.
    test "slot 00 with an undecided prerequisite is kept before a decided later slot" do
      {:ok, creature} = Store.get_creature_full(33_548)
      assert {:ok, _, conditions} = BezgelorWorld.Spell.Prerequisite.trace(13_017, %{})
      assert Enum.any?(conditions, fn {_, r} -> r == :unhandled end)

      assert hd(ClientSideInteractions.activate_spells(creature, %{aura_stacks: %{}, auras: []})) ==
               creature.spell4IdActivate00
    end

    test "a decided-false slot 00 is skipped" do
      creature = %{
        spell4IdActivate00: 38_434,
        prerequisiteIdActivateSpell00: 12_972,
        spell4IdActivate01: 37_176
      }

      assert ClientSideInteractions.activate_spells(creature, %{aura_stacks: %{}, auras: []}) == [37_176]
    end
  end

  describe "another way after a failed interaction (quest 6720, the GL-04 Auto Turrets)" do
    defp aura_after(creature_id, spell4_id) do
      {:ok, creature} = Store.get_creature_full(creature_id)
      ClientSideInteractions.failure_aura(creature, spell4_id)
    end

    test "the spell the interaction's slot must not find on the player" do
      assert aura_after(35_583, 34_481) == 35_836
      assert aura_after(30_752, 34_481) == 35_836
      # Two in a row: a hard interaction, an easier one, a plain cast (Hologram Station).
      assert aura_after(42_654, 42_673) == 43_569
      assert aura_after(42_654, 42_674) == 43_582
      # Ikthian Data Terminal 1: "Terminal 1 Security Bypass Failed".
      assert aura_after(39_065, 41_890) == 41_894
    end

    test "none for a plain cast, a slot that asks for something else, or a unit with one way" do
      assert aura_after(35_583, 35_838) == nil
      # Bramble Trap: its plain slot asks that the player is under a spell.
      assert aura_after(27_768, 33_673) == nil
      assert aura_after(@radish, 38_434) == nil
      assert aura_after(32_394, 47_042) == nil
    end

    test "under that spell the client uses the next slot" do
      {:ok, creature} = Store.get_creature_full(35_583)

      assert hd(ClientSideInteractions.activate_spells(creature, %{aura_stacks: %{}, auras: []})) ==
               34_481

      assert ClientSideInteractions.activate_spells(creature, %{
               aura_stacks: %{35_836 => 1},
               auras: [35_836]
             }) == [35_838]
    end

    test "the other way is no follow-up of a success" do
      zone_creatures = %{
        creatures: %{
          1 => %{entity: %{creature_id: 35_583}},
          2 => %{entity: %{creature_id: 27_768}}
        }
      }

      assert ClientSideInteractions.follow_up_spell(zone_creatures, 1) == nil
      assert ClientSideInteractions.follow_up_spell(zone_creatures, 2) == 56_669
    end
  end

  test "an ungated creature keeps the first CSI spell, not slot 00 (Arkship Bombs 32394)" do
    {:ok, creature} = Store.get_creature_full(32_394)
    assert [54_703, 47_042] = ClientSideInteractions.activate_spells(creature, %{aura_stacks: %{}, auras: []})
    zone_creatures = %{creatures: %{1 => %{entity: %{creature_id: 32_394}}}}

    assert ClientSideInteractions.spell(zone_creatures, 1, %{aura_stacks: %{}, auras: []}) == 47_042
    assert ClientSideInteractions.spell(zone_creatures, 1) == 47_042
    refute ClientSideInteractions.gated?(zone_creatures, 1)
  end

  describe "an undecided condition inside a nested prerequisite" do
    # 43128 Grimvault External Interface Terminal: slot 01 is 22957 = OR(nested 22459, nested
    # 22960); each is AND(type 22 >= 2, type 94 != 0), and type 94 is unhandled for a player.
    test "keeps the slot instead of reading the nested conditions as false" do
      unit = %{aura_stacks: %{}, auras: []}
      assert BezgelorWorld.Spell.Prerequisite.decide(22_957, unit) == :unknown
      refute BezgelorWorld.Spell.Prerequisite.met?(22_957, unit)

      {:ok, creature} = Store.get_creature_full(43_128)
      assert 52_998 in ClientSideInteractions.activate_spells(creature, unit)
    end

    test "decide/2 settles an AND on one false and an OR on one true" do
      # Prerequisite 12972: type 59 >= 2 of aura 38432, decided on any unit.
      assert BezgelorWorld.Spell.Prerequisite.decide(12_972, %{aura_stacks: %{}, auras: []}) == false
      assert BezgelorWorld.Spell.Prerequisite.decide(12_972, %{aura_stacks: %{38_432 => 2}, auras: [38_432]}) == true
    end
  end

  describe "the old choice where the prerequisites cannot decide" do
    # 27991 Communications Relay: slot 00 47066 plain behind a gate, then slot 01 47056 CSI.
    test "no unit: the first CSI spell, not slot 00" do
      zone_creatures = %{creatures: %{1 => %{entity: %{creature_id: 27_991}}}}
      assert {:ok, %{spell4IdActivate00: 47_066, spell4IdActivate01: 47_056}} = Store.get_creature_full(27_991)
      assert ClientSideInteractions.spell(zone_creatures, 1, nil) == 47_056
    end

    test "a unit that fails every slot: the first CSI spell, not slot 00" do
      zone_creatures = %{creatures: %{1 => %{entity: %{creature_id: 27_991}}}}
      {:ok, creature} = Store.get_creature_full(27_991)
      unit = %{aura_stacks: %{}, auras: [], quests: BezgelorWorld.Quest.QuestLog.new()}

      slots = for i <- 0..1, do: Map.get(creature, :"prerequisiteIdActivateSpell0#{i}")
      assert Enum.all?(slots, &(BezgelorWorld.Spell.Prerequisite.decide(&1, unit) == false)),
             "the unit must fail both slots: #{inspect(slots)}"

      assert ClientSideInteractions.spell(zone_creatures, 1, unit) == 47_056
    end
  end
end
