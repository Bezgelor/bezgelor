defmodule BezgelorWorld.Quest.BouldersToPebblesTest do
  @moduledoc """
  Boulders to Pebbles (7572 Exile, 7573 Dominion; Crimson Badlands; GitHub #3892): "Collect Dusty Chips from the Shards
  of Aggregor" (VirtualCollect, 22 of virtual item 390) could not move, because no Shard of Aggregor (36138) stood
  anywhere. They stand along Aggregor's Gulch, where the archive of retail sightings and the recordings have them
  (https://www.youtube.com/watch?v=vJ6zW65HGVA&t=786, 13:06 to 16:08: 14 kills there finish the step).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 2997
  @shard 36_138
  @chips 390
  @count 22
  # Chips the player has at the start. The general draw (`KillDrops`) gives 1.43 chips a Shard here, 15.6 Shards for all
  # 22 but more than the 19 that stand there once in a hundred runs; the last 12 never come near that.
  @before 10
  @gulch {-22_300.0, -988.0, -28_080.0}

  for {quest, faction, side} <- [{7572, 167, "an Exile"}, {7573, 166, "a Dominion"}] do
    test "#{side} player finishes #{quest} on the Shards of the gulch" do
      quest = unquote(quest)
      id = 76_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: [@before],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @world,
          instance_id: 860_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      shards = creatures_of(zone, @shard, @gulch, 250.0)
      assert length(shards) >= 14, "#{length(shards)} Shards of Aggregor in the gulch"

      guid =
        enter(zone, connection(),
          id: id,
          position: hd(shards).entity.position,
          health: 1_000_000,
          character: [level: 50, faction_id: unquote(faction)]
        )

      progress = fn -> hd(get_in(MemoryStore.dump(id), [:quests, quest, :objectives])) end

      # One Shard after another, each bag taken where it lies, until the step has its chips.
      {kills, chips} =
        Enum.reduce_while(shards, {0, @before}, fn %{entity: shard}, {kills, chips} ->
          Instance.player_moved(zone, guid, shard.position, nil)
          damage(zone, shard.guid, guid, 10_000_000)
          assert eventually(fn -> dead?(zone, shard.guid) end, 3_000)

          left = zone |> bags() |> Enum.map(& &1.drop.count) |> Enum.sum()
          Instance.loot(zone, guid, :vacuum)
          chips = min(chips + left, @count)

          assert eventually(fn -> progress.() == chips end, 3_000),
                 "#{progress.()} chips, not #{chips}"

          {if(chips == @count, do: :halt, else: :cont), {kills + 1, chips}}
        end)

      assert chips == @count, "#{chips} of #{@count} chips after #{kills} Shards"
      assert script_errors(zone) == []
    end
  end

  defp dead?(zone, guid), do: match?(%{entity: %{health: 0}}, Instance.get_creature(zone, guid))

  defp bags({world, instance}) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    Enum.filter(
      Instance.loot_list(pid).drops,
      &(&1.drop.kind == :virtual and &1.drop.item_id == @chips)
    )
  end
end
