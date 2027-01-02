defmodule BezgelorWorld.Quest.ExaniteExaminationTest do
  @moduledoc """
  "Exanite Examination" (6733), Auroria, Battleblood Trench (GitHub 988): "Collect $m(vitem=137) by
  destroying $m(creature=30872)" (QuestObjective 10434, VirtualCollect, TargetGroup 3578 = Osun Ore
  Deposit 30872). Players found the deposits invisible or unbreakable.

  A deposit is a HarvestUnit (entity type 5) without a gathering tradeskill (TradeskillHarvestingInfo 80,
  tier 0): a quest object that dies as a creature does. Its spawn carries no captured stats (only gathering
  nodes do), so the client was sent no health, level or BaseHealth: a unit it could not attack. Retail sent
  them: NexusForever's capture of Auroria has Health (stat 0) and Level (stat 10) for all 18 deposits, and
  for the Fallen Trees of Celestion, the other quest objects of this unit type.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @quest 6733
  @objective 10_434
  @deposit 30_872
  @accepted 1
  # Stat 0 Health, 10 Level; property 7 BaseHealth.
  @health 0
  @level 10
  @base_health 7

  setup do
    world_id = 986_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "ExaniteTest"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, pid: pid}
  end

  # The deposits of world 22 as the zone defines them.
  defp deposit_defs do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(22)
    Enum.filter(defs, &(&1[:creature_id] == @deposit))
  end

  test "the 18 deposits of Battleblood Trench are harvest units" do
    defs = deposit_defs()
    assert length(defs) == 18
    assert Enum.all?(defs, &(&1.entity_type == 5))
  end

  test "a deposit is sent with its health, maximum and level, so it can be attacked", ctx do
    [spawn_def | _] = deposit_defs()
    [x, y, z] = spawn_def.position
    send(ctx.pid, {:harvest_respawn, spawn_def})

    [deposit] =
      ctx.zone
      |> Instance.creatures_in_range({x, y, z}, 1.0)
      |> Enum.filter(&(&1.entity.creature_id == @deposit))

    %{health: health, max_health: max_health, level: level} = deposit.entity
    assert health > 0 and health == max_health
    assert level == 20

    packet = ServerEntityCreate.from_creature(deposit)
    assert packet.entity_type == 5
    assert {@health, 0, health} in packet.stats
    assert {@level, 0, level} in packet.stats
    assert {@base_health, max_health / 1.0, max_health / 1.0} in packet.properties
  end

  test "a destroyed deposit counts for nothing itself, the ore that fell off it does as it is picked up" do
    {:ok, info} = Info.get(@quest)
    objective = Enum.find(info.objectives, &(&1.id == @objective))

    assert ObjectiveRules.matches?(
             objective,
             {:kill, @deposit},
             Relations.target_groups(@deposit)
           )

    player = %{
      character: %{id: nil, level: 21},
      quests: QuestLog.new([%{id: @quest, state: @accepted, objectives: [0]}]),
      guid: 1
    }

    # (virtual item 137, the ore: it falls while the deposit is hit, `osun_ore_deposits_test.exs`)
    assert PlayerQuests.kill_drops(player, @deposit, nil) == []
    {player, _out} = PlayerQuests.creature_killed(player, @deposit)
    assert [%{id: @quest, objectives: [0]}] = QuestLog.active(player.quests)
    {player, _out} = PlayerQuests.virtual_looted(player, 137, 10, :kill)
    assert [%{id: @quest, objectives: [10]}] = QuestLog.active(player.quests)
  end
end
