defmodule BezgelorWorld.Quest.CuttingThePowerExplosionTest do
  @moduledoc """
  "Cutting the Power" (Exile 8042, Grimvault; GitHub #2076): a Timed Explosive (39904) set off at a Corrupted Generator
  counted and only vanished. `BezgelorWorld.Scripts.CuttingThePower` has it explode.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script
  alias BezgelorWorld.Scripts.CuttingThePower

  @moduletag timeout: 300_000

  @quest 8042
  @explosive 39_904
  @bomb 38_052
  @detonation 41_142
  # The generator with checklist index 3 (`cutting_the_power_session_test.exs`).
  @entry {1268.954, -884.193, -984.147}
  @index 3

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The marker of this generator is used, its explosive is not.
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [1, 0],
      checklist: %{0 => 8},
      reset: nil
    })

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 41_000 + System.unique_integer([:positive]),
        scripts: [{:map, 1061, CuttingThePower, nil}],
        load_timeout: 60_000
      )

    explosive = eventually(fn -> explosive(zone) end, 20_000)
    assert explosive
    {x, y, z} = explosive.entity.position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [faction_id: 167, level: 50],
        health: 500_000
      )

    _ = collect_packets(300)
    {:ok, id: id, zone: zone, guid: guid, explosive: explosive}
  end

  test "an explosive set off counts its generator and explodes where it stood", ctx do
    at = ctx.explosive.entity.position

    Instance.activate_unit(ctx.zone, ctx.guid, ctx.explosive.entity.guid, :cast, 1)
    assert eventually(fn -> steps(ctx.id) == [1, 1] end, 8_000)

    bomb = eventually(fn -> bomb(ctx.zone, at) end, 2_000)
    assert bomb, "nothing explodes"
    assert bomb.entity.position == at
    assert bomb.entity.rotation == ctx.explosive.entity.rotation
    assert bomb.entity.display_info == ctx.explosive.entity.display_info

    # The blast comes with the end of the cast, for show (it hurts nobody), and the bomb stays a second longer.
    assert {:ok, %{cast_time: 3_000}} = Store.get(:spells, @detonation)
    assert_action(ctx.zone, {:cast, {:spawned, _}, @detonation, :self, [visual_only: true]})
    assert_action(ctx.zone, {:timer, {:gone, _}, 4_100, _})
    assert eventually(fn -> bomb(ctx.zone, at) == nil end, 8_000)

    assert script_errors(ctx.zone) == []
  end

  test "pressed twice, it explodes once", ctx do
    press = [
      %{guid: ctx.guid},
      Map.take(ctx.explosive.entity, [:guid, :creature_id, :position, :rotation]),
      :activate
    ]

    for _ <- 1..2, do: trigger(ctx.zone, "CuttingThePower", :on_activate, press)
    _ = Instance.info(ctx.zone)
    assert 1 == Enum.count(actions(ctx.zone), &match?({_, {:spawn, @bomb, _, _}}, &1))
  end

  test "the script is bound to the world of Grimvault" do
    assert Enum.any?(Script.Registry.lookup(:map, 1061), &(elem(&1, 0) == CuttingThePower))
  end

  defp explosive(zone) do
    Enum.find(
      creatures_of(zone, @explosive, @entry, 30.0),
      &(&1.spawn_def.quest_checklist_idx == @index)
    )
  end

  defp bomb(zone, at), do: zone |> creatures_of(@bomb, at, 1.0) |> List.first()

  defp steps(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest)).objectives
end
