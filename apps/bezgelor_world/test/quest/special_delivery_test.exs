defmodule BezgelorWorld.Quest.SpecialDeliveryTest do
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorWorld.Quest.MemoryStore

  @reported {3041.1, -1034.6, 749.5}
  @supplies [26_429, 26_667, 26_668]

  setup do
    zone = start_zone(world_id: 51, instance_id: System.unique_integer([:positive]))
    # seven on the marker's ring, three where the archive saw one, up to 90 m away
    crates = Enum.flat_map(@supplies, &creatures_of(zone, &1, @reported, 120.0))
    assert length(crates) == 10

    {:ok, zone: zone, crates: crates}
  end

  test "the Dominion daily collects each supply once when approached at ground level", %{
    zone: zone,
    crates: crates
  } do
    {id, player} = enter_with_quest(zone, 9105, 166)
    first = Enum.find(crates, &(&1.entity.position == {3040.124, -1034.473, 746.783}))
    {x, y, z} = first.entity.position
    unit = first.entity.guid

    move(zone, player, {x, y + 10.0, z})
    assert progress(id, 9105) == [0]

    move(zone, player, @reported)
    assert progress(id, 9105) == [0]

    move(zone, player, {x + 0.5, y, z})
    assert progress(id, 9105) == [1]
    assert_receive {:connection_message, {:hide_creature, ^unit}}

    move(zone, player, @reported)
    move(zone, player, {x + 0.5, y, z})
    assert progress(id, 9105) == [1]

    for {crate, count} <- Enum.with_index(List.delete(crates, first), 2) do
      {cx, cy, cz} = crate.entity.position
      # Approach each crate independently without crossing any other crate's pickup radius.
      move(zone, player, {cx, cy + 25.0, cz})
      move(zone, player, {cx + 0.5, cy, cz})
      assert progress(id, 9105) == [count]
    end

    assert get_in(MemoryStore.dump(id), [:quests, 9105, :state]) == 2
  end

  # The supplies' rows are tied to the Exile quest (questAnimStateId 5837): to a player with the Dominion one the
  # client shows neither a use nor, with uiFlags 0x80 and 0x20, a name or a way to select them (#1197).
  test "every supply is sent so that it can be selected and bears its name", %{crates: crates} do
    for crate <- crates do
      {:ok, row} = BezgelorData.Store.get_creature_full(crate.entity.creature_id)
      assert row.questAnimStateId == 5837
      assert (row.uiFlags &&& 0xA0) == 0xA0

      packets = BezgelorProtocol.CreatureView.packets_for(crate)

      assert {:server_unit_flags, <<guid::little-32, flags::little-32, ui_flags::little-32>>} =
               List.keyfind(packets, :server_unit_flags, 0),
             "no ServerUnitFlags for #{crate.entity.creature_id}"

      assert guid == crate.entity.guid
      assert flags == row.flags
      assert ui_flags == (row.uiFlags &&& bnot(0xA0))
    end
  end

  test "the Exile daily still needs the normal activation on the same supply", %{
    zone: zone,
    crates: [crate | _]
  } do
    {id, player} = enter_with_quest(zone, 5837, 167)
    {x, y, z} = crate.entity.position
    move(zone, player, {x + 0.5, y, z})
    assert progress(id, 5837) == [0]

    Instance.activate_unit(zone, player, crate.entity.guid, :cast, 1)
    assert eventually(fn -> progress(id, 5837) == [1] end, 1_500)
  end

  defp enter_with_quest(zone, quest, faction) do
    id = 158_100 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})

    {id,
     enter(zone, connection(),
       position: @reported,
       id: id,
       character: [faction_id: faction, level: 27, class: 7]
     )}
  end

  defp move(zone, player, position) do
    Instance.player_moved(zone, player, position, nil)
    _ = Instance.info(zone)
  end

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])
end
