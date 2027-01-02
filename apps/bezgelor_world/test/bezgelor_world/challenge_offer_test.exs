defmodule BezgelorWorld.ChallengeOfferTest do
  @moduledoc """
  `Challenge.offer/4`, the start by a unit a player uses: it starts the challenge as the log's Activate does, but
  leaves another running challenge of the same type alone (Pilfering Pearls 328 and Record Time 315, both Collect).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerChallengeResult
  alias BezgelorWorld.Challenge

  @pearls 328
  @record_time 315

  setup do
    {s, _} = Challenge.unlock(%Challenge{}, @pearls, 0)
    {s, _} = Challenge.unlock(s, @record_time, 0)
    {:ok, s: s}
  end

  test "it starts an unlocked challenge", %{s: s} do
    {s, _out} = Challenge.offer(s, @pearls, 1_000, %{force: true})
    assert Challenge.active?(s, @pearls)
  end

  test "another running challenge of its type goes on, and the client is told", %{s: s} do
    {s, _} = Challenge.activate(s, @record_time, 1_000, %{force: true})
    {after_offer, out} = Challenge.offer(s, @pearls, 2_000, %{force: true})

    assert after_offer == s

    assert [%{challenge_id: @pearls, data: @record_time}] =
             for({:send, %ServerChallengeResult{} = packet} <- out, do: packet)
  end

  test "one that runs already goes on as it is", %{s: s} do
    {s, _} = Challenge.activate(s, @pearls, 1_000, %{force: true})
    assert Challenge.offer(s, @pearls, 2_000, %{force: true}) == {s, []}
  end
end
