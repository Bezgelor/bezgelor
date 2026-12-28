defmodule BezgelorWorld.Zone.CrashedShipCircuitsTest do
  @moduledoc """
  "Danger! High Voltage" (Exile 8096, Dominion 7682; issue 3267): the step to repair the ship's Power Circuits names a
  TargetGroup (4685) with one of the Dominion's six circuits alone. Each of a ship's six counts, and a false one only for
  the hidden count of the false ones.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore}

  # {quest, faction, the repair step, the hidden step of the false ones, the circuits, the false ones, the hall's middle}
  @sides [
    {8096, 167, 14_622, 14_624, [50_601, 50_603, 50_604, 50_605, 50_606, 50_607],
     [50_608, 50_609, 50_610, 50_695, 50_697], {1977.0, -1488.0, -4035.0}},
    {7682, 166, 13_965, 14_495, [37_853, 39_974, 39_975, 39_976, 39_977, 39_978],
     [39_985, 39_993, 39_996], {1477.0, -1488.0, -4035.0}}
  ]

  # (seven casts of 3 s)
  @moduletag timeout: 120_000

  for {quest, faction, repair, hidden, circuits, false_ones, at} <- @sides do
    test "#{quest}: six circuits do the step, a false one does not" do
      {quest, at} = {unquote(quest), unquote(Macro.escape(at))}
      {:ok, info} = Info.get(quest)
      index = fn step -> Enum.find_index(info.objectives, &(&1.id == step)) end
      {repair, hidden} = {index.(unquote(repair)), index.(unquote(hidden))}
      assert is_integer(repair) and is_integer(hidden)

      id = 79_400 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      # The generator is on: the steps before the repair are done.
      done =
        for {o, i} <- Enum.with_index(info.objectives), do: if(i < repair, do: o.count, else: 0)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: done,
        checklist: %{},
        reset: nil
      })

      progress = fn i -> MemoryStore.dump(id).quests[quest].objectives |> Enum.at(i) end

      zone = start_zone(world_id: 1061, instance_id: 871_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 48, faction_id: unquote(faction), race: 1],
          health: 5_000_000
        )

      # Used as the client does, by the unit's own spell (3 s): the use counts when the cast is through.
      use_one = fn creature, counts ->
        [unit | _] = creatures_of(zone, creature, at, 120.0)
        before = progress.(counts)
        Instance.player_relocated(zone, guid, unit.entity.position, nil)
        Instance.activate_unit(zone, guid, unit.entity.guid)

        assert eventually(fn -> progress.(counts) == before + 1 end, 10_000),
               "#{creature} did not count"
      end

      :ok = BezgelorWorld.GodMode.set(guid, true)
      on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)

      use_one.(hd(unquote(false_ones)), hidden)
      assert progress.(repair) == 0

      for circuit <- unquote(circuits), do: use_one.(circuit, repair)
      assert progress.(repair) == 6
      assert progress.(hidden) == 1
    end
  end
end
