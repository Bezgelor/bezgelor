defmodule BezgelorWorld.Ability.AmpGatedAbilitiesTest do
  @moduledoc """
  The 18 AMP-gated class abilities (SpellLevel rows of level 16 whose prerequisite is a type 227
  condition on an AMP): `AbilityPackets.abilities/2` grants one only when the character's active
  AMPs meet the gate, and nothing at levels 1 to 15 changes
  (docs/research/2026-10-30-abilities-16-30.md, docs/plans/2026-10-26-post-1-0-plan.md sections 2, 3).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.AbilityPackets

  @classes [1, 2, 3, 4, 5, 7]

  # `levels_1_15_before_amp_gate.json`: AbilityPackets.abilities/1 of every class at levels 1-15,
  # printed by the code as it was before the AMP gate (the commit's parent).
  @golden "../fixtures/abilities/levels_1_15_before_amp_gate.json"
          |> Path.expand(__DIR__)
          |> File.read!()
          |> Jason.decode!()

  # [{class, spell4_id, base, amp_id, level}] for the AMP-gated rows
  defp gated_rows do
    for class <- @classes,
        entry <- Store.get_class_spell_levels(class),
        entry.prerequisiteId != 0,
        {:ok, %{prerequisiteTypeId0: 227, objectId0: amp}} <- [Store.get_prerequisite(entry.prerequisiteId)],
        do: {class, entry.spell4Id, AbilityPackets.spell4_base(entry.spell4Id), amp, entry.characterLevel}
  end

  defp all_amps(class) do
    for {^class, _spell4, _base, amp, _level} <- gated_rows(), do: amp
  end

  test "there are 18 gated rows, 3 per class, all at level 16" do
    rows = gated_rows()
    assert length(rows) == 18
    assert rows |> Enum.map(&elem(&1, 0)) |> Enum.frequencies() == Map.new(@classes, &{&1, 3})
    assert rows |> Enum.map(&elem(&1, 4)) |> Enum.uniq() == [16]
  end

  describe "abilities/2 at level 25" do
    test "a character without the AMP does not get the gated ability, with it does" do
      for {class, _spell4, base, amp, _level} <- gated_rows() do
        character = %{class: class, level: 25}

        refute base in AbilityPackets.abilities(character, [])
        refute base in AbilityPackets.abilities(character, [amp + 1_000_000])
        assert base in AbilityPackets.abilities(character, [amp])
      end
    end

    test "each AMP grants its own ability only, and the ungated list is the same" do
      for class <- @classes do
        character = %{class: class, level: 25}
        plain = AbilityPackets.abilities(character, [])
        gated = for {^class, _s, base, amp, _l} <- gated_rows(), do: {base, amp}
        assert length(gated) == 3

        for {base, amp} <- gated do
          with_amp = AbilityPackets.abilities(character, [amp])
          assert with_amp -- plain == [base]
          assert plain -- with_amp == []
        end

        all = AbilityPackets.abilities(character, all_amps(class))
        assert Enum.sort(all -- plain) == gated |> Enum.map(&elem(&1, 0)) |> Enum.sort()
      end
    end

    test "another class's AMP grants nothing" do
      character = %{class: 2, level: 25}
      assert AbilityPackets.abilities(character, all_amps(1)) == AbilityPackets.abilities(character, [])
    end

    test "the level still counts: at 15 the AMP grants nothing, at 16 it does" do
      for {class, _spell4, base, amp, 16} <- gated_rows() do
        refute base in AbilityPackets.abilities(%{class: class, level: 15}, [amp])
        assert base in AbilityPackets.abilities(%{class: class, level: 16}, [amp])
      end
    end

    test "without an explicit AMP list a character with no saved sets has none" do
      for {class, _spell4, base, _amp, _level} <- gated_rows() do
        refute base in AbilityPackets.abilities(%{class: class, level: 25})
      end
    end
  end

  test "no AMP opens a row gated by anything else (types 11 and 292: the Primal Matrix's abilities)" do
    others =
      for class <- @classes,
          entry <- Store.get_class_spell_levels(class),
          entry.prerequisiteId != 0,
          {:ok, %{prerequisiteTypeId0: type}} <- [Store.get_prerequisite(entry.prerequisiteId)],
          type != 227,
          do: {class, entry}

    assert others != []

    for {class, entry} <- others do
      base = AbilityPackets.spell4_base(entry.spell4Id)
      # every AMP of the class, and then some
      amps = Enum.map(Store.eldan_augmentations_for_class(class), & &1.id)
      refute base in AbilityPackets.abilities(%{class: class, level: 50}, amps)
    end
  end

  test "a Primal Matrix ability is granted once one of its three nodes is bought, to each class" do
    first = [18, 28, 38]
    second = [20, 30, 40]

    for class <- @classes do
      known = fn nodes -> AbilityPackets.abilities(%{class: class, level: 50, primal_matrix: Map.new(nodes, &{&1, 1})}, []) end
      without = known.([])

      assert [one] = known.([hd(first)]) -- without
      assert [two] = known.([hd(second)]) -- without
      assert one != two
      for node <- first, do: assert(known.([node]) -- without == [one])
      for node <- second, do: assert(known.([node]) -- without == [two])
      assert Enum.sort(known.(first ++ second) -- without) == Enum.sort([one, two])
    end
  end

  describe "levels 1 to 15 are unchanged" do
    test "the ability list of every class at every level matches the list from before the AMP gate" do
      for class <- @classes, level <- 1..15 do
        assert AbilityPackets.abilities(%{class: class, level: level}) == @golden["#{class}-#{level}"],
               "class #{class} level #{level}"
      end
    end

    test "and with every AMP of the class active, or a stray id" do
      for class <- @classes, level <- 1..15 do
        expected = @golden["#{class}-#{level}"]
        every_amp = Enum.map(Store.eldan_augmentations_for_class(class), & &1.id)
        assert AbilityPackets.abilities(%{class: class, level: level}, every_amp) == expected
        assert AbilityPackets.abilities(%{class: class, level: level}, [1, 2, 3]) == expected
      end
    end

    test "no SpellLevel row at levels 1 to 15 has a prerequisite (so the gate cannot reach them)" do
      for class <- @classes, entry <- Store.get_class_spell_levels(class), entry.characterLevel <= 15 do
        assert entry.prerequisiteId == 0
      end
    end
  end

  describe "the lasting spells of the AMPs (Zone.SpecHooks.aura_spells/3)" do
    alias BezgelorWorld.Zone.SpecHooks

    defp with_amps(amps), do: %{BezgelorDb.ActionSets.new_state() | sets: %{0 => %{BezgelorDb.ActionSets.empty_set() | amps: amps}}}

    test "AMP abilities are not passives at either side of their book grant level" do
      same_spell =
        for {class, spell4, base, amp, 16} <- gated_rows(),
            {:ok, %{spell4IdAugment: ^spell4}} <- [BezgelorData.Amps.get(amp)],
            do: {class, spell4, base, amp}

      # Includes Bloodthirst, which previously appeared in the level-15 passive list.
      assert {5, 39_497, AbilityPackets.spell4_base(39_497), 939} in same_spell

      for {class, spell4, base, amp} <- same_spell do
        spec = with_amps([amp])
        below = %{class: class, level: 15}
        eligible = %{class: class, level: 16}

        refute base in AbilityPackets.abilities(below, [amp])
        assert base in AbilityPackets.abilities(eligible, [amp])
        refute spell4 in SpecHooks.aura_spells(below, spec, 15)
        refute spell4 in SpecHooks.aura_spells(eligible, spec, 16)
      end
    end

    test "augment spells of other AMPs stay" do
      # Medic Annihilation (Spell4 42892): AMP 643's augment is a separate passive, 58907
      assert {:ok, %{spell4IdAugment: 58_907}} = BezgelorData.Amps.get(643)

      for level <- [15, 16] do
        assert 58_907 in SpecHooks.aura_spells(%{class: 4, level: level}, with_amps([643]), level)
      end
    end
  end

  describe "the ability list in play" do
    test "a removed ability keeps its slot empty; present/1 is the list without the empty slots" do
      assert AbilityPackets.drop_abilities([1, 2, 3], [2]) == [1, {:vacant, 2}, 3]
      assert AbilityPackets.present([1, {:vacant, 2}, nil, 3]) == [1, 3]
      assert AbilityPackets.drop_abilities([1, 2, 3], []) == [1, 2, 3]
    end
  end

  describe "the ability book (what the Action Set Builder lists)" do
    # The builder lists the client's ability book (AbilityBook.GetAbilitiesList); an entry at
    # tier 0 is in the book but not active, drawn locked with the prerequisite's text.
    defp tiers_of(%{spells: spells}, base),
      do: for(%{spell4_base_id: ^base} = e <- spells, do: {e.spec_index, e.tier})

    defp book(character, amps, state \\ BezgelorDb.ActionSets.new_state()),
      do: AbilityPackets.book_packet(character, AbilityPackets.abilities(character, amps), state)

    test "an AMP ability within the level that the active AMPs do not unlock is listed at tier 0 in every set" do
      for {class, _spell4, base, _amp, _level} <- gated_rows() do
        assert tiers_of(book(%{class: class, level: 25}, []), base) == [{0, 0}, {1, 0}, {2, 0}, {3, 0}]
      end
    end

    test "with its AMP it is listed active (tier 1 or the set's), and only once per set" do
      for {class, _spell4, base, amp, _level} <- gated_rows() do
        assert tiers_of(book(%{class: class, level: 25}, [amp]), base) == [{0, 1}, {1, 1}, {2, 1}, {3, 1}]
      end
    end

    test "below level 16 the gated abilities are not in the book at all" do
      for {class, _spell4, base, _amp, _level} <- gated_rows() do
        assert tiers_of(book(%{class: class, level: 15}, []), base) == []
      end
    end

    test "the Primal Matrix's abilities are listed locked too, at level 50" do
      for class <- @classes,
          entry <- Store.get_class_spell_levels(class),
          entry.prerequisiteId != 0,
          {:ok, %{prerequisiteTypeId0: type}} <- [Store.get_prerequisite(entry.prerequisiteId)],
          type != 227 do
        base = AbilityPackets.spell4_base(entry.spell4Id)
        listed? = fn level -> Enum.any?(book(%{class: class, level: level}, []).spells, &(&1.spell4_base_id == base and &1.tier == 0)) end
        assert listed?.(50)
        refute listed?.(49)
      end
    end

    test "the login's book lists them the same way" do
      {class, _spell4, base, _amp, _level} = hd(gated_rows())
      character = %{id: 1, class: class, level: 25}
      expected = book(character, [], AbilityPackets.spec_state(character))

      assert AbilityPackets.encode(expected) in AbilityPackets.initial_packets(character)
      assert tiers_of(expected, base) == [{0, 0}, {1, 0}, {2, 0}, {3, 0}]
    end
  end

  describe "level_up_packets/3" do
    test "reaching level 16 with the AMP adds the gated ability; without it, not" do
      for {class, _spell4, base, amp, 16} <- gated_rows() do
        character = %{id: 1, class: class, level: 16}

        {new, _packets} = AbilityPackets.level_up_packets(character, 15, [amp])
        assert base in new

        {new, _packets} = AbilityPackets.level_up_packets(character, 15, [])
        refute base in new
      end
    end

    test "an ability already known through the AMP is not added twice at level 18" do
      {class, _s, base, amp, _l} = hd(gated_rows())
      {new, _} = AbilityPackets.level_up_packets(%{id: 1, class: class, level: 18}, 17, [amp])
      refute base in new
    end
  end

  describe "with_defaults/2 (the login's sets)" do
    test "each set keeps the gated abilities its own AMPs grant, whichever set is active" do
      for {class, _spell4, base, amp, _level} <- gated_rows() do
        character = %{class: class, level: 25}
        empty = BezgelorDb.ActionSets.empty_set()

        state = %{
          BezgelorDb.ActionSets.new_state()
          | active: 0,
            sets: %{
              # set 0 (active) holds the ability without the AMP; set 1 with it
              0 => %{empty | slots: %{0 => base}, tiers: %{base => 2}},
              1 => %{empty | amps: [amp], slots: %{0 => base}, tiers: %{base => 2}}
            }
        }

        st = AbilityPackets.with_defaults(state, character)
        assert st.sets[0].slots == %{}
        assert st.sets[0].tiers == %{}
        assert st.sets[1].slots == %{0 => base}
        assert st.sets[1].tiers == %{base => 2}

        # with set 1 active, the same
        st = AbilityPackets.with_defaults(%{state | active: 1}, character)
        assert st.sets[0].slots == %{}
        assert st.sets[1].slots == %{0 => base}
      end
    end

    test "amp_granted/2 is the gated part of abilities/2" do
      for {class, _spell4, base, amp, _level} <- gated_rows() do
        character = %{class: class, level: 25}
        assert AbilityPackets.amp_granted(character, [amp]) == [base]
        assert AbilityPackets.amp_granted(character, []) == []
        assert AbilityPackets.amp_granted(%{class: class, level: 15}, [amp]) == []
      end
    end
  end
end
