defmodule BezgelorWorld.LiveEvents.WinterfestFerrisLinesTest.Steps do
  @moduledoc false
  # Succeeds or fails a step of the Ferris Wheel station, as a test names it.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(:fail, {event, objective}, _ctx),
    do: [{:public_event, :fail, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisLinesTest do
  @moduledoc """
  The announcer's lines of the Ferris Wheel Heights (public event 679, world 3094), said by Papa
  Phineas (creature 68307) to the players in the event, at the moments the recordings show
  (`~/.cache/bez-rel126/winterfest-stations-recordings.md`, the Ferris Wheel section):

    * 636229, when the gather opens;
    * 636230 and 636231, when the gather succeeds and the station opens (the recording's "start");
    * 636232 when the Mall Slank gets away (4489 fails) and 636241 when it is caught (4489 succeeds);
    * 636233 when the nests are not cleared in time (4488 fails) and 636242 when they are (4488 succeeds);
    * at the end (4566 succeeds), one of four: 636234 with neither bonus, 636236 with the nests only,
      636235 with the Mall Slank only, and 636239 with both.

  Each line is said once per run, in that order, and a late joiner adds none. The test reads the lines
  off the wire, filtered to the station's own ids. The four end lines are each run through once.
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085

  @gather 4567
  @gather_marker 49_035
  @captures 4566
  @nests 4488
  @mall_slank 4489

  @announcer 68_307
  @ferris_lines [
    636_229,
    636_230,
    636_231,
    636_232,
    636_233,
    636_234,
    636_235,
    636_236,
    636_239,
    636_241,
    636_242
  ]

  setup do
    id = 975_990_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone(instance_id) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestFerrisLinesTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp enter_player(zone, id, position \\ wl(@entry)),
    do: enter(zone, connection(), id: id, position: position, character: [level: 20])

  defp new_id do
    id = 975_995_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk("objective #{id} is #{inspect(status(zone, id))}, not #{status}")
  end

  defp greet(zone, player) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)
    move(zone, player, wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)
  end

  defp step(zone, id, status) do
    assert :ok = trigger(zone, "Steps", :on_signal, [status, {@event, id}])
    await_status(zone, id, if(status == :succeed, do: :succeeded, else: :failed))
  end

  # The station's lines the wire carried since the last call, in the order they were sent.
  defp station_lines do
    collect_packets(400)
    |> Enum.flat_map(fn
      {:server_story_text_communicator, data} -> [line(data)]
      _ -> []
    end)
    |> Enum.filter(fn {text, speaker} -> speaker == @announcer and text in @ferris_lines end)
    |> Enum.map(fn {text, _speaker} -> text end)
  end

  defp line(data) do
    {:ok, text, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _random, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 8)
    {:ok, speaker, _} = PacketReader.read_bits(r, 18)
    {text, speaker}
  end

  # The gather opens with the greeting; the group walks to its marker and the station opens.
  defp open_station(zone, player) do
    greet(zone, player)
    await_status(zone, @gather, :active)
    move(zone, player, wl(@gather_marker))
    await_status(zone, @gather, :succeeded)
    await_status(zone, @captures, :active)
  end

  test "both bonuses made: the lines come in order, once each, and 636239 ends the station", %{
    id: id
  } do
    zone = zone(4_711)
    player = enter_player(zone, id)
    greet(zone, player)
    await_status(zone, @gather, :active)
    assert station_lines() == [636_229]

    move(zone, player, wl(@gather_marker))
    await_status(zone, @captures, :active)
    assert station_lines() == [636_230, 636_231]

    step(zone, @mall_slank, :succeed)
    assert station_lines() == [636_241]

    step(zone, @nests, :succeed)
    assert station_lines() == [636_242]

    step(zone, @captures, :succeed)
    assert station_lines() == [636_239]
    assert script_errors(zone) == []
  end

  test "neither bonus: the Mall Slank gets away and the nests fail, then 636234 ends the station",
       %{
         id: id
       } do
    zone = zone(4_712)
    player = enter_player(zone, id)
    open_station(zone, player)
    assert station_lines() == [636_229, 636_230, 636_231]

    step(zone, @mall_slank, :fail)
    assert station_lines() == [636_232]

    step(zone, @nests, :fail)
    assert station_lines() == [636_233]

    step(zone, @captures, :succeed)
    assert station_lines() == [636_234]
    assert script_errors(zone) == []
  end

  test "the Mall Slank caught alone ends on 636235, and the nests alone on 636236", %{id: id} do
    zone = zone(4_713)
    player = enter_player(zone, id)
    open_station(zone, player)
    assert station_lines() == [636_229, 636_230, 636_231]

    step(zone, @mall_slank, :succeed)
    assert station_lines() == [636_241]
    step(zone, @nests, :fail)
    assert station_lines() == [636_233]
    step(zone, @captures, :succeed)
    assert station_lines() == [636_235]

    zone2 = zone(4_714)
    player2 = enter_player(zone2, new_id())
    open_station(zone2, player2)
    assert station_lines() == [636_229, 636_230, 636_231]

    step(zone2, @mall_slank, :fail)
    assert station_lines() == [636_232]
    step(zone2, @nests, :succeed)
    assert station_lines() == [636_242]
    step(zone2, @captures, :succeed)
    assert station_lines() == [636_236]
    assert script_errors(zone2) == []
  end

  test "a step that is said again adds no line", %{id: id} do
    zone = zone(4_716)
    player = enter_player(zone, id)
    open_station(zone, player)
    assert station_lines() == [636_229, 636_230, 636_231]

    step(zone, @mall_slank, :succeed)
    assert station_lines() == [636_241]

    # The same step is signalled again: the line was said for this run, so it is not said again.
    _ = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @mall_slank}])
    assert station_lines() == []
    assert script_errors(zone) == []
  end

  test "a line the script has said for this run is not said again when its hook runs twice", %{
    id: id
  } do
    zone = zone(4_717)
    player = enter_player(zone, id)
    open_station(zone, player)
    assert station_lines() == [636_229, 636_230, 636_231]

    # The hook is called again with the same objective and status (the engine does not do this on its
    # own, which is why the script keeps what it has said): the line comes once.
    assert :ok =
             trigger(zone, "FerrisWheel", :on_public_event_objective, [
               @event,
               @mall_slank,
               :failed,
               0
             ])

    assert station_lines() == [636_232]

    assert :ok =
             trigger(zone, "FerrisWheel", :on_public_event_objective, [
               @event,
               @mall_slank,
               :failed,
               0
             ])

    assert station_lines() == [], "a line said again"

    # And the gather's own, when it opens again, starts the run's lines afresh.
    assert :ok =
             trigger(zone, "FerrisWheel", :on_public_event_objective, [
               @event,
               @gather,
               :active,
               0
             ])

    assert station_lines() == [636_229]
    assert script_errors(zone) == []
  end

  test "a late joiner after the start adds no line: the station's lines are the same, once each",
       %{
         id: id
       } do
    zone = zone(4_715)
    player = enter_player(zone, id)
    open_station(zone, player)
    assert station_lines() == [636_229, 636_230, 636_231]

    _late = enter_player(zone, new_id(), wl(@gather_marker))
    assert station_lines() == []

    step(zone, @mall_slank, :succeed)
    step(zone, @nests, :succeed)
    step(zone, @captures, :succeed)

    # The players in the zone each receive the broadcast, so each line is on the wire once per
    # connection: twice here. A repeated line would show as four.
    lines = station_lines()
    assert Enum.dedup(lines) == [636_241, 636_242, 636_239]
    assert Enum.frequencies(lines) == %{636_241 => 2, 636_242 => 2, 636_239 => 2}
    assert script_errors(zone) == []
  end
end
