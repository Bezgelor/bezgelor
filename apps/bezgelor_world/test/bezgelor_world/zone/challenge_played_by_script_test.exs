defmodule BezgelorWorld.Zone.ChallengePlayedByScriptTest do
  @moduledoc """
  "Dancing with Data" (536, #4054) counted for being in its circle of 76 m: each second gave a whole tier, and gold came
  after three. A map script plays its game and counts the hits (`BezgelorWorld.Scripts.DataMining`), and the panel gives
  it, so `Challenge` leaves both to them.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorWorld.Challenge

  @dancing 536
  # The Darkwhisper Enclave, in Celestion
  @zones [304, 248]
  @now 1_000_000

  test "its area does not unlock it, as it does the others" do
    {s, out} = Challenge.zones_entered(%Challenge{}, @zones, @now)
    assert {s.records, out} == {%{}, []}

    # (the Cursewood, in Celestion too: Cursewood Killer and Bonerazer Slayer)
    {s, _} = Challenge.zones_entered(%Challenge{}, [1575, 248], @now)
    assert [473, 475] -- Map.keys(s.records) == []
  end

  test "the panel's use unlocks and starts it, once" do
    {s, out} = Challenge.given(%Challenge{}, @dancing, @now, ctx())
    assert results(out) == [unlock: 0, activate: 0]
    assert Challenge.active?(s, @dancing)

    {s, _} = Challenge.abandon(s, @dancing, @now)
    assert {^s, []} = Challenge.given(s, @dancing, @now, ctx())
  end

  test "who has it unlocked keeps it: walking in still starts its clock" do
    {s, _} = Challenge.unlock(%Challenge{}, @dancing, @now)
    {s, _} = Challenge.arrived(s, @now, %{ctx() | position: {2516.6, -919.9, -2482.0}})
    {s, _} = Challenge.arrived(s, @now + 1_000, ctx())
    assert Challenge.active?(s, @dancing)
  end

  test "being there counts nothing; after two minutes it has failed, with no cooldown" do
    s = started()

    s =
      for second <- 1..119, reduce: s do
        s ->
          {s, _} = Challenge.tick(s, @now + second * 1_000, ctx())
          assert %{count: 0, tier: 0} = s.active[@dancing]
          s
      end

    {s, out} = Challenge.tick(s, @now + 120_000, ctx())
    assert results(out) == [timer_expired: 0]
    refute Challenge.active?(s, @dancing)
    {s, _} = Challenge.activate(s, @dancing, @now + 120_001, ctx())
    assert Challenge.active?(s, @dancing)
  end

  describe "the row begins again" do
    test "at 0 of the medal worked on; a medal won stays, and is not won twice" do
      {s, _} = Challenge.progress(started(), @dancing, 14, @now)
      {s, out} = Challenge.restart(s, @dancing, @now)
      assert [%{current_count: 0, goal_count: 20, current_tier: 1}] = updates(out)

      {s, out} = Challenge.progress(s, @dancing, 1, @now)
      assert [%{current_count: 1, goal_count: 20, current_tier: 1}] = updates(out)
      {s, out} = Challenge.progress(s, @dancing, 9, @now)
      assert results(out) == []
      {s, out} = Challenge.progress(s, @dancing, 10, @now)
      assert results(out) == [tier_achieved: 1]

      # (silver, 0-based, though the last row was broken)
      {s, _} = Challenge.restart(s, @dancing, @now)
      {s, out} = Challenge.tick(s, @now + 120_000, ctx())
      assert results(out) == [timer_expired: 0, completed: 1]
      assert %{best_tier: 2, completion_count: 1} = s.records[@dancing]
    end

    test "with nothing to take back, or no run, it says nothing" do
      s = started()
      assert {^s, []} = Challenge.restart(s, @dancing, @now)
      assert {%Challenge{}, []} = Challenge.restart(%Challenge{}, @dancing, @now)
    end
  end

  defp started do
    {s, _} = Challenge.given(%Challenge{}, @dancing, @now, ctx())
    s
  end

  # At its indicator, WorldLocation2 26775.
  defp ctx, do: %{position: {2416.6, -919.9, -2482.0}, zones: @zones, world_id: 51}

  defp results(out), do: for({:send, %ServerChallengeResult{} = r} <- out, do: {r.result, r.data})

  defp updates(out),
    do: for({:send, %ServerChallengeUpdate{challenges: cs}} <- out, c <- cs, do: c)
end
