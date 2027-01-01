defmodule BezgelorWorld.Quest.HolographicRecordingsTest do
  @moduledoc """
  "From Genesis to Revelations" (Quest2 9014), the five Holographic Recording Panels:
  `BezgelorWorld.Scripts.HolographicRecordings`, against a recording of the live game (youtube.com/watch?v=pELeR-F4CAE,
  30:24 to 32:51 and 36:50 to 37:08).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Cinematic.DruseraRecording
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.HolographicRecordings, as: Recordings

  @quest 9_014
  @panel 52_589
  @drusera 53_401
  @caretaker 53_404

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 880_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [{:map, :all, Recordings, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp objectives(id),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) |> Map.get(:objectives)

  defp panel(zone, number) do
    [panel] = creatures_of(zone, @panel, Recordings.records()[number].panel, 2.0)
    panel
  end

  defp use_panel(zone, guid, number) do
    %{entity: %{guid: unit, position: {x, y, z}}} = panel(zone, number)
    Instance.player_moved(zone, guid, {x - 1.5, y, z}, nil)
    Instance.activate_unit(zone, guid, unit)
  end

  defp come(zone, id, number),
    do:
      enter(zone, connection(),
        id: id,
        position: Recordings.records()[number].panel,
        character: [level: 50]
      )

  defp figures(zone, number) do
    at = Recordings.records()[number].panel

    {length(creatures_of(zone, @drusera, at, 40.0)),
     length(creatures_of(zone, @caretaker, at, 40.0))}
  end

  test "five panels stand in the rooms, each with a record of its own", %{zone: zone} do
    panels = creatures_of(zone, @panel, {2560.0, -1255.0, -6750.0}, 200.0)
    assert length(panels) == 5
    numbers = Enum.map(panels, &Recordings.record_at(&1.entity.position))
    assert Enum.sort(numbers) == [1, 3, 8, 11, 16]
    # Each is the map's own panel: a unit without the prop stands beside it as a second one.
    assert Enum.all?(panels, &(&1.spawn_def.active_prop_id > 0))
  end

  test "every line and text is one of the client's" do
    for {number, record} <- Recordings.records() do
      text = BezgelorData.Names.text(record.text)
      assert text =~ "HOLORECORD ##{number}"
      for {_who, id} <- record[:lines] || [], do: assert(is_binary(BezgelorData.Names.text(id)))
    end
  end

  test "a record plays without the quest: both figures, a line after five seconds", %{
    id: id,
    zone: zone
  } do
    guid = come(zone, id, 1)
    collect_packets(300)
    use_panel(zone, guid, 1)
    assert eventually(fn -> figures(zone, 1) == {1, 1} end, 4_000)
    assert_action(zone, {:say, {:spawned, {:record, 1, :drusera}}, {:text_id, 499_552}}, 7_000)
    assert script_errors(zone) == []
  end

  test "the figures go ten seconds after the last line; meanwhile the panel plays nothing twice",
       %{id: id, zone: zone} do
    guid = come(zone, id, 8)
    use_panel(zone, guid, 8)
    assert eventually(fn -> figures(zone, 8) == {1, 0} end, 4_000)
    use_panel(zone, guid, 8)
    Process.sleep(2_500)
    assert figures(zone, 8) == {1, 0}
    assert_action(zone, {:timer, {:over, 8}, 21_000})
    trigger(zone, "HolographicRecordings", :on_timer, [{:over, 8}, nil])
    assert eventually(fn -> figures(zone, 8) == {0, 0} end, 2_000)
    assert script_errors(zone) == []
  end

  test "the times of a scene, and the panel in use while it plays", %{id: id, zone: zone} do
    guid = come(zone, id, 1)
    unit = panel(zone, 1).entity.guid
    use_panel(zone, guid, 1)
    assert_action(zone, {:timer, {:line, 1, :drusera, 0}, 5_000, 499_552}, 4_000)
    assert_action(zone, {:timer, {:line, 1, :caretaker, 1}, 11_000, 499_553})
    assert_action(zone, {:timer, {:over, 1}, 33_000})
    assert_action(zone, {:packet, [^guid], %ServerUnitInUse{unit_id: ^unit, in_use: true}})

    refute Enum.any?(
             actions(zone),
             &match?({_, {:packet, _, %ServerUnitInUse{in_use: false}}}, &1)
           )

    trigger(zone, "HolographicRecordings", :on_timer, [{:over, 1}, nil])
    assert_action(zone, {:packet, [^guid], %ServerUnitInUse{unit_id: ^unit, in_use: false}})
  end

  test "who walked away from a panel in use is told that it is free", %{id: id, zone: zone} do
    guid = come(zone, id, 3)
    unit = panel(zone, 3).entity.guid
    use_panel(zone, guid, 3)
    assert_action(zone, {:packet, [^guid], %ServerUnitInUse{unit_id: ^unit, in_use: true}}, 4_000)
    # 170 m on, where the client still has the panel
    Instance.player_moved(zone, guid, Recordings.records()[16].panel, nil)
    trigger(zone, "HolographicRecordings", :on_timer, [{:over, 3}, nil])
    assert_action(zone, {:packet, [^guid], %ServerUnitInUse{unit_id: ^unit, in_use: false}})
  end

  test "a second player at the same panel gets the text, and there is one Drusera", %{
    id: id,
    zone: zone
  } do
    first = come(zone, id, 1)
    second = come(zone, id + 1_000_000, 1)
    use_panel(zone, first, 1)
    use_panel(zone, second, 1)
    assert_action(zone, {:packet, ^first, %ServerStoryPanelCustomShow{text_id: 499_801}}, 4_000)
    assert_action(zone, {:packet, ^second, %ServerStoryPanelCustomShow{text_id: 499_801}}, 4_000)
    Process.sleep(300)
    assert figures(zone, 1) == {1, 1}
  end

  test "all five do the step", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [0, 0], reset: nil})
    guid = come(zone, id, 1)

    for {number, n} <- Enum.with_index([1, 3, 8, 11, 16], 1) do
      use_panel(zone, guid, number)

      assert eventually(fn -> hd(objectives(id)) == n end, 4_000),
             "panel ##{number}: #{inspect(objectives(id))}"
    end
  end

  test "the damaged record is a cinematic, its text comes after it", %{id: id, zone: zone} do
    guid = come(zone, id, 16)
    use_panel(zone, guid, 16)
    assert_action(zone, {:cinematic, ^guid, DruseraRecording}, 4_000)
    assert figures(zone, 16) == {0, 0}

    assert [{:packet, 7, %{text_id: 499_837}}] =
             Recordings.on_cinematic_end(7, DruseraRecording, nil)
  end

  test "the scene's takes run to its end" do
    packets =
      BezgelorWorld.Cinematic.packets(
        DruseraRecording.build(%{guid: 1, position: {0.0, 0.0, 0.0}}),
        %{guid: 1, position: {0.0, 0.0, 0.0}}
      )

    assert DruseraRecording.duration_ms() == 11_667

    assert Enum.count(
             packets,
             &match?(%BezgelorProtocol.Packets.World.ServerCinematicActorAdd{}, &1)
           ) >= 2

    assert Enum.count(
             packets,
             &match?(%BezgelorProtocol.Packets.World.ServerCinematicCameraAttach{}, &1)
           ) == 3
  end
end
