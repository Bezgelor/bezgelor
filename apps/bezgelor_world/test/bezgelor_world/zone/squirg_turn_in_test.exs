defmodule BezgelorWorld.Zone.SquirgTurnInTest do
  @moduledoc """
  Production report 477 (quest 8817 "The Squirg and I", Whitevale): the quest is complete and the
  player sees no way to hand it in. Quest2 8817 has no receiver location (WorldLocation2IdReceiver
  0) and no communicator call; its one receiver is the Odd Squirg 46670 ("Quest Receiver", no
  visibility prerequisite), which `designed_spawns.json` places beside the giver 46520 in the
  Blasted Fields, for who has done the step (`Zone.VisibilityGates`); the player's own squirg takes it in anywhere
  else (`Scripts.SquirgAttack`, `squirg_attack_test.exs`). The giver is hidden while 8811 or 8817 is in progress
  (prerequisite 18827).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  @quest 8817
  @receiver 46_670
  @world 51

  test "the Odd Squirg receiver receives the quest and has a spawn in Whitevale" do
    assert @receiver in Relations.receivers(@quest)
    assert [_ | _] = Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @receiver))
  end

  describe "in the zone" do
    setup do
      [spawn | _] = Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @receiver))
      spot = List.to_tuple(spawn.position)
      id = 72_800 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(world_id: @world, instance_id: 851_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone, spot: spot}
    end

    test "with the quest complete the receiver stands there and the player sees it",
         %{id: id, zone: zone, spot: spot} do
      conn = connection()

      guid =
        enter(zone, conn, id: id, position: spot, character: [level: 28, faction_id: 166])

      {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})

      receivers =
        zone
        |> Instance.creatures_in_range(spot, 10.0, true)
        |> Enum.filter(&(&1.entity.creature_id == @receiver))

      assert [squirg | _] = receivers
      refute MapSet.member?(Instance.hidden_units(zone, guid), squirg.entity.guid)
    end
  end
end
