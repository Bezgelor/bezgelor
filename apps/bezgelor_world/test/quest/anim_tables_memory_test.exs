defmodule BezgelorWorld.Quest.AnimTablesMemoryTest do
  @moduledoc """
  The tables of tied units (`ObjectiveRules.anim_stand_ins/0`) are built from the creatures that name a quest
  step, not from a copy of every creature. Each process that asks before the result is cached builds them
  itself: with a copy of the whole table each, a test run whose modules ask at once passed 8 GB and was killed.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.ObjectiveRules

  @key {ObjectiveRules, :anim_stand_ins}

  setup do
    before = :persistent_term.get(@key, nil)
    :persistent_term.erase(@key)
    on_exit(fn -> if before, do: :persistent_term.put(@key, before) end)
  end

  test "the rows the store picks are the ones a pass over the whole table finds" do
    picked = Store.list_referencing(:creatures_full, :questAnimStateId)

    all =
      Enum.filter(Store.list(:creatures_full), fn row ->
        is_number(row[:questAnimStateId]) and row[:questAnimStateId] > 0
      end)

    assert picked != []
    assert Enum.sort(picked) == Enum.sort(all)
  end

  test "building the tables does not copy the creature table" do
    # One copy of the table is the ceiling, measured here: the build must fit well below it.
    table_words = Enum.reduce(Store.list(:creatures_full), 0, &(:erts_debug.flat_size(&1) + &2))
    limit = div(table_words, 2)

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{size: limit, kill: true, error_logger: false})
        exit({:built, map_size(ObjectiveRules.anim_stand_ins())})
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 60_000

    refute reason == :killed, "the build passed #{limit} words, half of one copy of the creature table"
    assert {:built, count} = reason
    assert count > 0
  end
end
