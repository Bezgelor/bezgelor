defmodule BezgelorWorld.Zone.ChallengeRetryTest do
  @moduledoc """
  Player report 1078: a challenge that timed out before any tier was reached (Licking Lolli-Lopps,
  Celestion) went on the 30-minute cooldown, so the Retry button in the failed-challenge panel was
  refused with CooldownActive. A failure now allows an immediate retry; a run that ends with a tier
  reached is a completion, with the cooldown (`Challenge.fail/5`, designed).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerChallengeResult
  alias BezgelorWorld.Challenge

  # Arachnicide (252): one tier, not time-tiered, no zone restriction for the timer test.
  @arachnicide 252
  @cooldown_ms 1_800_000
  @area_fail_ms 10_000

  # Its own time limit (`Challenge.duration_ms/1`, 6 minutes in the retail recordings).
  defp duration, do: Challenge.duration_ms(@arachnicide)

  defp started(now) do
    {s, _} = Challenge.unlock(%Challenge{}, @arachnicide, now)
    {s, _} = Challenge.activate(s, @arachnicide, now, %{force: true})
    s
  end

  test "a challenge that times out with no tier reached can be started again at once" do
    now = 1_000_000
    {s, _} = Challenge.tick(started(now), now + duration() + 1, %{})
    refute Challenge.active?(s, @arachnicide)

    {s, out} = Challenge.activate(s, @arachnicide, now + duration() + 2, %{touched: true})

    assert Challenge.active?(s, @arachnicide)
    refute Enum.any?(out, &match?({:send, %ServerChallengeResult{result: :cooldown_active}}, &1))
  end

  test "a run that leaves its area after a tier was reached has the 30-minute cooldown" do
    now = 1_000_000
    s = put_in(started(now).active[@arachnicide].tier, 1)

    # Leaving the area with the bronze tier already reached completes the run with it.
    {s, _} = Challenge.tick(s, now + 1, %{zones: [0]})
    {s, _} = Challenge.tick(s, now + @area_fail_ms + 1, %{zones: [0]})
    refute Challenge.active?(s, @arachnicide)
    assert %{completion_count: 1, failure_count: 0} = s.records[@arachnicide]
    assert s.records[@arachnicide].cooldown_until == now + @area_fail_ms + 1 + @cooldown_ms

    {s, out} = Challenge.activate(s, @arachnicide, now + @area_fail_ms + 2, %{touched: true})
    refute Challenge.active?(s, @arachnicide)
    assert Enum.any?(out, &match?({:send, %ServerChallengeResult{result: :cooldown_active}}, &1))
  end
end
