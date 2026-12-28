defmodule BezgelorWorld.LiveEvents.MallRunGmAdvanceTest do
  @moduledoc """
  A game master moves every step of a SuperMall run on by hand: `/c event advance 679 <objective> 100`, the same
  number for every step. Two shoppers are in the run and neither plays anything. After each command the step is
  done, both shoppers are told so, and the next step opens; each station counts as won, and the run ends and
  pays like one that was played.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) and AutoMania (4526) are not in the run unless a test plays them as finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609, 4526])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent.Commands
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.Winterfest
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @mall 3094
  @event 679
  @cold_cash 9
  @entry 47_085
  @active 1
  @succeeded 2

  # Every step a run of the five stations waits for: the greeter's, each station's, the Main Event's.
  @stations %{
    4609 => [4609, 4485],
    4567 => [4567, 4566],
    4526 => [4526, 4568, 5102],
    4603 => [4603, 4601],
    4537 => [4537, 4502, 4503, 4504, 4505]
  }
  @main_event [4578, 5060, 5061, 5062]

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_306,
      public_events: [Stations.with_finished(Stations.definition(), Map.keys(@stations))],
      scripts:
        Stations.zone_scripts([
          {:map, [@mall], Winterfest.Gathers, nil},
          {:map, [@mall], Winterfest.BargainBasement, nil}
        ]),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp shopper(zone) do
    id = 977_300_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    conn = connection()
    {id, enter(zone, conn, id: id, position: wl(@entry), character: [level: 50]), conn}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  # The stations the run has won (`MallRunStations.won_stations/1`), as a set.
  defp wins({world_id, instance_id}) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    MapSet.new(BezgelorWorld.MallRunStations.won_stations(state.public_events.events[@event]))
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # How many of the packets tell a shopper that `id` has succeeded.
  defp told(packets, id) do
    Enum.count(packets, fn
      {:server_public_event_objective_status_update, data} ->
        {:ok, objective, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, status, _} = PacketReader.read_bits(r, 32)
        {objective, status} == {id, @succeeded}

      _ ->
        false
    end)
  end

  # Every packet the zone has sent these connections so far. A connection passes its packets to the test one by
  # one and falls seconds behind on a busy machine; it hands a marker on after all that came before it, so with
  # each connection's marker here nothing is still on its way.
  defp sent_so_far(connections) do
    for conn <- connections do
      marker = make_ref()
      send(conn, marker)
      assert_receive {:connection_message, ^marker}, 60_000
    end

    collect_packets(0)
  end

  defp advance(zone, gm, id) do
    assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 8_000),
           "step #{id} did not open: #{inspect(objective(zone, id))}"

    # A gather has its headcount from the zone's next tick on; before it the command moves nothing.
    assert eventually(fn -> objective(zone, id).required > 0 end, 3_000)

    said = Commands.event(["advance", "#{@event}", "#{id}", "100"], zone, gm)
    assert said == "Advanced #{@event} objective #{id} by 100."
  end

  # A shopper whose client is followed: every packet the zone sends this shopper is kept, in order, and the test
  # gets it as well. Returns the character id, the guid and the packets' keeper.
  defp followed_shopper(zone) do
    {:ok, sent} = Agent.start_link(fn -> [] end)
    inner = connection()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, op, data}} = msg ->
              Agent.update(sent, &[{op, data} | &1])
              send(inner, msg)

            msg ->
              send(inner, msg)
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    id = 977_300_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, conn, id: id, position: wl(@entry), character: [level: 50]), sent}
  end

  # What this shopper's client shows of the run: each step's `{status, count, of}`, built from the packets it was
  # sent and from nothing else. The start brings the whole list; an update of a step the client was never given
  # shows nothing. nil: the client has no run.
  defp shown(sent) do
    sent
    |> Agent.get(&Enum.reverse/1)
    |> Enum.reduce(nil, fn
      {:server_public_event_start, data}, _ ->
        {_head, r} = bits(PacketReader.new(data), [14, 14, 32, 1])
        {[n], r} = bits(r, [32])
        {steps, _} = Enum.map_reduce(List.duplicate(nil, n), r, fn _, r -> step(r) end)
        Map.new(steps)

      {:server_public_event_objective_update, data}, steps ->
        {step, _} = step(PacketReader.new(data))
        put_known(steps, step)

      {:server_public_event_objective_status_update, data}, steps ->
        {step, _} = step_status(PacketReader.new(data))
        put_known(steps, step)

      {:server_public_event_leave, _}, _ ->
        nil

      _, steps ->
        steps
    end)
  end

  defp put_known(steps, {id, state}) do
    if is_map(steps) and Map.has_key?(steps, id), do: Map.put(steps, id, state), else: steps
  end

  defp bits(reader, sizes) do
    Enum.map_reduce(sizes, reader, fn size, r ->
      {:ok, value, r} = PacketReader.read_bits(r, size)
      {value, r}
    end)
  end

  # An objective's id and status (`PublicEventData.write_status/2`).
  defp step_status(r) do
    {[id, status, count, of, _ratio, _state, kind], r} = bits(r, [15, 32, 32, 32, 32, 32, 3])

    {_data, r} =
      case kind do
        0 ->
          bits(r, [8])

        team when team in [1, 2] ->
          bits(r, [32])

        3 ->
          {[n], r} = bits(r, [32])
          bits(r, List.flatten(List.duplicate([14, 32], n)))
      end

    {{id, {status, count, of}}, r}
  end

  # A whole objective (`PublicEventData.write_objective/2`): the status, then busy, time, mode, places, regions.
  defp step(r) do
    {step, r} = step_status(r)
    {_, r} = bits(r, [1, 32, 32])
    {[places], r} = bits(r, [32])
    {_, r} = bits(r, List.duplicate(32, places))
    {[regions], r} = bits(r, [32])
    {_, r} = bits(r, List.duplicate(31, regions))
    {step, r}
  end

  defp differ(a, b) do
    for {id, state} <- a || %{}, (b || %{})[id] != state, do: {id, state, (b || %{})[id]}
  end

  test "a shopper who comes in while a step is being finished sees the run as the others do" do
    zone = zone()
    {_, gm, first} = followed_shopper(zone)

    # The zone takes its players into the run once a second. The greeter's gather counts the first shopper alone;
    # the second comes in now, and the command goes out before the zone's next look: the one message that the step
    # is done goes to the first shopper only.
    assert eventually(
             fn -> match?(%{required: 1, status: :active}, objective(zone, 4388)) end,
             5_000
           )

    {_, _, second} = followed_shopper(zone)
    Commands.event(["advance", "#{@event}", "4388", "100"], zone, gm)

    assert eventually(fn -> match?(%{4388 => {@succeeded, _, _}}, shown(second)) end, 5_000),
           "the second shopper's client does not show 4388 as done: #{inspect(shown(second)[4388])}"

    drawn = Stations.drawn_in_zone(zone)
    steps = Enum.flat_map(drawn, &@stations[&1]) ++ Enum.drop(@main_event, -1)
    next = hd(steps)

    assert eventually(fn -> match?(%{^next => {@active, _, _}}, shown(second)) end, 5_000),
           "the second shopper's client does not show #{next} as open: #{inspect(shown(second)[next])}"

    for id <- steps do
      advance(zone, gm, id)

      assert eventually(fn -> match?(%{^id => {@succeeded, _, _}}, shown(second)) end, 5_000),
             "the second shopper's client does not show #{id} as done: #{inspect(shown(second)[id])}"

      assert Agent.get(second, &told(&1, id)) == 1,
             "the second shopper was not told of #{id} once"

      assert eventually(fn -> shown(first) == shown(second) end, 5_000),
             "after #{id} the clients differ {step, first, second}: #{inspect(differ(shown(first), shown(second)))}"
    end

    assert script_errors(zone) == []
  end

  test "every step of every station is moved on by a game master's advance of 100" do
    zone = zone()
    {id, gm, conn} = shopper(zone)
    {id_b, _other, conn_b} = shopper(zone)

    # The zone takes its players into the run once a second, and tells its members what happens in it.
    assert eventually(fn -> match?(%{members: 2}, running(zone)) end, 8_000),
           "the two shoppers are not both in the run: #{inspect(running(zone)[:members])}"

    moved = fn step ->
      advance(zone, gm, step)

      assert eventually(fn -> status(zone, step) == :succeeded end, 3_000),
             "the advance left step #{step} at #{inspect(objective(zone, step))}"

      # (the zone sends the news before the command returns)
      told = told(sent_so_far([conn, conn_b]), step)
      assert told == 2, "#{told} of the two shoppers were told of #{step}"
    end

    moved.(4388)
    drawn = Stations.drawn_in_zone(zone)
    assert Enum.sort(drawn) == Enum.sort(Map.keys(@stations))

    for {station, n} <- Enum.with_index(drawn, 1) do
      Enum.each(@stations[station], moved)

      won = MapSet.new(Enum.take(drawn, n))
      assert wins(zone) == won, "station #{station} is not won"
    end

    {last, before} = List.pop_at(@main_event, -1)
    Enum.each(before, moved)
    advance(zone, gm, last)
    assert eventually(fn -> running(zone) == nil end, 8_000), "the run did not end"

    %{medals: medals} =
      zone |> activity(:public_events) |> Map.get(:finished) |> Enum.find(&(&1.id == @event))

    tier = Map.fetch!(medals, id)
    pay = Stations.pay(Stations.definition(), Enum.at([:bronze, :silver, :gold], tier - 1))

    for who <- [id, id_b] do
      assert eventually(fn -> cold_cash(who) == pay end, 5_000),
             "shopper #{who} was paid #{cold_cash(who)}, not #{pay}"
    end

    assert script_errors(zone) == []
  end
end
