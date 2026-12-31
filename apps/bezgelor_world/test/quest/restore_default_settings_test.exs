defmodule BezgelorWorld.Quest.RestoreDefaultSettingsTest do
  @moduledoc """
  GitHub #2762 (reports 3314, 3328): "Restore Default Settings" (6647, objective 11555) counts four casts of Spell4
  35436 on Hijacked Eldan Probes 31474 in the Diluvian Depths. The spell removes the probe it resets (DespawnUnit, after
  4 s) and the capture has two probes, so every player waited for probes to come back. Two more stand on the patrol path
  (spline 9638) of a captured one, and six where the users of an archive saw probes: three on paths of the client's that
  nobody walked, three at places of their own.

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
  @walked [9639, 14_191, 14_192]
  # The middle of the cave's patrol paths.
  @cave {-820.0, -640.0, -3520.0}
  # Where one of the added probes stands, and where the captured one of path 9638 starts.
  @standing {-793.351, -640.811, -3510.033}
  @walking {-818.8, -637.7, -3540.6}
  @far {-24.0, 12.0}

  test "ten probes are in the cave: the two captured, two on a captured one's path and six where the archive saw them" do
    zone = cave()
    {:ok, objective} = Store.get_quest_objective(@objective)
    probes = creatures_of(zone, @probe, @cave, 400.0)

    assert length(probes) == 10
    assert length(probes) > 2 * objective.count
    assert length(added(:guessed)) == 2
    assert length(added(:seen)) == 6

    for %{position: at} <- added(:guessed) do
      assert to_path(at, @path) < 0.5
    end
  end

  test "three of the six walk a path of the client's that no other unit walks" do
    walkers =
      for %{patrol_path_id: path} = s when is_integer(path) <- added(:seen),
          do: {path, s.position}

    assert Enum.sort(Enum.map(walkers, &elem(&1, 0))) == @walked

    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(@world)
    others = for s <- captured, do: s[:patrol_path_id]

    assert Enum.filter(@walked, &(&1 in others)) == []

    for {path, start} <- walkers do
      {:ok, %{nodes: [first | _]}} = Store.get_spline(path)
      assert dist(start, {first.position0, first.position1, first.position2}) < 0.01
    end
  end

  test "none of the six stands on another probe's path or beside another probe" do
    standing = for s <- added(:seen), is_nil(s[:patrol_path_id]), do: s.position
    assert length(standing) == 3

    for at <- standing, path <- [9632, @path | @walked] do
      assert to_path(at, path) > 5.0,
             "#{inspect(at)} stands #{to_path(at, path)} m from path #{path}"
    end

    others = for s <- added(:guessed) ++ added(:seen), do: s.position
    for at <- standing, other <- others, other != at, do: assert(dist(at, other) > 20.0)
  end

  test "a probe with a path of the six walks it" do
    zone = cave()
    [%{position: start} | _] = for s <- added(:seen), s[:patrol_path_id] == 14_191, do: s
    probe = probe_at(zone, start)
    quest_player(zone, probe, @far)

    assert walks?(zone, probe, start), "it had not left #{inspect(start)} after 10 s"
    assert to_path(creature(zone, probe).entity.position, 14_191) < 1.0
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
    start = creature(zone, probe).entity.position
    quest_player(zone, probe, @far)

    assert walks?(zone, probe, start), "10 s after it came back it had not left #{inspect(start)}"
  end

  defp walks?(zone, probe, start) do
    on_its_way? = fn ->
      %{ai: ai, entity: entity} = creature(zone, probe)
      ai.state == :patrol and dist(entity.position, start) > 3.0
    end

    eventually(on_its_way?, 10_000)
  end

  # The probes of designed_spawns.json: the two `:guessed` ones, and the six of the archive (`:seen`).
  defp added(which) do
    for s <- BezgelorWorld.DesignedSpawns.for_world(@world),
        s.creature_id == @probe,
        String.ends_with?(s.label, ": guess") == (which == :guessed),
        do: %{s | position: List.to_tuple(s.position)}
  end

  # How far a point is from the line through a spline's nodes, seen from above.
  defp to_path({x, _, z}, spline) do
    {:ok, %{nodes: nodes}} = Store.get_spline(spline)

    nodes
    |> Enum.map(&{&1.position0, &1.position2})
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [{ax, az}, {bx, bz}] ->
      {dx, dz} = {bx - ax, bz - az}
      length = dx * dx + dz * dz

      t =
        if length == 0,
          do: 0.0,
          else: max(0.0, min(1.0, ((x - ax) * dx + (z - az) * dz) / length))

      :math.sqrt((x - ax - t * dx) ** 2 + (z - az - t * dz) ** 2)
    end)
    |> Enum.min()
  end

  defp cave,
    do: start_zone(world_id: @world, instance_id: 854_000 + System.unique_integer([:positive]))

  defp probe_at(zone, at) do
    [probe | _] =
      zone |> creatures_of(@probe, at, 60.0) |> Enum.sort_by(&dist(&1.entity.position, at))

    probe.entity.guid
  end

  # A player with the quest, 8 m from the probe, or where it does not notice them (`@far`).
  defp quest_player(zone, probe, {dx, dz} \\ {5.0, 6.0}) do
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
        position: {x + dx, y, z + dz},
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
