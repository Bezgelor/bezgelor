defmodule BezgelorWorld.Quest.ScanVatsTest do
  @moduledoc """
  GitHub #3167: "Scan vats of Dreg Mutagen in Palehusk Camp" (Analysis: Malicious Mutagen 7466, and the Exiles'
  7462) counted a vat only when it was destroyed; the scanbot had nothing to scan. The client's scan info 475 asks
  for that step to be active, and the step's TargetGroup names the vat (Creature2 36080). In the real Crimson
  Badlands.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path
  alias BezgelorWorld.Quest.{MemoryStore, ScanSteps}

  @moduletag timeout: 300_000

  @badlands 2997
  @dominion 166
  @scientist 2
  @mission 7466
  @vat 36_080
  @info 475

  # The vat 14 m from where report 3610 was made.
  @vat_at {-21_868.0, -994.5, -28_142.0}

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    Path.MemoryStore.reset(id)

    on_exit(fn ->
      MemoryStore.reset(id)
      Path.MemoryStore.reset(id)
    end)

    {:ok,
     id: id,
     zone:
       start_zone(world_id: @badlands, instance_id: 870_000 + System.unique_integer([:positive]))}
  end

  defp join(zone, id) do
    {x, y, z} = @vat_at

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [level: 50, faction_id: @dominion, active_path: @scientist],
        health: 100_000_000
      )

    collect_packets_for(300)
    guid
  end

  defp count(id), do: get_in(MemoryStore.dump(id), [:quests, @mission, :objectives])

  # `{unit, PathScientistCreatureInfo}` of every scan mark sent in the next `ms`.
  defp marks(ms) do
    for {:server_path_scientist_add_creature_info_to_creature, data} <- collect_packets_for(ms) do
      {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
      {:ok, info, _} = PacketReader.read_bits(r, 14)
      {unit, info}
    end
  end

  test "a vat is marked for the scanbot, and its scan counts once", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{id: @mission, state: 1, flags: 2, objectives: [0], reset: nil})
    guid = join(zone, id)
    assert [vat] = creatures_of(zone, @vat, @vat_at, 6.0)

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    assert {vat.entity.guid, @info} in marks(3_000)

    Instance.set_target(zone, guid, vat.entity.guid)
    presser = hold_scan(zone, guid)

    assert eventually(fn -> count(id) == [1] end, 20_000),
           "the scan did not count: #{inspect(count(id))}"

    # The key held through the bot's cooldown: the same vat counts no second time, nor is it marked again.
    refute {vat.entity.guid, @info} in marks(10_000)
    release_scan(presser)
    assert count(id) == [1]
  end

  test "without the mission a vat is not offered to the scanbot", %{id: id, zone: zone} do
    guid = join(zone, id)
    assert [vat] = creatures_of(zone, @vat, @vat_at, 6.0)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    refute Enum.any?(marks(3_000), fn {unit, _} -> unit == vat.entity.guid end)
  end

  test "the steps a raw scan asks for name their units by their TargetGroup" do
    assert ScanSteps.counts?(7466, 13_503, @vat)
    assert ScanSteps.counts?(7462, 13_495, @vat)
    # The checklist steps are read from the units' own bit, as before.
    assert ScanSteps.unit?(63_094)
    assert ScanSteps.unit?(63_397)

    # A raw scan that asks for a step of another kind (a loot step, 784 and 9178) makes no unit of it.
    refute ScanSteps.unit?(54_842)
  end
end
