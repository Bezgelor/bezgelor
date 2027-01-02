defmodule BezgelorWorld.ChallengeKillOnCooldownTest do
  @moduledoc """
  A Combat challenge with flag 0x20 starts on a kill that counts for it. For 30 minutes after a run every further kill was
  answered with "on cooldown" and a warning in the log, and a kill away from the challenge's start place with "wrong
  area", though the player had asked for nothing. (That a challenge once tried starts by itself no more:
  challenge_starts_once_test.exs.)
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge

  # "Pummel the Pumera" (TargetGroup 5186), no start place.
  @pumera 178
  @cooldown 30 * 60_000
  @now 1_000_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    :ok
  end

  # A creature the challenge counts.
  defp kill(id) do
    creature =
      Enum.find(1..80_000, fn c -> Challenge.info(id).target in Challenge.creature_groups(c) end)

    assert creature, "no creature counts for #{id}"
    {:kill, creature, Challenge.creature_groups(creature)}
  end

  test "a kill starts it, and a kill during a cooldown says nothing" do
    kill = kill(@pumera)
    {s, _} = Challenge.unlock(%Challenge{}, @pumera, @now)

    {started, _} = Challenge.event(s, kill, @now, %{})
    assert Challenge.active?(started, @pumera)

    over = %{s.records[@pumera] | cooldown_until: @now + @cooldown}
    resting = %{s | records: %{@pumera => over}}

    assert {^resting, []} = Challenge.event(resting, kill, @now + 1_000, %{})
  end

  test "asked for in the log it is still refused with the reason" do
    {s, _} = Challenge.unlock(%Challenge{}, @pumera, @now)
    over = %{s.records[@pumera] | cooldown_until: @now + @cooldown}
    resting = %{s | records: %{@pumera => over}}

    {after_it, out} = Challenge.activate(resting, @pumera, @now + 1_000, %{})
    refute Challenge.active?(after_it, @pumera)
    assert Enum.any?(out, &match?({:log, :warning, _}, &1))
    assert length(out) == 2
  end

  test "a kill in the area but away from the start place starts nothing and says nothing" do
    # (flag 0x20: a kill starts it; 0x04: at its start place only)
    {id, info} =
      Enum.find_value(1..1_200, fn id ->
        case Challenge.info(id) do
          %{type: 0, flags: flags, start_location: loc, plug: plug} = info
          when loc > 0 and not is_integer(plug) ->
            Bitwise.band(flags, 0x24) == 0x24 and {id, info}

          _ ->
            false
        end
      end)

    {:ok, place} = BezgelorData.get_world_location(info.start_location)
    far = {place.position0 + 5_000.0, place.position1, place.position2}
    {s, _} = Challenge.unlock(%Challenge{}, id, @now)

    assert {^s, []} = Challenge.event(s, kill(id), @now, %{position: far})
  end
end
