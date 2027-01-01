defmodule BezgelorWorld.Quest.SmugglerShakedownTest do
  @moduledoc """
  "Smuggler Shakedown" (5134, Whitevale; GitHub #3744): the strongbox on the smuggler's ship opens by its lock, says so and
  stays. The skyboats that go there: `BezgelorWorld.Zone.PlatformsTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SmugglerShakedown

  @quest 5134
  @strongbox 21_918
  @deck {4307.4, -756.0, -297.0}

  setup do
    id = 77_300 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: 51,
        instance_id: 867_000 + System.unique_integer([:positive]),
        scripts: [{:map, 51, SmugglerShakedown, nil}],
        load_timeout: 60_000
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @deck,
        character: [level: 27, faction_id: 167, race: 1]
      )

    [box] = creatures_of(zone, @strongbox, @deck, 20.0)
    %{zone: zone, guid: guid, id: id, box: box.entity.guid}
  end

  # Use the box and answer its lock (ClientSideInteraction 257): 1 done, 0 missed.
  defp use_box(%{zone: zone, guid: guid, box: box}, answer) do
    Instance.activate_unit(zone, guid, box, :cast, 1)
    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 5_000
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  # The small window at the left with the box's text, for 5 s.
  defp opened_panel do
    panel = ServerStoryPanelCustomShow.new(:default, 187_510, duration_ms: 5_000)
    {:ok, writer} = ServerStoryPanelCustomShow.write(panel, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp state_of(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  test "its lock done, the step is, the box's text comes in a panel and the box stays",
       %{box: box, id: id} = ctx do
    panel = opened_panel()
    pid = GenServer.whereis(Instance.via_tuple(elem(ctx.zone, 0), elem(ctx.zone, 1)))
    use_box(ctx, 1)
    assert_receive {:sent, _opcode, ^panel, _}, 5_000
    assert eventually(fn -> match?(%{state: 2}, state_of(id)) end, 5_000)
    # (kept in view, until the player goes: `{:keep_used, ...}`)
    assert_receive {:connection_message, {:hide_creature_later, ^box}}, 5_000
    refute_receive {:connection_message, {:hide_creature, ^box}}, 1_000
    # Once.
    refute_received {:sent, _opcode, ^panel, _}
    assert GenServer.whereis(Instance.via_tuple(elem(ctx.zone, 0), elem(ctx.zone, 1))) == pid
  end

  test "a missed lock opens nothing", %{id: id} = ctx do
    panel = opened_panel()
    use_box(ctx, 0)
    refute_receive {:sent, _opcode, ^panel, _}, 1_500
    assert %{state: 1} = state_of(id)
  end
end
