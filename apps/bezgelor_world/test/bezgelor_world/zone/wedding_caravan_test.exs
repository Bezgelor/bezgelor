defmodule BezgelorWorld.Zone.WeddingCaravanTest do
  @moduledoc """
  "Where Have All the Groomsmen Gone?" (5539), QuestObjective 8204 "Find the wedding party caravan":
  ActivateEntity over TargetGroup 7645, Lopp Groomsman 24218 alone, who has no activate spell, prompt or
  gossip, so arriving at the caravan did nothing (player reports 462, 469, 2225 and 2261). Coming up to him finds the
  caravan (`BezgelorWorld.Scripts.LoppGroomsmen`), wherever around him the reporters stood.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.LoppGroomsmen
  alias BezgelorWorld.Zone.Instance

  # The groomsman 24218 at the caravan (`BezgelorWorld.Scripts.LoppGroomsmen`, WorldLocation2 17755).
  @caravan {3793.674, -955.021, -719.848}
  # Where player report 469 was filed, at the caravan.
  @report_spot {3794.5, -955.1, -720.2}
  # Where player report 2261 was filed with both visible objectives at zero.
  @groomsman_report_spot {3796.9, -957.0, -717.2}
  # Where player report 2225 was filed (issue #1035), level 26, objectives 8204 and 8307 at zero.
  @issue_1035_spot {3795.9, -955.9, -720.2}
  # 15 m short of the caravan, on the way from the groomsmen.
  @way_in {3781.0, -955.0, -712.0}
  setup tags do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: 5539,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], LoppGroomsmen, nil},
          {:creature, [25_637], LoppGroomsmen.Pumera, nil},
          {:creature, [24_218], LoppGroomsmen.Lookout, nil}
        ],
        load_timeout: 240_000
      )

    level = tags[:level] || 28

    guid =
      enter(zone, connection(),
        id: id,
        position: @way_in,
        character: [level: level, faction_id: 166],
        health: 5_000
      )

    collect_packets(200)
    {:ok, id: id, zone: zone, guid: guid}
  end

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, 5539])

  # A client's position updates, 0.875 m apart (125 ms at 7 m/s), from `from` to `to`.
  defp walk(zone, guid, {fx, fy, fz}, {tx, ty, tz}) do
    steps = max(1, ceil(:math.sqrt((fx - tx) ** 2 + (fz - tz) ** 2) / 0.875))

    for i <- 1..steps do
      t = i / steps
      position = {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)}
      Instance.player_moved(zone, guid, position, nil)
    end

    _ = Instance.info(zone)
    :ok
  end

  defp found?(id), do: quest(id).objectives == [1, 0, 0, 0, 0, 0]

  for {report, spot, level} <- [
        {"2261", @groomsman_report_spot, 28},
        {"469", @report_spot, 28},
        {"2225 (#1035)", @issue_1035_spot, 26}
      ] do
    @tag level: level
    test "a player who walks to where report #{report} was filed finds the caravan", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      [_] = creatures_of(zone, 24_218, @caravan, 2.0)
      walk(zone, guid, @way_in, unquote(Macro.escape(spot)))
      assert eventually(fn -> found?(id) end, 5_000), "reaching the caravan gave no progress"
    end
  end

  test "the caravan is found within 7 m, not farther off", %{id: id, zone: zone, guid: guid} do
    {x, y, z} = @caravan
    walk(zone, guid, @way_in, {x - 8.0, y, z})
    refute eventually(fn -> found?(id) end, 2_000)

    walk(zone, guid, {x - 8.0, y, z}, {x - 6.0, y, z})
    assert eventually(fn -> found?(id) end, 5_000)
  end
end
