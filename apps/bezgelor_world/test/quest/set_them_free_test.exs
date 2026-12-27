defmodule BezgelorWorld.Quest.SetThemFreeTest do
  @moduledoc """
  "Set Them Free" (5324, Kel Vishal, Galeras): the Osun's deaths give the keys (the hidden step 10603), and the captives'
  chains count for "Free groups of Captured Exiles" (7829), the deaths do not (GitHub #3661;
  `BezgelorWorld.Quest.ObjectiveRules.done_by_use?/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @galeras 51
  @overlord 14_600
  @chains 22_381
  @captives {5867.0, -885.4, -2045.0}

  setup do
    id = 53_240 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5324, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    zone =
      start_zone(world_id: @galeras, instance_id: 532_400 + System.unique_integer([:positive]), load_timeout: 240_000)

    {:ok, id: id, zone: zone}
  end

  defp quest(id), do: MemoryStore.dump(id).quests[5324]

  test "a killed Osun gives a key and frees nobody; three chains do the quest", %{id: id, zone: zone} do
    [overlord | _] = creatures_of(zone, @overlord, @captives, 60.0)
    player = enter(zone, connection(), id: id, position: @captives, character: [level: 21], luck: false)

    {:ok, :killed, _} = damage(zone, overlord.entity.guid, player, 100_000_000)
    assert eventually(fn -> match?([0, key] when key > 0, quest(id).objectives) end, 3_000)

    chains = Enum.take(creatures_of(zone, @chains, @captives, 140.0), 3)
    assert length(chains) == 3

    for {chain, n} <- Enum.with_index(chains, 1) do
      {x, y, z} = chain.entity.position
      Instance.player_moved(zone, player, {x + 1.0, y, z}, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, player, chain.entity.guid, :cast, n)
      assert eventually(fn -> hd(quest(id).objectives) == n end, 8_000), "chain #{n}: #{inspect(quest(id))}"
    end

    # Accepted (1) no more: achieved, for the hand-in.
    assert quest(id).state == 2
  end
end
