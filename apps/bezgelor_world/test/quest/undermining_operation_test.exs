defmodule BezgelorWorld.Quest.UnderminingOperationTest do
  @moduledoc """
  "Undermining Operation" (8785, Prosperity Caverns; #4197): the pattern of a Station Control Panel, "Shut Down Power
  Conduits", did nothing, and the conduits the steps count stood a kilometre away at the tunnel's mouth.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.UnderminingOperation
  alias BezgelorWorld.Zone.{Instance, VisibilityGates}

  @quest 8785
  @alpha_panel 45_732
  @alpha_window 44_689
  @alpha {-2988.996, -1171.424, -2861.763}
  @beta {-2763.704, -1154.624, -2473.342}
  @alpha_conduit 52_373
  @alpha_twin 45_720
  @beta_conduit 52_384

  setup do
    id = 88_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 895_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], UnderminingOperation, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp player(c) do
    MemoryStore.save_quest(c.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    enter(c.zone, connection(),
      id: c.id,
      position: @alpha,
      character: [level: 14, faction_id: 166]
    )
  end

  defp steps(c), do: Enum.take(MemoryStore.dump(c.id).quests[@quest].objectives, 2)

  test "the conduits of each step stand at their station", c do
    assert length(creatures_of(c.zone, @alpha_conduit, @alpha, 10.0)) == 3
    assert length(creatures_of(c.zone, @beta_conduit, @beta, 10.0)) == 3
  end

  test "a captured conduit makes way for the player's own while the quest is under way" do
    zone = %{
      creatures: %{
        1 => %{entity: %{creature_id: @alpha_twin}, spawn_def: %{quest_checklist_idx: 0}}
      }
    }

    gates = VisibilityGates.checklist_index(zone)

    hidden? =
      &(VisibilityGates.checklist_hidden(zone, gates, QuestLog.new(&1)) == MapSet.new([1]))

    refute hidden?.([])
    assert hidden?.([%{id: @quest, state: 1, flags: 0, objectives: [0, 0, 0, 0, 0, 0]}])
    refute hidden?.([%{id: @quest, state: 3, flags: 0, objectives: [3, 3, 7, 7, 1, 1]}])
  end

  test "the right pattern shuts the station's conduits down and does the step", c do
    guid = player(c)
    [panel] = creatures_of(c.zone, @alpha_panel, @alpha, 1.0)
    Instance.activate_unit(c.zone, guid, panel.entity.guid)
    cast = started!(@alpha_window, 3_000)
    Instance.client_side_interaction(c.zone, guid, cast, 3)
    assert steps(c) == [0, 0]
    Instance.client_side_interaction(c.zone, guid, cast, 1)

    assert eventually(fn -> steps(c) == [3, 0] end, 5_000), inspect(steps(c))
    assert script_errors(c.zone) == []
  end

  test "a destroyed conduit counts too", c do
    guid = player(c)
    [conduit | _] = creatures_of(c.zone, @alpha_conduit, @alpha, 10.0)
    damage(c.zone, conduit.entity.guid, guid, 1_000_000)
    assert eventually(fn -> steps(c) == [1, 0] end, 5_000), inspect(steps(c))
  end

  # Waits for the ServerSpellStart of `spell4_id` and gives its cast id.
  defp started!(spell4_id, ms) do
    assert_receive {:sent, :server_spell_start, data, _}, ms
    {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, started, _} = PacketReader.read_bits(r, 18)
    if started == spell4_id, do: cast, else: started!(spell4_id, ms)
  end
end
