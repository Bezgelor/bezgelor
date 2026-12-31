defmodule BezgelorWorld.Quest.RestoreDefaultSettingsTest do
  @moduledoc """
  GitHub #2762 (reports 3314, 3328): "Restore Default Settings" (6647, objective 11555) counts four casts of Spell4
  35436 on Hijacked Eldan Probes 31474 in the Diluvian Depths. The spell removes the probe it resets (DespawnUnit, after
  4 s) and the capture has two probes, so every player waited for probes to come back. Two more stand on the patrol path
  (spline 9638) of a captured one.

  A probe that came back was still under the spell that had reset it: 35436 leaves its knockdown and its look on the
  probe for as long as the probe is there, and the item takes only a probe that is not under it (Prerequisite 11558). So
  every probe could be reset once, by one player, and after that refused the item to everybody ("Prerequisites not
  met"); one that walks a path stood still.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [creature: 2, view: 2]

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}

  @quest 6_647
  @item 35_436
  @world 22
  @probe 31_474
  @objective 11_555
  @path 9638
  # The middle of the cave's patrol paths.
  @cave {-820.0, -640.0, -3520.0}
  # Where one of the added probes stands, and where the captured one of path 9638 starts.
  @standing {-793.351, -640.811, -3510.033}
  @walking {-818.8, -637.7, -3540.6}

  test "as many probes stand in the cave as the objective counts, the added ones on a probe's own path" do
    zone = start_zone(world_id: @world, instance_id: 854_000 + System.unique_integer([:positive]))
    {:ok, objective} = Store.get_quest_objective(@objective)

    assert length(creatures_of(zone, @probe, @cave, 150.0)) == objective.count

    {:ok, %{nodes: nodes}} = Store.get_spline(@path)

    added =
      for s <- BezgelorWorld.DesignedSpawns.for_world(@world),
          s.creature_id == @probe,
          do: List.to_tuple(s.position)

    assert length(added) == 2

    for at <- added do
      assert Enum.any?(nodes, &(dist(at, {&1.position0, &1.position1, &1.position2}) < 0.5))
    end
  end

  test "a probe that was reset takes the item again when it is back" do
    zone = cave()
    probe = probe_at(zone, @standing)
    reset(zone, probe)

    again = quest_player(zone, probe)
    press(zone, again, probe)
    packets = collect_until(:server_quest_objective_update, 3_000)

    assert refusals(packets) == [], "the item was refused: #{inspect(refusals(packets))}"

    assert List.keymember?(packets, :server_quest_objective_update, 0),
           "the second reset did not count"
  end

  test "a probe that was reset on its path walks it again when it is back" do
    zone = cave()
    probe = probe_at(zone, @walking)
    reset(zone, probe)
    quest_player(zone, probe)

    start = creature(zone, probe).entity.position
    walked = fn -> dist(creature(zone, probe).entity.position, start) > 2.0 end
    assert eventually(walked, 10_000), "10 s after it came back it had not left #{inspect(start)}"
  end

  defp cave,
    do: start_zone(world_id: @world, instance_id: 854_000 + System.unique_integer([:positive]))

  defp probe_at(zone, at) do
    [probe | _] =
      zone |> creatures_of(@probe, at, 60.0) |> Enum.sort_by(&dist(&1.entity.position, at))

    probe.entity.guid
  end

  # A player with the quest, 8 m from the probe.
  defp quest_player(zone, probe) do
    id = System.unique_integer([:positive])
    {:ok, info} = Info.get(@quest)
    none = Enum.map(info.objectives, fn _ -> 0 end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: none,
      reset: nil
    })

    {x, y, z} = creature(zone, probe).entity.position
    conn = connection()
    character = [class: 5, level: 15, faction_id: 166]

    guid =
      enter(zone, conn,
        id: id,
        position: {x + 5.0, y, z + 6.0},
        health: 80_000,
        character: character
      )

    view(probe, conn)
    guid
  end

  defp press(zone, guid, probe) do
    cast = %{
      spell4_id: @item,
      target_id: probe,
      client_cast_id: 1,
      confirm_cast: true,
      position: {0.0, 0.0, 0.0}
    }

    Instance.cast_objective_ability(zone, guid, cast)
  end

  # One player resets the probe and leaves; the probe goes (4 s later) and its next life begins.
  defp reset(zone, probe) do
    first = quest_player(zone, probe)
    press(zone, first, probe)

    assert eventually(fn -> creature(zone, probe)[:despawned] == true end, 8_000),
           "the first reset did not take the probe away"

    Instance.leave(zone, first)

    send(zone_pid(zone), {:respawn_creature, probe})
    assert eventually(fn -> creature(zone, probe)[:despawned] == false end, 1_000)
    collect_packets(50)
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp collect_until(opcode, ms, seen \\ [], waited \\ 0) do
    seen = seen ++ collect_packets_for(200)

    if waited >= ms or List.keymember?(seen, opcode, 0) or refusals(seen) != [],
      do: seen,
      else: collect_until(opcode, ms, seen, waited + 200)
  end

  # The CastResults of the item the server sent (281: "Prerequisites not met").
  defp refusals(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, @item, reader} = PacketReader.read_bits(reader, 18)
      {:ok, result, _} = PacketReader.read_bits(reader, 9)
      result
    end
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
