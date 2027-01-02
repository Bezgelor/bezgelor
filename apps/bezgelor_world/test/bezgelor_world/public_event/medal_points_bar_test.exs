defmodule BezgelorWorld.PublicEvent.MedalPointsBarTest do
  @moduledoc """
  The medal points on the client's dungeon bar (the addon `DungeonMedals`). It shows
  `peEvent:GetStat(PublicEventStatType.MedalPoints)`, a stat of the member's own that the client takes from three
  messages only: ServerPublicEventPersonalStatUpdate (0x013B), ServerPublicEventPersonalStatsUpdate (0x0137) and the
  personal stats of ServerPublicEventEnd (0x00D6). The scoreboard's ServerPublicEventStatsUpdate (0x0130) fills other
  tables. In an event whose medal comes from the group's points (`medal: :points`) all of them carry the group's total.

  What an objective is worth is read from the client's table (`Data.template/1`). No test can see the bar itself.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  # Stormtalon's Lair: two bosses, and an optional objective that counts more than one.
  @lair 145
  @first_boss 312
  @second_boss 313
  @counted 464
  # its challenges that hold unless a script fails them, those with medal points
  @held [844, 2380, 2381, 2382]

  @medal_points_stat 13

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 20}
  @other %{guid: 0x2000_0002, character_id: 2, name: "Other", class: 2, path: 1, level: 20}

  defp worth(event_id, objective_id) do
    points = Enum.find(Data.template(event_id).objectives, &(&1.id == objective_id)).medal_points
    assert points > 0, "objective #{objective_id} has no medal points in this client's table"
    points
  end

  defp running(id, players) do
    {e, _} = PublicEvent.new(Data.template(id), Definitions.get(id), 1_000)
    Enum.reduce(players, e, fn p, e -> e |> PublicEvent.join(p, 2_000) |> elem(0) end)
  end

  # The medal points an `out` puts on the bar of `guid`, in order.
  defp bar(out, guid) do
    Enum.flat_map(out, fn
      {:members, %World.ServerPublicEventPersonalStatUpdate{stat: :medal_points, value: v}} ->
        [v]

      {:send, ^guid, %World.ServerPublicEventPersonalStatUpdate{stat: :medal_points, value: v}} ->
        [v]

      _ ->
        []
    end)
  end

  defp ends(out),
    do: for({:send, guid, %World.ServerPublicEventEnd{} = p} <- out, into: %{}, do: {guid, p})

  describe "a dungeon, whose medal comes from the group's points" do
    test "an objective a script completes, for nobody in particular, puts the new total on every member's bar" do
      e = running(@lair, [@player, @other])

      {e, out} = PublicEvent.advance(e, @first_boss, 1, 3_000, nil)
      first = worth(@lair, @first_boss)
      assert bar(out, @player.guid) == [first]
      assert bar(out, @other.guid) == [first]

      {_e, out} = PublicEvent.advance(e, @second_boss, 1, 4_000, nil)

      assert bar(out, @player.guid) == [first + worth(@lair, @second_boss)],
             "the total, not the last objective's points"
    end

    test "the total does not depend on who did the work" do
      e = running(@lair, [@player, @other])
      {_e, out} = PublicEvent.advance(e, @first_boss, 1, 3_000, @player.guid)
      assert bar(out, @player.guid) == [worth(@lair, @first_boss)]
      assert bar(out, @other.guid) == [worth(@lair, @first_boss)]
    end

    test "nothing is sent while the total stays the same: half an objective, or a failed one" do
      e = running(@lair, [@player])
      {e, _} = PublicEvent.activate(e, @counted, 2_500)
      {e, out} = PublicEvent.advance(e, @counted, 1, 3_000, @player.guid)
      assert e.objectives[@counted].status == :active
      assert bar(out, @player.guid) == []

      {e, out} = PublicEvent.fail(e, @counted, 4_000)
      assert e.objectives[@counted].status == :failed
      assert bar(out, @player.guid) == []
    end

    test "who joins late, or comes back, gets the total after ServerPublicEventStart" do
      e = running(@lair, [@player])
      {e, _} = PublicEvent.advance(e, @first_boss, 1, 3_000, nil)
      total = worth(@lair, @first_boss)

      {e, out} = PublicEvent.join(e, @other, 4_000)
      assert [{:send, _, %World.ServerPublicEventStart{}} | rest] = out
      assert bar(rest, @other.guid) == [total]
      assert bar(out, @player.guid) == [], "only who joins is told"

      {e, _} = PublicEvent.leave(e, @player.guid, :left_area)
      {e, _} = PublicEvent.advance(e, @second_boss, 1, 5_000, nil)
      {_e, out} = PublicEvent.join(e, @player, 6_000)
      assert [{:send, _, %World.ServerPublicEventStart{}} | rest] = out
      assert bar(rest, @player.guid) == [total + worth(@lair, @second_boss)]
    end

    test "the end carries the total the medal is given for, the bonuses that hold to the end included" do
      e = running(@lair, [@player, @other])
      {e, _} = PublicEvent.activate(e, @counted, 2_500)
      {e, _} = PublicEvent.advance(e, @counted, 1, 3_000, @player.guid)
      {e, _} = PublicEvent.advance(e, @first_boss, 1, 3_500, @player.guid)

      # (the challenges nobody failed: they succeed with the event)
      held = Enum.filter(@held, &(e.objectives[&1].status == :active))
      assert held != []

      {_e, out} = PublicEvent.finish(e, :success, 9_000)
      total = worth(@lair, @first_boss) + Enum.sum(Enum.map(held, &worth(@lair, &1)))
      ends = ends(out)
      assert ends |> Map.keys() |> Enum.sort() == [@player.guid, @other.guid]

      for {_guid, p} <- ends do
        assert p.personal_stats.medal_points == total
        assert Enum.map(p.participants, & &1.stats.medal_points) == [total, total]
        assert [%{stats: %{medal_points: ^total}}] = p.team_stats
      end

      # A member's own contribution is still their own.
      assert ends[@player.guid].personal_stats.contributions > 0
      refute Map.has_key?(ends[@other.guid].personal_stats, :contributions)
    end

    test "the scoreboard carries the same total, once for the team" do
      e = running(@lair, [@player, @other])
      {e, _} = PublicEvent.advance(e, @first_boss, 1, 3_000, nil)
      total = worth(@lair, @first_boss)
      assert [%{stats: %{medal_points: ^total}}] = PublicEvent.summary_team_stats(e)

      assert Enum.map(PublicEvent.summary_participants(e), & &1.stats.medal_points) == [
               total,
               total
             ]
    end
  end

  describe "events with another medal stay as they were" do
    test "a medal by contribution (Dominion Ultrabot): no message of the total, each member's own points at the end" do
      {e, _} = PublicEvent.new(Data.template(154), Definitions.get(154), 1_000)
      {e, joined} = PublicEvent.join(e, @player, 2_000)
      {e, joined_too} = PublicEvent.join(e, @other, 2_000)
      {_e, out} = PublicEvent.advance(e, 371, 1, 3_000, @player.guid)

      assert bar(joined ++ joined_too ++ out, @player.guid) == []
      ends = ends(out)
      mine = ends[@player.guid].personal_stats
      assert mine.medal_points == mine.contributions
      refute Map.has_key?(ends[@other.guid].personal_stats, :medal_points)
    end

    test "a medal by bonus objectives (the expeditions): no message of the total" do
      expeditions = for {id, %{medal: :bonus}} <- Definitions.all(), Data.template(id), do: id
      assert expeditions != []

      for id <- expeditions do
        {e, _} = PublicEvent.new(Data.template(id), Definitions.get(id), 1_000)
        {e, joined} = PublicEvent.join(e, @player, 2_000)

        done =
          for {objective_id, _} <- e.objectives,
              {_, out} = PublicEvent.succeed(e, objective_id, 3_000),
              item <- out,
              do: item

        assert bar(joined ++ done, @player.guid) == [], "event #{id}"
      end
    end
  end

  test "in a zone: the message reaches the member as the client reads it" do
    # (a small event of three steps, given points of its own)
    definition = %{
      "id" => 142,
      "start" => %{"kind" => "script"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40,
      "medal" => "points",
      "points" => %{"773" => 70},
      "sequence" => [[773], [774], [308]]
    }

    zone =
      start_zone(public_events: Definitions.parse(%{"events" => [definition]}) |> Map.values())

    enter(zone, connection(), position: {1.0, 0.0, 1.0})
    assert :ok = activity(zone, {:start, 142, :gm})
    await_packet(:server_public_event_start)

    assert read_stat(await_packet(:server_public_event_personal_stat_update)) ==
             {142, @medal_points_stat, 0}

    assert :ok = activity(zone, {:advance, 142, 773, 5})

    assert read_stat(await_packet(:server_public_event_personal_stat_update)) ==
             {142, @medal_points_stat, 70}
  end

  # `EventId 14, StatType u32, Value u32`
  defp read_stat(payload) do
    {:ok, event_id, r} = payload |> PacketReader.new() |> PacketReader.read_bits(14)
    {:ok, stat, r} = PacketReader.read_bits(r, 32)
    {:ok, value, _} = PacketReader.read_bits(r, 32)
    {event_id, stat, value}
  end
end
