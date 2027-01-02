defmodule BezgelorProtocol.AbilityPacketsTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.AbilityPackets

  @warrior %{id: 1, class: 1, level: 1}

  test "a level 1 Warrior knows its LAS abilities and class spells (Spell4Base ids)" do
    abilities = AbilityPackets.abilities(@warrior)

    # Relentless Strikes, Rampage, Kick (SpellLevel, level 1)
    for base <- [18309, 37968, 38017], do: assert(base in abilities)
    # Stances (innate active/passive), Sword Strike (primary attack), Punch (unarmed)
    for base <- [30828, 30978, 29035, 29041, 35927, 12928, 12929], do: assert(base in abilities)
    assert abilities == Enum.uniq(abilities)
  end

  test "default action set puts the level 1 abilities in slots 0..2" do
    assert AbilityPackets.default_action_set(@warrior) == %{0 => 18309, 1 => 37968, 2 => 38017}
  end

  test "initial packets: one item per ability, then book, points, 4 action sets, 4 amp lists, AMP power, cooldowns, stance" do
    packets = AbilityPackets.initial_packets(@warrior)
    opcodes = Enum.map(packets, &elem(&1, 0))
    # The class's abilities, then the three recall spells.
    item_count = length(AbilityPackets.abilities(@warrior)) + 3

    assert Enum.take(opcodes, item_count) == List.duplicate(:server_item_add, item_count)

    assert Enum.drop(opcodes, item_count) ==
             [:server_ability_book, :server_ability_points] ++
               List.duplicate(:server_action_set, 4) ++
               List.duplicate(:server_amp_list, 4) ++
               [:server_amp_power_update, :server_cooldown_list, :server_stance_changed]
  end

  test "every action set holds the client's gadget button in slot 8, whatever was saved there" do
    set = %{
      BezgelorDb.ActionSets.empty_set()
      | slots: %{0 => 18_309, 8 => 34_496},
        shortcuts: %{12 => {3, 26}}
    }

    state = %{BezgelorDb.ActionSets.new_state() | sets: %{0 => set}}

    packet = AbilityPackets.action_set_packet(state, 0, 10)
    assert packet.spells == %{0 => 18_309}
    assert packet.shortcuts == %{8 => {3, 0}, 12 => {3, 26}}

    # a set never saved
    assert AbilityPackets.action_set_packet(state, 1, 10).shortcuts == %{8 => {3, 0}}
  end

  describe "the recall spells (the Recall button's GameCommands)" do
    alias BezgelorProtocol.Packets.World.{ServerAbilityBook, ServerItemAdd}

    test "are Recall - Transmat, Recall to the house and Housing Escape, by Spell4Base" do
      # GameFormula 777 -> Spell4 8568 (base 7575), 778 -> 38408 (22919), 801 -> 41323 (25520)
      assert AbilityPackets.system_abilities() == [7575, 22919, 25520]
      assert AbilityPackets.recall_bind_base() == 7575
      assert AbilityPackets.system_slot(0) == 500
    end

    test "every character gets their ability items at Ability slots 500+ and book entries" do
      packets = AbilityPackets.initial_packets(@warrior)

      for {base, slot} <- [{7575, 500}, {22919, 501}, {25520, 502}] do
        item =
          AbilityPackets.encode(%ServerItemAdd{
            guid: 0x7000_0000_0000 + @warrior.id * 1_000 + slot,
            item_id: base,
            location: :ability,
            bag_index: slot,
            stack_count: 1,
            durability: 0.0
          })

        assert item in packets
      end

      book =
        AbilityPackets.ability_book(
          AbilityPackets.system_abilities(),
          BezgelorDb.ActionSets.new_state()
        )

      assert %ServerAbilityBook{spells: spells} = book
      assert Enum.map(spells, & &1.spell4_base_id) == [7575, 22919, 25520]
      assert Enum.all?(spells, &(&1.spec_index == 0))
    end
  end

  test "a path ability is in the book at its path level's tier, not at a set's (#2549)" do
    # Settler's Campfire; without its tier it is at 1.
    state = BezgelorDb.ActionSets.new_state()
    book = AbilityPackets.ability_book([18_975], state, [], [], %{18_975 => 2})
    assert [%{spell4_base_id: 18_975, tier: 2, spec_index: 0}] = book.spells
    assert [%{tier: 1}] = AbilityPackets.ability_book([18_975], state).spells
  end

  describe "built from a saved state" do
    alias BezgelorDb.ActionSets
    alias BezgelorProtocol.Packets.World.{ServerAbilityBook, ServerSpellUpdate}

    @relentless 18309

    defp state do
      %{
        ActionSets.new_state()
        | active: 1,
          innate: 1,
          unlocked_specs: [0, 2],
          bonus_power: 3,
          bonus_tier_points: 1,
          unlocked_amps: [20],
          sets: %{
            0 => %{ActionSets.empty_set() | slots: %{0 => @relentless}, tiers: %{@relentless => 4}, amps: [23, 24]},
            1 => %{ActionSets.empty_set() | slots: %{0 => 37968}, shortcuts: %{12 => {3, 26}}}
          }
      }
    end

    test "the ability book gives each class ability the tier its set holds it at" do
      book = AbilityPackets.ability_book([@relentless, 37968], state())
      tier_in = fn base, spec -> Enum.find(book.spells, &(&1.spell4_base_id == base and &1.spec_index == spec)).tier end

      assert tier_in.(@relentless, 0) == 4
      assert tier_in.(@relentless, 1) == 1
      assert tier_in.(37968, 0) == 1
    end

    test "a bot's button ability is in the book at the bot's tier in each set, so the client can swap the button" do
      # Repairbot, Artillerybot, Diminisherbot, Bruiserbot and what their buttons become.
      bots = %{26_998 => 21_307, 27_002 => 34_051, 27_021 => 47_569, 27_082 => 21_192}

      for {bot, button} <- bots do
        assert AbilityPackets.pet_switch_base(bot) == button
        st = put_in(state().sets[0], %{ActionSets.empty_set() | slots: %{0 => bot}, tiers: %{bot => 4}})
        entries = for s <- AbilityPackets.ability_book([bot], st).spells, do: {s.spell4_base_id, s.spec_index, s.tier}

        tiers = [{0, 4}, {1, 1}, {2, 1}, {3, 1}]
        wanted = for id <- [bot, button], {set, tier} <- tiers, do: {id, set, tier}
        assert Enum.sort(entries) == Enum.sort(wanted)
      end

      assert AbilityPackets.pet_switch_base(@relentless) == nil
      assert length(AbilityPackets.ability_book([@relentless], state()).spells) == 4
      # Locked behind its AMP, the bot has no button to swap.
      locked = AbilityPackets.ability_book([], state(), [26_998]).spells
      assert Enum.all?(locked, &(&1.spell4_base_id == 26_998))
    end

    test "a bot learned at a new level brings its button's ability along" do
      {[27_002], packets} = AbilityPackets.level_up_packets(%{id: 1, class: 2, level: 4}, 3, [])

      # Its item adds the bot to the client's book. An update can't add Barrage, which has no item: a book does.
      assert [:server_item_add, :server_spell_update, :server_ability_book] == Enum.map(packets, &elem(&1, 0))

      book = %ServerAbilityBook{
        spells: for(id <- [27_002, 34_051], set <- 0..3, do: %{spell4_base_id: id, tier: 1, spec_index: set})
      }

      assert AbilityPackets.encode(book) == List.last(packets)
      # An ability that keeps its button needs no book.
      {_, _, plain} = AbilityPackets.grant_abilities(%{id: 1}, [], [@relentless])
      assert [:server_item_add, :server_spell_update] == Enum.map(plain, &elem(&1, 0))
    end

    test "a bot taken away takes its button's ability out of the book" do
      gone =
        for id <- [26_998, 21_307],
            do:
              AbilityPackets.encode(%ServerSpellUpdate{
                spell4_base_id: id,
                tier_index: 0,
                spec_index: 4,
                activated: false
              })

      assert [{:server_ability_remove, _} | ^gone] = AbilityPackets.removal_packets(%{id: 1}, [{3, 26_998}])
      assert length(AbilityPackets.removal_packets(%{id: 1}, [{3, @relentless}])) == 2
    end

    test "ability points are the active set's: total from the level and bonus, less what its tiers hold" do
      # level 20: 11 points + 1 bonus; the active set 1 holds no tier
      assert %{ability_points: 12, total_ability_points: 12} = AbilityPackets.ability_points_packet(state(), 20)
      st = %{state() | active: 0}
      # tier index 4 of Relentless Strikes costs 3
      assert %{ability_points: 9, total_ability_points: 12} = AbilityPackets.ability_points_packet(st, 20)
    end

    test "action sets carry their abilities, shortcuts and unlocked flag; the result is Ok (1)" do
      set0 = AbilityPackets.action_set_packet(state(), 0, 15)
      assert %{spec_index: 0, unlocked: 1, result: 1, spells: %{0 => @relentless}} = set0
      assert %{unlocked: 1, shortcuts: %{12 => {3, 26}}} = AbilityPackets.action_set_packet(state(), 1, 15)
      assert %{unlocked: 1} = AbilityPackets.action_set_packet(state(), 2, 15)
      assert %{unlocked: 0} = AbilityPackets.action_set_packet(state(), 3, 15)
      # set 1 opens at level 10 without a grant
      assert %{unlocked: 0} = AbilityPackets.action_set_packet(%{state() | unlocked_specs: [0]}, 1, 9)
    end

    test "initial packets send the AMP power, the unlocked AMPs and the stance" do
      packets = AbilityPackets.initial_packets(%{id: 1, class: 1, level: 20}, %{}, state())
      opcodes = Enum.map(packets, &elem(&1, 0))
      assert :server_unlocked_amps in opcodes
      assert List.last(opcodes) == :server_stance_changed

      {_, stance} = List.last(packets)
      assert stance == <<1>>

      {_, power} = Enum.find(packets, &(elem(&1, 0) == :server_amp_power_update))
      assert power == <<3, 0>>
    end

    test "with_defaults fills set 0 and drops unknown abilities" do
      character = %{id: 1, class: 1, level: 1}
      st = AbilityPackets.with_defaults(ActionSets.new_state(), character)
      assert st.sets[0].slots == %{0 => 18309, 1 => 37968, 2 => 38017}
      assert st.sets[1].slots == %{}

      saved = %{ActionSets.new_state() | sets: %{0 => %{ActionSets.empty_set() | slots: %{0 => 999_999, 1 => 38017}, tiers: %{999_999 => 3}}}}
      st = AbilityPackets.with_defaults(saved, character)
      assert st.sets[0].slots == %{1 => 38017}
      assert st.sets[0].tiers == %{}
    end

    test "retained spells use only ranks and slots that fit the entry level" do
      rampage = 37968
      kick = 38017

      set = %{
        ActionSets.empty_set()
        | slots: %{0 => @relentless, 1 => rampage, 7 => kick},
          tiers: %{@relentless => 3, rampage => 2}
      }

      saved = %{ActionSets.new_state() | sets: %{0 => set}, bonus_tier_points: 1}
      character = %{@warrior | level: 10}
      projected = AbilityPackets.with_defaults(saved, character)
      assert projected.sets[0].tiers == %{@relentless => 2, rampage => 2}

      overspent = AbilityPackets.with_defaults(%{saved | bonus_tier_points: 0}, character)
      assert overspent.sets[0].tiers == %{}
      assert overspent.sets[0].slots == set.slots

      locked = AbilityPackets.with_defaults(saved, %{character | level: 9})
      assert locked.sets[0].slots == %{0 => @relentless, 1 => rampage}
    end

    test "the preferred allocation still respects the current rank and point limits" do
      rampage = 37968
      set = %{
        ActionSets.empty_set()
        | slots: %{0 => @relentless, 1 => rampage},
          tiers: %{@relentless => 3, rampage => 2}
      }

      chosen = Map.put(set, :preferred_tiers, %{@relentless => 3, 999_999 => 2})
      saved = %{ActionSets.new_state() | sets: %{0 => chosen}}
      character = %{@warrior | level: 10}
      projected = AbilityPackets.with_defaults(saved, character)
      assert projected.sets[0].tiers == %{@relentless => 2}
      refute Map.has_key?(projected.sets[0], :preferred_tiers)

      over_budget = put_in(saved, [:sets, 0, :preferred_tiers], set.tiers)
      assert AbilityPackets.with_defaults(over_budget, character).sets[0].tiers == %{}
    end
  end

  describe "the transmat coordinates (Thayd and Illium recall)" do
    # Transmat Coordinates (ItemSpecial 8143 / 8144) cast Spell4 70866 / 70867, whose AddSpell
    # rows teach the teleports 70864 (Thayd) and 70865 (Illium): Spell4Base 47768 and 47769.
    test "a taught teleport is its Spell4Base in the book, Thayd first" do
      assert AbilityPackets.transmat_abilities_for([70865, 75441, 70864]) == [47768, 47769]
      assert AbilityPackets.transmat_abilities_for([75441]) == []
    end

    test "each teleport's ability item has its own slot: Thayd 503, Illium 504, whatever the order" do
      assert AbilityPackets.transmat_slot(47768) == 503
      assert AbilityPackets.transmat_slot(47769) == 504
      assert AbilityPackets.transmat_abilities_for([70865, 70864]) == [47768, 47769]
    end
  end
end
