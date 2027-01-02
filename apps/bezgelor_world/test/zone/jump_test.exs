defmodule BezgelorWorld.Zone.JumpTest do
  @moduledoc """
  When a player is in a jump (`BezgelorWorld.Zone.Jump`), from the movement state the client reports (SetState) and the
  heights of its steps: a jump counts until its landing and 125 ms more, 2 s at most, and nothing else in the air does.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Zone.Jump

  @guid 7
  # StateFlags: moving 0x2, falling 0x4 and 0x8, jumping 0x40, swimming or free 0x80, on the ground 0x100.
  @running 0x102
  @jumping 0x42
  @falling 0x0E

  # Plays `{at_ms, {:state, flags} | {:y, height}}` for a player of the zone.
  defp play(steps) do
    Enum.reduce(steps, %{player_info: %{@guid => %{character: %{}}}}, fn
      {at, {:state, flags}}, state -> Jump.reported(state, @guid, flags, at)
      {at, {:y, y}}, state -> Jump.moved(state, @guid, {10.0, y, 20.0}, at)
    end)
  end

  defp jumping?(steps, at), do: Jump.jumping?(play(steps).player_info[@guid][:jump], at)

  # A normal jump: 0.8 s, a report every 125 ms, 2.5 m high.
  defp jump(from) do
    heights = [0.0, 1.3, 2.1, 2.5, 2.4, 1.8, 0.8]

    [
      {from, {:state, @jumping}}
      | for({y, i} <- Enum.with_index(heights), do: {from + i * 125, {:y, y}})
    ] ++
      [{from + 875, {:state, @running}}, {from + 875, {:y, 0.0}}]
  end

  test "a player who stands or runs is not in a jump, nor one who has reported nothing" do
    refute jumping?([], 0)
    refute jumping?([{0, {:state, @running}}, {125, {:y, 1.0}}, {250, {:y, 3.0}}], 250)
  end

  test "from the take-off to the landing" do
    assert jumping?(Enum.take(jump(1_000), 1), 1_000)
    assert jumping?(Enum.take(jump(1_000), 5), 1_500)
    assert jumping?(Enum.take(jump(1_000), 8), 1_870)
  end

  test "125 ms after the landing was reported, no longer" do
    assert Jump.landing_ms() == 125
    assert jumping?(jump(1_000), 1_875)
    assert jumping?(jump(1_000), 2_000)
    refute jumping?(jump(1_000), 2_001)
  end

  test "a fall is no jump: off a ledge, thrown up, or on a lift" do
    refute jumping?(
             [
               {0, {:state, @running}},
               {125, {:state, @falling}},
               {125, {:y, -1.0}},
               {250, {:y, -4.0}}
             ],
             250
           )

    # Thrown up: the height rises without a take-off of the player's own.
    refute jumping?(
             [{0, {:state, @falling}}, {0, {:y, 0.0}}, {125, {:y, 3.0}}, {250, {:y, 6.0}}],
             250
           )

    # A lift: on the ground, whatever the height does.
    refute jumping?([{0, {:state, @running}}, {125, {:y, 2.0}}, {250, {:y, 4.0}}], 250)
  end

  test "a jump off a cliff, low gravity or a glide counts 2 s and no longer" do
    assert Jump.longest_ms() == 2_000
    glide = [{0, {:state, @jumping}} | for(i <- 0..40, do: {i * 125, {:y, 50.0 - i}})]
    assert jumping?(glide, 2_000)
    refute jumping?(glide, 2_001)
    refute jumping?(glide, 5_000)

    # A high jump in low gravity: up for longer than the 2 s.
    refute jumping?(
             [{0, {:state, @jumping}} | for(i <- 0..20, do: {i * 125, {:y, i * 0.4}})],
             2_500
           )

    # Its landing gives no more time either.
    refute jumping?(glide ++ [{5_100, {:state, @running}}], 5_100)
  end

  test "a state repeated in the air starts nothing anew" do
    refute jumping?(
             [{0, {:state, @jumping}}, {1_500, {:state, @jumping}}, {1_900, {:state, 0x40}}],
             2_100
           )
  end

  test "jump after jump with no landing reported in between: each counts from its own take-off" do
    # The client reports a state only when it changed: a hop between two reports leaves the bit set all along.
    hops =
      [{0, {:state, @jumping}}] ++
        for hop <- 0..4,
            {y, i} <- Enum.with_index([0.2, 1.4, 2.4, 2.3, 1.3]),
            do: {hop * 625 + i * 125, {:y, y}}

    assert jumping?(hops, 3_100)
    # The last rise after a descent was seen at 2,625 ms.
    assert jumping?(hops, 4_625)
    refute jumping?(hops, 4_626)
  end

  test "a landing that was never reported: hills are no new jumps once the 2 s are over" do
    lost = [
      {0, {:state, @jumping}},
      {0, {:y, 0.0}},
      {125, {:y, 2.0}},
      {250, {:y, 1.0}},
      {3_000, {:y, 0.0}},
      {3_125, {:y, 0.5}}
    ]

    refute jumping?(lost, 3_125)
    # The next landing that is reported puts it right.
    assert jumping?(lost ++ [{4_000, {:state, @running}}, {4_200, {:state, @jumping}}], 4_300)
  end

  test "a wobble on the way down is no new jump" do
    steps = [
      {0, {:state, @jumping}} | for(i <- 0..24, do: {i * 125, {:y, 20.0 - i + rem(i, 2) * 1.05}})
    ]

    refute jumping?(steps, 2_100)
  end

  test "the jump flag of a swimmer, a flier or one on the ground is no jump" do
    refute jumping?([{0, {:state, 0xC0}}], 0)
    refute jumping?([{0, {:state, 0x140}}], 0)
    # Into the water: that ends it as a landing does.
    refute jumping?([{0, {:state, @jumping}}, {500, {:state, 0x82}}], 626)
  end

  test "an unknown player changes nothing" do
    state = %{player_info: %{}}
    assert Jump.reported(state, @guid, @jumping, 0) == state
    assert Jump.moved(state, @guid, {0.0, 1.0, 0.0}, 0) == state
  end

  test "a jump pad, a trampoline or a throw is no jump, also for who jumped onto it: the client drops the bit" do
    refute jumping?([{0, {:state, @running}}, {100, {:state, @falling}}, {200, {:y, 9.0}}], 250)

    launched = [
      {0, {:state, @jumping}},
      {100, {:y, 1.0}},
      {200, {:y, 0.5}},
      {250, {:state, @falling}},
      {400, {:y, 9.0}}
    ]

    refute jumping?(launched, 400)
  end
end
