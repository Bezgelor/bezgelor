defmodule BezgelorWorld.Lore.SightedJournalsTest do
  @moduledoc """
  Journals no world capture has, where Jabbithole's users saw them (https://datacube.nexus; `designed_scenery.json`).
  The player report of a missing journal is #1937.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Lore
  alias BezgelorWorld.Lore.Datacubes
  alias BezgelorWorld.Zone.Creatures

  # {world, Creature2, journal (DatacubeVolume), the metre it was seen in (x, z)}
  @journals [
    {22, 33_704, 27, {-4948, 307}},
    {51, 40_826, 127, {1774, -724}},
    {51, 40_842, 128, {2130, -720}},
    {51, 40_843, 129, {2644, -523}},
    {51, 40_845, 142, {2453, -300}}
  ]

  defp units(world, creature) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    for d <- defs, d.creature_id == creature, do: d
  end

  test "each journal lies once in the metre it was seen in, and a press opens its entry" do
    for {world, creature, volume, {mx, mz}} <- @journals do
      assert [%{position: [x, _y, z]} = unit] = units(world, creature), "journal #{creature}"
      # (the sightings have their fractions cut off)
      assert {trunc(x), trunc(z)} == {mx, mz}, "journal #{creature}"
      assert unit.entity_type == 10

      # A press with the client's 2 s activate cast (`Zone.LoreHooks` passes the unit's checklist index).
      assert {:ok, state, [%{kind: :volume, id: ^volume, complete?: true}]} =
               Datacubes.pickup(%{}, creature, unit[:quest_checklist_idx] || 0, :cast)

      assert state == %{{:volume, volume} => 1}
      assert [_one] = Lore.volume(volume).datacubes
    end
  end
end
