defmodule BezgelorWorld.Script.HycrestInsurrectionCouncilTest do
  @moduledoc """
  Who talks in the Hycrest Insurrection and when (`routes.council` and the `line` verb): the council at the rally
  points, its talk while a vote is open, the lines of the stages, and the scene after the finale.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.{Council, Stage}

  @barn {-2526.8, -925.8, -1190.9}
  @vesna 17_778
  @ayita 48_032
  @lysion 17_777
  @council [@vesna, @ayita, @lysion]
  @stages [418 | Enum.to_list(420..434)]

  defp adventure do
    zone =
      start_zone(
        scripts: [{:map, :all, Adventure, nil}],
        instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[418] end, 3_000)
    player = enter(zone, connection(), position: @barn, character: %{level: 15})
    {zone, player}
  end

  defp live(zone, id),
    do: zone |> creatures_of(id, @barn, 3_000.0) |> Enum.filter(&(&1.ai.state != :dead))

  defp timer(zone, name), do: trigger(zone, "HycrestInsurrection", :on_timer, [name, nil])
  defp stage(zone, ev), do: Instance.scripts(zone, {:signal_maps, "stage", %{event: ev}})

  # One unit of `creature` said the client's line `text`, once.
  defp assert_said(zone, creature, text) do
    guids = for c <- live(zone, creature), do: c.entity.guid
    said = fn -> for {_, {:say, guid, {:line, ^text}}} <- actions(zone), do: guid end
    assert eventually(fn -> said.() != [] end, 3_000), "#{creature} did not say #{text}"
    assert [guid] = said.()
    assert guid in guids
  end

  defp lines do
    c = Council.data()

    stages =
      for ev <- @stages, t <- Stage.stage(ev)["triggers"], %{"line" => _} = v <- t["do"], do: v

    ends = for {_, e} <- c["ends"], v <- e["say"], do: v
    talks = c["votes"] |> Map.values() |> List.flatten()
    stages ++ ends ++ talks ++ Map.values(c["sent"]) ++ Map.values(c["done"])
  end

  test "every line is a text of the client and every speaker a creature" do
    assert length(lines()) > 60

    for v <- lines() do
      for id <- List.wrap(v["line"]),
          do: assert({:ok, text} = BezgelorData.get_text(id)) && assert(text != "")

      for id <- List.wrap(v["by"]),
          do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id))

      if v["head"], do: assert(is_integer(v["by"]), "a portrait is one creature")
    end
  end

  test "the talk of each vote ends before the vote does, by members who stand at every rally point" do
    c = Council.data()

    for {vote, talk} <- c["votes"] do
      assert c["first_ms"] + length(talk) * c["gap_ms"] <= 45_000, "vote #{vote} is open for 45 s"

      for v <- talk,
          {rally, members} <- c["rallies"],
          do: assert(v["by"] in Enum.map(members, & &1["spawn"]), "#{rally}: #{v["by"]}")
    end

    # who sends the group off is told apart by the mission, and every voted mission has somebody
    voted =
      for {id, v} <- Stage.routes()["votes"], id != "54", ev <- v["options"], uniq: true, do: ev

    for ev <- voted, do: assert(Council.sent(ev), "nobody sends the group to #{ev}")
  end

  test "the council takes the barn over from the intro's Vesna, argues while the vote is open, and the winner's advocate sees the group off" do
    {zone, player} = adventure()
    activity(zone, {:stop, 418, :success})

    assert eventually(fn -> Enum.all?(@council, &(length(live(zone, &1)) == 1)) end, 4_000),
           "one of each: #{inspect(script_errors(zone), limit: 2)}"

    # (Prema is there only once she has been rescued)
    assert live(zone, 51_047) == [] and length(live(zone, 51_048)) == 1

    assert eventually(fn -> public_events(zone)[419] && public_events(zone)[419].vote end, 8_000)
    timer(zone, {:council, 45, 0})
    assert_said(zone, @ayita, 464_075)

    Instance.activity(zone, player, {:vote, %{event_id: 419, vote_id: 45, team: 1, choice: 1}})
    assert eventually(fn -> match?(%{status: :active}, public_events(zone)[421]) end, 3_000)
    assert_action(zone, {:cancel_timer, {:council, 45, 1}})
    assert_said(zone, @vesna, 465_551)

    timer(zone, {:council_leaves})

    assert eventually(fn -> Enum.all?(@council, &(live(zone, &1) == [])) end, 3_000),
           "the council stays behind"

    # and it waits at the next rally point
    activity(zone, {:stop, 421, :success})
    assert eventually(fn -> Enum.all?(@council, &(length(live(zone, &1)) == 1)) end, 4_000)
    [vesna] = live(zone, @vesna)
    assert Context.distance(vesna.entity.position, Stage.anchor(24_808)) < 15.0
    assert script_errors(zone) == []
  end

  test "Prema stands with her father once she has been rescued" do
    ids = for {:spawn, id, _, _} <- Council.gather(1776, [420]), do: id
    assert 51_047 in ids
    refute 51_047 in for({:spawn, id, _, _} <- Council.gather(1776, [421]), do: id)
  end

  test "a stage that starts with a member of the council at the rally point leaves one of them" do
    # Coup de Grace starts with Lysion in the farmhouse (1776), Raid Warning with Vesna in the barn (1772)
    assert [{:despawn, {:spawned, tag}}] = Council.make_way(434, 1776)
    assert tag == Stage.tag("council_#{@lysion}")
    assert Council.make_way(430, 1776) == []
    assert [{:despawn, {:spawned, vesna}}] = Council.make_way(430, 1772)
    assert vesna == Stage.tag("council_#{@vesna}")
    # The Underground's Lysion is another Creature2 row
    assert Council.make_way(431, 1776) == [
             {:despawn, {:spawned, Stage.tag("council_#{@lysion}")}}
           ]
  end

  test "a stage speaks: a unit there says the line, the communicator plays the others" do
    {zone, _player} = adventure()
    stage(zone, 430)
    assert eventually(fn -> live(zone, @vesna) != [] end, 3_000)

    [call] =
      for t <- Stage.stage(430)["triggers"],
          t["id"] == "vesna",
          %{"head" => true} = v <- t["do"],
          do: v

    timer(zone, {:line, 430, call})
    assert_action(zone, {:talking_head, :players, {:text, 458_084, @lysion}})

    timer(zone, {:line, 430, %{"line" => 458_086, "by" => @vesna}})
    assert_said(zone, @vesna, 458_086)

    # Ayita's word on the last captive comes when her stage has ended
    [home] = for t <- Stage.stage(420)["triggers"], t["id"] == "prema_free", %{"after_stage" => true} = v <- t["do"], do: v
    timer(zone, {:line, home})
    assert_action(zone, {:talking_head, :players, {:text, 444_044, @ayita}})

    # nobody there: nothing is said, and a line of a stage that is over is not said either
    before = length(actions(zone))
    timer(zone, {:line, 430, %{"line" => 465_698, "by" => 17_928}})
    timer(zone, {:line, 433, call})
    assert length(actions(zone)) == before
    assert script_errors(zone) == []
  end

  test "after the finale the people of its ending stand where it ended, and the Caretaker judges the run" do
    path = [433, 430, 426, 423, 420]
    ids = for {:spawn, id, _, _} <- Council.ending(433), do: id
    assert Enum.all?([@vesna, 51_119, 51_120, 51_121, 51_122], &(&1 in ids))

    verdict = for %{"by" => 53_455} = v <- Council.closing(path, 3), do: v["line"]
    assert verdict == [455_474, 455_508, 455_500], "gold, Breach of Protocol, Priority Target"
    # no medal: the mission and the finale only
    assert [455_509, 455_507] ==
             for(
               %{"by" => 53_455} = v <- Council.closing([434, 431, 427, 424, 421], 0),
               do: v["line"]
             )

    for ev <- [432, 433, 434] do
      standing = for {:spawn, id, _, _} <- Council.ending(ev), do: id

      # a line on the communicator needs nobody there
      for %{"by" => by} = v <- Council.data()["ends"][to_string(ev)]["say"],
          !v["head"],
          id <- List.wrap(by),
          do: assert(id in standing, "#{ev}: #{id} speaks and is not there")
    end
  end
end
