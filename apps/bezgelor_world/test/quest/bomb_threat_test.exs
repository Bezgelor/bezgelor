defmodule BezgelorWorld.Quest.BombThreatTest.Placer do
  @moduledoc false
  use BezgelorWorld.Script, map: 0

  @impl true
  def on_signal(:place, {creature, position}, _ctx),
    do: [{:spawn, creature, position, gated: true}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.BombThreatTest do
  @moduledoc """
  "Bomb Threat" (Quest2 8896; GitHub #5035), Fool's Hope in Wilderrun: the Hidden Explosives (49672) stood in everybody's view
  before the Bomb Beacon (Spell4 47427, `BezgelorWorld.Scripts.BombBeacon`) had found them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Quest.BombThreatTest.Placer
  alias BezgelorWorld.Script
  alias BezgelorWorld.Scripts.BombBeacon
  alias BezgelorWorld.Zone.VisibilityGates

  @quest 8896
  @beacon 47_427
  @hidden 49_672
  @found 49_899
  @at {2189.0, -850.0, -1769.0}

  setup do
    zone = start_zone(scripts: [{:map, :all, Placer, nil}, {:spell, [@beacon], BombBeacon, nil}])
    {x, y, z} = @at
    place = {x + 5.0, y, z}
    placer = Enum.find(script_list(zone), &(inspect(&1) =~ "Placer")).name
    trigger(zone, placer, :on_signal, [:place, {@hidden, place}])
    assert eventually(fn -> creatures_of(zone, @hidden, @at) != [] end, 2_000)
    [%{entity: %{guid: bomb}}] = creatures_of(zone, @hidden, @at)
    %{zone: zone, bomb: bomb, place: place}
  end

  defp player(zone) do
    id = 77_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    guid = enter(zone, connection(), id: id, position: @at, character: [level: 35])
    collect_packets(200)
    %{id: id, guid: guid}
  end

  defp scan(zone, %{guid: guid}),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @beacon,
        target_id: 0,
        client_cast_id: 7
      })

  defp progress(%{id: id}),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp out_of_view?(zone, %{guid: guid}, unit) do
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
    Instance.unseen?(:sys.get_state(pid).player_info[guid], unit)
  end

  defp detected do
    {:ok, writer} =
      ServerStoryPanelCustomShow.write(
        ServerStoryPanelCustomShow.new(:default, 446_835, duration_ms: 5_000),
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  test "an explosive is out of view until a player's scan finds it, for that player alone", ctx do
    %{zone: zone, bomb: bomb, place: place} = ctx
    finder = player(zone)
    other = player(zone)
    assert out_of_view?(zone, finder, bomb)
    assert out_of_view?(zone, other, bomb)
    assert creatures_of(zone, @found, @at) == []

    scan(zone, finder)
    assert await_packet(:server_story_panel_custom_show, 8_000) == detected()
    assert eventually(fn -> progress(finder) == [1] end, 3_000)

    assert [copy] = creatures_of(zone, @found, @at)
    assert copy.entity.position == place
    assert CreatureView.shown_to?(copy, finder.guid)
    refute CreatureView.shown_to?(copy, other.guid)
    assert out_of_view?(zone, other, bomb)
    assert progress(other) == [0]

    # The copy goes again, and the same explosive does not count a second time.
    assert eventually(fn -> creatures_of(zone, @found, @at) == [] end, 15_000)
    scan(zone, finder)
    Process.sleep(4_000)
    assert progress(finder) == [1]
    assert creatures_of(zone, @found, @at) == []

    # It is still there for the other one to find.
    scan(zone, other)
    assert eventually(fn -> progress(other) == [1] end, 8_000)
    assert script_errors(zone) == []
  end

  test "the explosives of Fool's Hope are shown at no state of the quest, and a use holds" do
    bombs = Enum.filter(DesignedSpawns.for_world(22), &(&1.creature_id == @hidden))
    assert length(bombs) == 4
    for bomb <- bombs, do: assert(bomb.respawn_time_ms == 1_800_000)

    gate = VisibilityGates.gate(@hidden)
    refute VisibilityGates.shown?(gate, QuestLog.new())

    for {state, done} <- [{1, 0}, {1, 3}, {2, 4}, {3, 4}] do
      log = QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: [done], reset: nil}])
      refute VisibilityGates.shown?(gate, log)
    end
  end

  test "the script is bound to the beacon" do
    assert {BombBeacon, nil} in Script.Registry.lookup(:spell, @beacon)
  end
end
