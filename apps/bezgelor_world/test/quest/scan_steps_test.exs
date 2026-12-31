defmodule BezgelorWorld.Quest.ScanStepsTest do
  @moduledoc """
  Quest steps done by scanning units with the scanbot (#1205). "Power up the Progenitor Archive Terminal by
  scanning the Eldan Pylons" (High Readings of Primal Logic 9274 and 9750, objective index 2) has no `data`,
  no TargetGroup and four markers. The client ties the step to its units by the units' own checklist bit: the
  scan info 786 (PathScientistCreatureInfo) and the Eldan Pylon 63094 both read it. The reported terminal
  (56799) is the quest's receiver, so it has nothing to offer until the pylons are scanned.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path
  alias BezgelorWorld.Quest.{MemoryStore, ScanSteps}

  @moduletag timeout: 300_000

  @defile 1061
  @dominion 166
  @scientist 2

  @readings 9274
  @archivist 56_778
  @terminal 56_799
  @pylon 63_094
  @terminal_at {4858.5, -971.5, -4010.8}

  @experiment 9288
  @conduit 63_397
  @lab_at {4807.5, -1271.0, -4065.4}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    Path.MemoryStore.reset(id)

    on_exit(fn ->
      MemoryStore.reset(id)
      Path.MemoryStore.reset(id)
    end)

    zone =
      start_zone(world_id: @defile, instance_id: 860_000 + System.unique_integer([:positive]))

    {:ok, id: id, zone: zone}
  end

  defp quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  defp join(zone, id, position) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 50, faction_id: @dominion, active_path: @scientist],
        health: 1_000_000
      )

    collect_packets(300)
    guid
  end

  defp beside(zone, guid, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    _ = Instance.info(zone)
  end

  defp summon(zone, guid) do
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
  end

  # The scan takes 3.2 s and the scanbot cools down 5 s after it.
  defp scan(zone, guid, unit, done?) do
    beside(zone, guid, unit)
    Instance.set_target(zone, guid, unit.entity.guid)
    presser = hold_scan(zone, guid)
    result = eventually(done?, 20_000)
    release_scan(presser)
    result
  end

  defp count(id, quest, index), do: Enum.at(progress(id, quest)[:objectives] || [], index, 0)

  # `{unit, PathScientistCreatureInfo}` of every scan mark sent in the next `ms`.
  defp marks(ms) do
    Process.sleep(ms)

    for {:server_path_scientist_add_creature_info_to_creature, data} <- collect_packets(0) do
      {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
      {:ok, info, _} = PacketReader.read_bits(r, 14)
      {unit, info}
    end
  end

  defp shown?(zone, guid, unit),
    do: not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

  test "High Readings of Primal Logic is done from the offer to the hand-in at the terminal", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @terminal_at)
    assert [_] = creatures_of(zone, @archivist, @terminal_at, 15.0)
    assert [terminal] = creatures_of(zone, @terminal, @terminal_at, 5.0)
    pylons = creatures_of(zone, @pylon, @terminal_at, 100.0)
    assert length(pylons) == 4

    Instance.quest_accept(zone, guid, @readings)
    assert eventually(fn -> progress(id, @readings)[:state] == 1 end, 3_000)

    # The first two steps are places: the parlour and its terminal.
    beside(zone, guid, terminal)

    assert eventually(
             fn ->
               beside(zone, guid, terminal)
               progress(id, @readings).objectives == [1, 1, 0]
             end,
             5_000
           ),
           inspect(progress(id, @readings))

    summon(zone, guid)

    for {pylon, n} <- Enum.with_index(pylons, 1) do
      assert scan(zone, guid, pylon, fn -> count(id, @readings, 2) == n end),
             "pylon #{n}: #{inspect(progress(id, @readings))}"

      # The client draws a scanned pylon powered up, by its checklist bit: it stays in view.
      assert shown?(zone, guid, pylon)
    end

    assert %{state: 2} = progress(id, @readings)

    beside(zone, guid, terminal)
    assert shown?(zone, guid, terminal)
    Instance.quest_complete(zone, guid, @readings, 0, false)
    assert eventually(fn -> progress(id, @readings).state == 3 end, 3_000)
  end

  test "each pylon is marked with the step's scan info, once, while the step is open", %{
    id: id,
    zone: zone
  } do
    quest(id, @readings, [1, 1, 0])
    guid = join(zone, id, @terminal_at)
    pylons = for p <- creatures_of(zone, @pylon, @terminal_at, 100.0), do: p.entity.guid

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    marked = for {unit, info} <- marks(3_000), unit in pylons, do: {unit, info}
    assert Enum.sort(marked) == Enum.sort(for unit <- pylons, do: {unit, 786})
  end

  test "a pylon is not marked and a scan of it counts nothing before the step is open", %{
    id: id,
    zone: zone
  } do
    far = {4872.3, -971.3, -3960.2}
    guid = join(zone, id, far)
    assert [pylon] = creatures_of(zone, @pylon, far, 5.0)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    Instance.set_target(zone, guid, pylon.entity.guid)
    hold_scan(zone, guid)
    refute Enum.any?(marks(6_000), fn {unit, _} -> unit == pylon.entity.guid end)
    assert progress(id, @readings) == %{}
  end

  test "a pylon scanned before the quest was dropped can be scanned again for it", %{
    id: id,
    zone: zone
  } do
    quest(id, @readings, [1, 1, 0])
    guid = join(zone, id, @terminal_at)
    [pylon | _] = creatures_of(zone, @pylon, @terminal_at, 100.0)
    summon(zone, guid)
    assert scan(zone, guid, pylon, fn -> count(id, @readings, 2) == 1 end)
    # A second scan of the same pylon counts nothing (the key held through the bot's cooldown).
    hold_scan(zone, guid)
    refute eventually(fn -> count(id, @readings, 2) > 1 end, 10_000)

    Instance.quest_abandon(zone, guid, @readings)
    assert eventually(fn -> progress(id, @readings)[:state] != 1 end, 3_000)
    [terminal] = creatures_of(zone, @terminal, @terminal_at, 5.0)
    beside(zone, guid, terminal)
    Instance.quest_accept(zone, guid, @readings)

    # (a step that is a place counts as the player moves there)
    assert eventually(
             fn ->
               beside(zone, guid, pylon)
               beside(zone, guid, terminal)
               progress(id, @readings)[:objectives] == [1, 1, 0]
             end,
             5_000
           ),
           inspect(progress(id, @readings))

    assert scan(zone, guid, pylon, fn -> count(id, @readings, 2) == 1 end)
  end

  test "the Power Conduits are scanned for The Reason behind the Experiment", %{
    id: id,
    zone: zone
  } do
    quest(id, @experiment, [1, 1, 0])
    guid = join(zone, id, @lab_at)
    conduits = creatures_of(zone, @conduit, @lab_at, 50.0)
    assert length(conduits) == 2
    summon(zone, guid)

    for {conduit, n} <- Enum.with_index(conduits, 1) do
      assert scan(zone, guid, conduit, fn -> count(id, @experiment, 2) == n end),
             "conduit #{n}: #{inspect(progress(id, @experiment))}"
    end

    assert %{state: 2} = progress(id, @experiment)
  end

  # The one scan info that asks for a taken quest whose SucceedCSI step names a unit with a bar: info 771, the Eldan
  # Maintenance Construct Bay of Station Optimization (9396) and its Spell4 70263. The scan itself does not count it.
  test "one unit of the client data is scanned with a bar, and its scan counts nothing by itself" do
    assert [{58_829, 70_263}] =
             for({id, _} <- ScanSteps.all(), spell = ScanSteps.bar(id), do: {id, spell})

    assert ScanSteps.all()[58_829] == [{{9396, 0}, 771}]
    refute ScanSteps.counts?(9396, 18_039, 58_829)
    assert ScanSteps.bar(@pylon) == nil
  end
end
