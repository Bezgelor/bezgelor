defmodule BezgelorWorld.Quest.OpenWarDailiesTest do
  @moduledoc """
  The four dailies of level 50 that send a player into the other side's camp for a named officer and three of their
  soldiers: Snowy Sanction (10544, Exile) and Wintry Wetwork (10547, Dominion) in the Northern Wastes, Blood Red Sands
  (10550, Exile) and Extreme Prejudice (10553, Dominion) in the Crimson Badlands. None of them stood anywhere (#3633).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 180_000

  @exile 167
  @dominion 166
  @achieved 2

  # quest, world, the player's side, giver, officer, soldier, the officer's guards
  @dailies [
    {10_544, 1658, @exile, 75_070, 75_077, 75_076, []},
    {10_547, 1658, @dominion, 75_071, 75_075, 75_074, []},
    {10_550, 2997, @exile, 75_072, 75_081, 75_080, [75_126]},
    {10_553, 2997, @dominion, 75_073, 75_079, 75_078, [75_125]}
  ]

  setup do
    id = 83_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  defp everywhere(zone, creature), do: creatures_of(zone, creature, {0.0, 0.0, 0.0}, 100_000.0)

  defp kill(zone, guid, unit) do
    Instance.player_moved(zone, guid, unit.entity.position, nil)
    damage(zone, unit.entity.guid, guid, 100_000_000)
  end

  for {quest, world, side, giver, officer, soldier, guards} <- @dailies do
    test "#{quest}: the officer and three soldiers stand there and count", %{id: id} do
      {quest, side} = {unquote(quest), unquote(side)}
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

      zone = start_zone(world_id: unquote(world), instance_id: 920_000 + System.unique_integer([:positive]))
      assert [_giver] = everywhere(zone, unquote(giver))
      assert [officer] = everywhere(zone, unquote(officer))
      soldiers = everywhere(zone, unquote(soldier))
      assert length(soldiers) == 3
      assert Enum.all?(unquote(guards), &(length(everywhere(zone, &1)) == 2))

      guid =
        enter(zone, connection(),
          id: id,
          position: officer.entity.position,
          character: [level: 50, faction_id: side],
          health: 100_000_000
        )

      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

      kill(zone, guid, officer)
      assert eventually(fn -> quest(id, quest)[:objectives] == [1, 0] end, 5_000), inspect(quest(id, quest))

      for {unit, n} <- Enum.with_index(soldiers, 1) do
        kill(zone, guid, unit)
        assert eventually(fn -> quest(id, quest)[:objectives] == [1, n] end, 5_000), inspect(quest(id, quest))
      end

      assert quest(id, quest)[:state] == @achieved
      assert script_errors(zone) == []
    end
  end
end
