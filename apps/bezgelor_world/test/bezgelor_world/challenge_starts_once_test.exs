defmodule BezgelorWorld.ChallengeStartsOnceTest do
  @moduledoc """
  GitHub #4306: challenges the player had done, or had just given up, began over and over by themselves.

  A challenge starts by itself (first counted kill, use or touch, or the way into its start place) until the character
  has tried it once: finished, failed or given it up (`Challenge.tried?/2`, designed). After that the player starts it,
  from the challenge log, with Retry or with the unit that starts it.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerChallengeResult
  alias BezgelorWorld.Challenge

  # "Pummel the Pumera": Combat, flag 0x20, no start place.
  @pumera 178
  # "Pilfering Pearls": no flag 0x04, starts on the first mollusk used.
  @pearls 328
  @mollusk 26_462
  @seaspine %{position: {-3508.0, -997.1, -5921.6}, zones: [1364, 1305, 1304]}
  # "Flitterfly Chaser": starts on the first flitterfly caught.
  @flitterflies 410
  # "Grimvoid Rampage": flag 0x04 and no unit that starts it, so it starts at its place (43997, radius 200).
  @grimvoid 326
  @inside %{position: {-4759.8, -950.3, 224.3}, zones: [583, 483]}
  @outside %{position: {-4359.8, -950.3, 224.3}, zones: [583, 483]}
  # "Supply Run": its crate starts it.
  @supply_run 47
  @crate 18_389
  @camp %{position: {5619.9, -1013.35, -2449.97}, zones: [943, 937, 126]}

  @cooldown 1_800_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    :ok
  end

  defp unlocked(id), do: %Challenge{} |> Challenge.unlock(id, 0) |> elem(0)

  defp run(id) do
    {s, _} = Challenge.activate(unlocked(id), id, 0, %{force: true})
    assert Challenge.active?(s, id)
    s
  end

  # The state after one run that ended so, and when the next one could start.
  defp tried(id, :finished) do
    {s, _} = Challenge.progress(run(id), id, 100, 1_000)
    assert s.records[id].completion_count == 1
    {s, 1_000 + @cooldown + 1}
  end

  defp tried(id, :failed) do
    over = Challenge.duration_ms(id) + 1
    {s, _} = Challenge.tick(run(id), over, %{})
    assert %{completion_count: 0, failure_count: 1} = s.records[id]
    {s, over + 1}
  end

  defp tried(id, :dismissed) do
    {s, _} = Challenge.abandon(run(id), id, 1_000)
    assert %{completion_count: 0, failure_count: 0} = s.records[id]
    {s, 1_001}
  end

  defp kill(id) do
    creature =
      Enum.find(1..80_000, fn c -> Challenge.info(id).target in Challenge.creature_groups(c) end)

    assert creature, "no creature counts for #{id}"
    {:kill, creature, Challenge.creature_groups(creature)}
  end

  defp use_mollusk do
    {:activate, @mollusk,
     BezgelorWorld.Quest.Relations.target_groups(@mollusk) ++ Challenge.creature_groups(@mollusk)}
  end

  defp catch_flitterfly, do: {:touch, hd(Challenge.info(@flitterflies).touch)}

  # Out of the start place, then in.
  defp walk_in(s, now) do
    {s, _} = Challenge.arrived(s, now, @outside)
    Challenge.arrived(s, now + 1_000, @inside)
  end

  test "one that was never tried starts by itself: by a kill, a use, a touch, and on the way into its place" do
    assert {s, _} = Challenge.event(unlocked(@pumera), kill(@pumera), 1, %{})
    assert Challenge.active?(s, @pumera)

    assert {s, _} = Challenge.event(unlocked(@pearls), use_mollusk(), 1, @seaspine)
    assert s.active[@pearls].count == 1

    assert {s, _} = Challenge.event(unlocked(@flitterflies), catch_flitterfly(), 1, %{})
    assert Challenge.active?(s, @flitterflies)

    assert {s, _} = walk_in(unlocked(@grimvoid), 1)
    assert Challenge.active?(s, @grimvoid)
  end

  for how <- [:finished, :failed, :dismissed] do
    test "one that was #{how} does not start by itself any more, and says nothing" do
      {s, now} = tried(@pumera, unquote(how))
      assert {^s, []} = Challenge.event(s, kill(@pumera), now, %{})

      {s, now} = tried(@pearls, unquote(how))
      # (A line for the server's log, nothing for the player.)
      assert {^s,
              [
                {:log, :info,
                 "used creature 26462: not counted, [328] unlocked but not started" <> _}
              ]} =
               Challenge.event(s, use_mollusk(), now, @seaspine)

      {s, now} = tried(@flitterflies, unquote(how))
      assert {^s, []} = Challenge.event(s, catch_flitterfly(), now, %{})

      {s, now} = tried(@grimvoid, unquote(how))
      assert {s, []} = walk_in(s, now)
      refute Challenge.active?(s, @grimvoid)
    end

    test "one that was #{how} starts when the player asks for it in the log, and then counts" do
      {s, now} = tried(@pumera, unquote(how))
      {s, _} = Challenge.activate(s, @pumera, now, %{})
      assert s.active[@pumera].count == 0
      {s, _} = Challenge.event(s, kill(@pumera), now + 1, %{})
      assert Challenge.active?(s, @pumera) and s.active[@pumera].count > 0
    end

    test "one that was #{how} starts with the unit that starts it" do
      {s, now} = tried(@supply_run, unquote(how))
      {s, _} = Challenge.event(s, {:activate, @crate, []}, now, @camp)
      assert Challenge.active?(s, @supply_run)
    end
  end

  test "a finished one still rests for 30 minutes, a failed or dismissed one does not" do
    {s, _} = tried(@pumera, :finished)
    {s, out} = Challenge.activate(s, @pumera, 1_000 + @cooldown - 1, %{})
    refute Challenge.active?(s, @pumera)
    assert Enum.any?(out, &match?({:send, %ServerChallengeResult{result: :cooldown_active}}, &1))

    for how <- [:failed, :dismissed] do
      {s, now} = tried(@pumera, how)
      {s, _} = Challenge.activate(s, @pumera, now, %{})
      assert Challenge.active?(s, @pumera)
    end
  end

  test "another challenge that was never tried still starts by itself" do
    {s, now} = tried(@pumera, :failed)
    {s, _} = Challenge.unlock(s, @pearls, now)
    {s, _} = Challenge.event(s, use_mollusk(), now + 1, @seaspine)
    assert Challenge.active?(s, @pearls)
    refute Challenge.active?(s, @pumera)
  end

  test "a run that ends with a logout or a teleport is no try" do
    s = Challenge.drop_active(run(@pumera))
    refute Challenge.tried?(s, @pumera)
    {s, _} = Challenge.event(s, kill(@pumera), 1_000, %{})
    assert Challenge.active?(s, @pumera)
  end

  test "giving a run up is kept once" do
    saves = fn out -> for {:save, @pumera, attrs} <- out, do: attrs end

    {s, out} = Challenge.abandon(run(@pumera), @pumera, 1_000)
    assert [%{dismissed_at: %DateTime{}}] = saves.(out)

    {s, _} = Challenge.activate(s, @pumera, 2_000, %{})
    {_s, out} = Challenge.abandon(s, @pumera, 3_000)
    assert saves.(out) == []
  end
end
