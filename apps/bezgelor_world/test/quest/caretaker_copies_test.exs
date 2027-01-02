defmodule BezgelorWorld.Quest.CaretakerCopiesTest do
  @moduledoc """
  The Caretaker of Augment Facility X426 (Whitevale, quests 5823 to 5827; GitHub #2662, reports 3215 and 3415) is four
  creatures, each shown once its own quest is achieved (Creature2 `prerequisiteIdVisibility` 8861 to 8864). All four
  stood at the marker of Indoctrination Denied (5824), so a player saw two there after it, and up to four later.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  # {creature, the quest its visibility names, that quest's receiver location (WorldLocation2 19460 to 19463)}
  @copies [
    {26_056, 5823, {2289.445, -1028.556, 465.637}},
    {26_058, 5824, {2342.984, -1038.775, 750.489}},
    {26_059, 5825, {1925.586, -1003.617, 525.459}},
    {26_060, 5826, {2163.461, -1011.933, 313.0}}
  ]

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    {:ok, defs: defs}
  end

  for {creature, quest, place} <- @copies do
    test "#{creature} stands once, where #{quest} is handed in", %{defs: defs} do
      assert [unit] = Enum.filter(defs, &(&1.creature_id == unquote(creature)))
      [x, y, z] = unit.position
      {a, b, c} = unquote(Macro.escape(place))
      assert :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2) < 1.0
    end
  end
end
