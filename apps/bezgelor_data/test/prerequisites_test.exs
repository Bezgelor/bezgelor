defmodule BezgelorData.PrerequisitesTest do
  # These tests put rows of their own into the shared store.
  use ExUnit.Case, async: false

  alias BezgelorData.{Abilities, Prerequisites}

  @moduletag :no_client_data
  @prerequisites :bezgelor_data_prerequisites
  @slots :bezgelor_data_action_slot_prereqs
  # Ids above every row of the client's table.
  @first 9_000_000

  # A row of the test's own. Conditions are {type, comparison, object, value}.
  defp row(n, conditions, flags \\ 0) do
    id = @first + n

    columns =
      for {{type, comparison, object, value}, i} <- Enum.with_index(conditions),
          {name, v} <- [
            prerequisiteTypeId: type,
            prerequisiteComparisonId: comparison,
            objectId: object,
            value: value
          ],
          into: %{ID: id, flags: flags},
          do: {:"#{name}#{i}", v}

    :ets.insert(@prerequisites, {id, columns})
    on_exit(fn -> :ets.delete(@prerequisites, id) end)
    id
  end

  test "each comparison reads as the client's evaluator has it" do
    # comparison => its answer for a value below, at and above 5
    for {comparison, answers} <- %{
          1 => [false, true, false],
          2 => [true, false, true],
          3 => [false, false, true],
          4 => [false, true, true],
          5 => [true, false, false],
          6 => [true, true, false]
        } do
      assert for(actual <- 4..6, do: Prerequisites.compare(comparison, actual, 5)) == answers
      id = row(comparison, [{177, comparison, 0, 5}])
      assert for(level <- 4..6, do: Prerequisites.at_level(id, level)) == answers
    end

    assert Prerequisites.compare(0, 5, 5) == :unhandled
    assert Prerequisites.at_level(row(0, [{177, 0, 0, 5}]), 5) == :unknown
  end

  test "every condition of a row counts, and its flags join them" do
    between = [{177, 4, 0, 10}, {1, 6, 0, 20}]

    assert for(level <- [9, 10, 20, 21], do: Prerequisites.at_level(row(1, between), level)) == [
             false,
             true,
             true,
             false
           ]

    either = row(2, [{177, 4, 0, 30}, {177, 1, 0, 5}], 1)

    assert for(level <- [4, 5, 6, 30], do: Prerequisites.at_level(either, level)) == [
             false,
             true,
             false,
             true
           ]
  end

  test "a condition on something else leaves the answer open, unless the level settles it" do
    both = row(1, [{177, 4, 0, 10}, {178, 1, 46, 100}])
    assert Prerequisites.at_level(both, 9) == false
    assert Prerequisites.at_level(both, 10) == :unknown

    either = row(2, [{177, 4, 0, 10}, {178, 1, 46, 100}], 1)
    assert Prerequisites.at_level(either, 9) == :unknown
    assert Prerequisites.at_level(either, 10) == true
  end

  test "a nested prerequisite is followed, and NotEqual turns it round" do
    ten = row(1, [{177, 4, 0, 10}])

    assert for(level <- [9, 10], do: Prerequisites.at_level(row(2, [{11, 1, ten, 0}]), level)) ==
             [false, true]

    assert for(level <- [9, 10], do: Prerequisites.at_level(row(3, [{11, 2, ten, 0}]), level)) ==
             [true, false]

    refute Prerequisites.at_level(row(4, [{11, 1, 0, 0}]), 50)

    round = row(5, [{11, 1, @first + 5, 0}])
    assert Prerequisites.at_level(round, 50) == :unknown
  end

  test "no prerequisite always passes, and a row that is not there never does" do
    assert Prerequisites.at_level(0, 1)
    assert Prerequisites.at_level(nil, 1)
    refute Prerequisites.at_level(@first + 99, 50)
  end

  test "an action slot opens as its whole prerequisite says, not as its first value does" do
    slot = 9_000
    id = @first + 500

    opens = fn conditions, flags ->
      prerequisite = row(1, conditions, flags)
      :ets.insert(@slots, {id, %{ID: id, slotIndex: slot, prerequisiteIdUnlock: prerequisite}})
      on_exit(fn -> :ets.delete(@slots, id) end)
      unlock = Abilities.slot_unlocks()[slot]

      for level <- [1, 7, 8, 15, 50] do
        open? = unlock == :always or (is_integer(unlock) and level >= unlock)

        assert Abilities.slot_unlocked?(slot, level) == open?,
               "level #{level} of #{inspect(unlock)}"
      end

      unlock
    end

    assert opens.([{177, 4, 0, 7}], 0) == 7
    # "greater than 7" opens at 8
    assert opens.([{177, 3, 0, 7}], 0) == 8
    # the second condition is the one that holds longest
    assert opens.([{177, 4, 0, 7}, {177, 4, 0, 15}], 0) == 15
    # either of the two
    assert opens.([{177, 4, 0, 15}, {177, 4, 0, 8}], 1) == 8
    assert opens.([{178, 1, 46, 100}], 0) == :always
    assert opens.([{177, 4, 0, 100}], 0) == :never
    refute Abilities.slot_unlocked?(slot + 1, 50)
  end
end
