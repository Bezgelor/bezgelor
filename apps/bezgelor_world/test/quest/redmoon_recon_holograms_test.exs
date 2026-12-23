defmodule BezgelorWorld.Quest.RedmoonReconHologramsTest do
  @moduledoc """
  "Redmoon Recon" (Exile 10591, Dominion 10566), Wigwalli Village in Whitevale, GitHub #2601, report 3169: the two
  hologram tables beside the Log Compiler (75365) were empty. The recording made of the comm logs shows Mordechai
  Redmoon (75206) and Laveka (75207): a player sees them once the logs are collected (visibility prerequisite 43745,
  objective 1 of either quest).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore}

  @exile_quest 10_591
  @dominion_quest 10_566
  @mordechai 75_206
  @laveka 75_207
  @compiler 75_365
  @village {3733.0, -929.6, -565.3}
  # Each hologram table's map prop and the height of its plate over it.
  @tables [{3733.28, -929.638, -563.584}, {3733.233, -929.657, -566.974}]
  @plate 1.33

  setup do
    id = 84_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    {:ok,
     id: id,
     zone: start_zone(world_id: 51, instance_id: 877_000 + System.unique_integer([:positive]))}
  end

  test "each hologram stands on the plate of its table, turned to the Log Compiler", %{zone: zone} do
    [compiler] = creatures_of(zone, @compiler, @village, 20.0)
    {cx, _, _} = compiler.entity.position

    placed =
      for creature_id <- [@mordechai, @laveka] do
        assert [%{entity: %{position: {x, y, z}, rotation: {yaw, _, _}}}] =
                 creatures_of(zone, creature_id, @village, 20.0)

        assert [{_, table_y, _} = table] =
                 Enum.filter(@tables, fn {tx, _, tz} ->
                   abs(tx - x) < 0.1 and abs(tz - z) < 0.1
                 end)

        assert_in_delta y, table_y + @plate, 0.05
        # A unit looks along {-sin yaw, -cos yaw}.
        assert cx > x and -:math.sin(yaw) > 0.99
        table
      end

    assert Enum.sort(placed) == Enum.sort(@tables)
  end

  for {side, quest, faction} <- [
        {"Exile", @exile_quest, 167},
        {"Dominion", @dominion_quest, 166}
      ] do
    test "an #{side} player sees them once the comm logs are collected, and after the quest", %{
      id: id,
      zone: zone
    } do
      quest = unquote(quest)
      {:ok, info} = Info.get(quest)
      [kills, logs, compile] = Enum.map(info.objectives, &Info.max_progress/1)

      both = [@mordechai, @laveka]

      # {the quest in the log: state 1 accepted, 2 achieved, 3 completed; what the player sees}
      cases = [
        {nil, []},
        {{quest, 1, [kills, logs - 1, 0]}, []},
        {{quest, 1, [kills, logs, 0]}, both},
        {{quest, 2, [kills, logs, compile]}, both},
        {{quest, 3, [kills, logs, compile]}, both}
      ]

      for {{held, seen}, n} <- Enum.with_index(cases) do
        guid = join(zone, id + n, unquote(faction), held)
        assert eventually(fn -> in_view(zone, guid) == seen end, 5_000), inspect(held)
      end
    end
  end

  defp join(zone, id, faction, held) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    with {quest_id, state, objectives} <- held do
      MemoryStore.save_quest(id, %{
        id: quest_id,
        state: state,
        flags: 0,
        objectives: objectives,
        reset: nil
      })
    end

    enter(zone, connection(),
      id: id,
      position: @village,
      character: [level: 50, faction_id: faction]
    )
  end

  # The holograms the server lets the player see.
  defp in_view(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    for creature_id <- [@mordechai, @laveka],
        unit <- creatures_of(zone, creature_id, @village, 20.0),
        not MapSet.member?(hidden, unit.entity.guid),
        do: creature_id
  end
end
