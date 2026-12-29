defmodule BezgelorCore.MoverClockTest do
  @moduledoc """
  A player's client clock put on the entity clock from the arrival times of its movement packets: the
  packet that took least decides, a slower client clock is followed, a clock set back is taken as it is.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.MoverClock

  @wrap 0x1_0000_0000

  # The clock after packets given as {client time, entity time at arrival}.
  defp clock(packets),
    do:
      Enum.reduce(packets, nil, fn {client, now}, clock ->
        MoverClock.measure(clock, client, now)
      end)

  test "the first packet's time becomes its arrival time" do
    clock = clock([{3_458_223, 47_560_252}])
    assert MoverClock.to_entity_time(clock, 3_458_223) == 47_560_252
    assert MoverClock.to_entity_time(clock, 3_458_473) == 47_560_502
  end

  test "a client that has run longer than the server" do
    clock = clock([{3_458_223, 600_000}])
    assert MoverClock.to_entity_time(clock, 3_458_473) == 600_250
  end

  test "a packet that took longer leaves the relayed times evenly spaced" do
    # Sent 125 ms apart, underway 20, 90, 25 and 60 ms.
    packets = [{1_000, 51_020}, {1_125, 51_215}, {1_250, 51_275}, {1_375, 51_435}]

    {times, _} =
      Enum.map_reduce(packets, nil, fn {client, now}, clock ->
        clock = MoverClock.measure(clock, client, now)
        {MoverClock.to_entity_time(clock, client), clock}
      end)

    assert times == [51_020, 51_145, 51_270, 51_395]
  end

  test "a packet that took less is followed at once" do
    clock = clock([{1_000, 51_090}, {1_125, 51_145}])
    assert MoverClock.to_entity_time(clock, 1_125) == 51_145
  end

  test "a client clock that runs slower is followed, at 1 ms a second" do
    # 8 packets a second for an hour; the client's clock loses 100 ms in 1000 s.
    packets = for i <- 0..28_800, do: {round(i * 125 * 0.9999), 50_000 + i * 125}
    {client, now} = List.last(packets)

    assert_in_delta MoverClock.to_entity_time(clock(packets), client), now, 2
  end

  test "a slower packet raises the offset by no more than 1 ms a second" do
    clock = clock([{0, 50_000}, {3_000, 53_400}])
    assert MoverClock.to_entity_time(clock, 3_000) == 53_003
  end

  test "a client clock set back is taken as it is; a packet that is merely late is not" do
    late = clock([{100_000, 500_000}, {100_125, 505_125}])
    assert MoverClock.to_entity_time(late, 100_125) < 500_200

    set_back = clock([{100_000, 500_000}, {50, 500_125}])
    assert MoverClock.to_entity_time(set_back, 50) == 500_125
  end

  test "both clocks wrap at 2^32" do
    clock = clock([{@wrap - 100, 5_000}, {25, 5_125}])
    assert MoverClock.to_entity_time(clock, 25) == 5_125

    clock = clock([{1_000, @wrap - 100}, {1_125, 25}])
    assert MoverClock.to_entity_time(clock, 1_125) == 25
    assert MoverClock.to_entity_time(clock, 1_000) == @wrap - 100
  end
end
