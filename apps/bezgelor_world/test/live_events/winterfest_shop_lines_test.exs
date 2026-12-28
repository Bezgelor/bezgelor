defmodule BezgelorWorld.LiveEvents.WinterfestShopLinesTest.Steps do
  @moduledoc false
  # Names the Shop's goal running out to the zone, as the Shop's zone test does.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:fail, {event, objective}, _ctx),
    do: [{:public_event, :fail, event, objective}]

  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestShopLinesTest do
  @moduledoc """
  The announcer's lines of the Shop Till You Drop (public event 679, world 3094), said by Papa
  Phineas (creature 68307) to the players in the event, at the moments the recordings show
  (`~/.cache/bez-rel126/winterfest-stations-recordings.md`, the Shop's section):

    * 638559, when the gather opens (the recordings' "gather");
    * 638560, 638561 and 638744, when the gather succeeds and the station opens, in the order the
      recordings list them (the moment of 638560 and 638561 is not read: see designed-values.md);
    * 638562, when the 250 s bonus runs out while the station runs (the recordings' "clock missed");
    * 638563 when the count is met after the bonus ran out (the "ordinary end"), or 638564 when it is
      met in time (the "with bonus" end).

  Each line is said once per run, in that order, to whoever is in the event (a late joiner adds none).
  The test reads the lines off the wire (the communicator packets), filtered to the Shop's seven.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorCore.TimeScale
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorProtocol.PacketReader

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085

  @gather 4603
  @count 4601
  @timer 4602

  @announcer 68_307
  @shop_lines [638_559, 638_560, 638_561, 638_744, 638_562, 638_563, 638_564]

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    id = 975_970_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    TimeScale.put_factor!(100)
    on_exit(fn -> TimeScale.put_factor!(1) end)

    {:ok, id: id}
  end

  defp zone(instance_id) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      public_events: [Stations.with_finished(Stations.definition(), [@gather])],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestShopLinesTest.Steps, nil},
        {:public_event, [@event], BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp enter_player(zone, id),
    do: enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

  defp new_id do
    id = 975_980_000 + System.unique_integer([:positive])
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

  # The station's lines the wire carried since the last call, in the order they were sent.
  defp station_lines do
    collect_packets(400)
    |> Enum.flat_map(fn
      {:server_story_text_communicator, data} -> [line(data)]
      _ -> []
    end)
    |> Enum.filter(fn {text, speaker} -> speaker == @announcer and text in @shop_lines end)
    |> Enum.map(fn {text, _speaker} -> text end)
  end

  defp line(data) do
    {:ok, text, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _random, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 8)
    {:ok, speaker, _} = PacketReader.read_bits(r, 18)
    {text, speaker}
  end

  # The Shop's gather opens when the greeting is done: its first line is said then.
  test "the gather line is said when the gather opens, once", %{id: id} do
    zone = zone(4_701)
    player = enter_player(zone, id)
    greet(zone, player)
    await_status(zone, @gather, :active)

    assert station_lines() == [638_559]
  end

  test "in time: the lines come in order at their moments, once each, and the in-time end is said last",
       %{id: id} do
    zone = zone(4_702)
    player = enter_player(zone, id)
    greet(zone, player)
    await_status(zone, @gather, :active)
    assert station_lines() == [638_559]

    Stations.win(zone, @gather, player)

    assert station_lines() == [638_560, 638_561, 638_744, 638_564]
    assert script_errors(zone) == []
  end

  test "the clock runs out: its line is said when it runs out, and the ordinary end is said after the eighty",
       %{id: id} do
    zone = zone(4_703)
    player = enter_player(zone, id)
    greet(zone, player)
    await_status(zone, @gather, :active)
    assert station_lines() == [638_559]

    # The clock runs out while the count is open, then the count is met: the script sees the two
    # statuses, which is all the line depends on (the registry's win waits for the clock to succeed,
    # so it cannot be used here).
    move(zone, player, {530.16, -908.09, 273.74})
    await_status(zone, @gather, :succeeded)
    await_status(zone, @count, :active)
    trigger(zone, "Steps", :on_signal, [:fail, {@event, @timer}])
    await_status(zone, @timer, :failed)
    trigger(zone, "Steps", :on_signal, [:succeed, {@event, @count}])
    await_status(zone, @count, :succeeded)

    assert station_lines() == [638_560, 638_561, 638_744, 638_562, 638_563]
    assert script_errors(zone) == []
  end

  test "a late joiner adds no line: the lines are the same, once each, with the player who joins mid-station",
       %{id: id} do
    zone = zone(4_704)
    player = enter_player(zone, id)
    greet(zone, player)
    await_status(zone, @gather, :active)
    assert station_lines() == [638_559]

    task = Task.async(fn -> Stations.win(zone, @gather, player) end)
    await_status(zone, @count, :active)
    _late = enter_player(zone, new_id())
    Task.await(task, 120_000)

    # The three start lines were said before the late joiner came, so only the player on the station
    # hears them. The end line is said to both players in the zone, so it is on the wire twice.
    lines = station_lines()
    assert Enum.dedup(lines) == [638_560, 638_561, 638_744, 638_564]
    assert Enum.frequencies(lines) == %{638_560 => 1, 638_561 => 1, 638_744 => 1, 638_564 => 2}
    assert script_errors(zone) == []
  end
end
