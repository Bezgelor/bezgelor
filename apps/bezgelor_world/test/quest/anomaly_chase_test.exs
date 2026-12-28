defmodule BezgelorWorld.Quest.AnomalyChaseTest do
  @moduledoc """
  "Spatial Anomaly" (5684, Crimson Isle, GitHub #977): the anomaly flies Spline2 6898 up the plateau and leaves
  residues that let the player jump after it (`BezgelorWorld.Scripts.AnomalyChases`). Times and places are those of
  a recording of 2016-09-23 (the data's `basis`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.AnomalyChases
  alias BezgelorWorld.Quest.MemoryStore

  @quest 5684
  @objective 8476
  @world 870
  @anomaly 12_535
  @residue 14_014
  @jump 31_091
  @no_fall_damage 51_694
  @zum_up {-7687.8, -864.3, -601.0}
  # Story panels and the Datachron's line.
  @appears "An odd spatial anomaly appears before your eyes. Follow it to get a reading!"
  @double_jump 685_893
  @left 123_231
  @taken 123_232
  @done 152_148

  setup do
    id = 74_000 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    {:ok, chase} = AnomalyChases.chase(@objective)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 840_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [@world], BezgelorWorld.Scripts.AnomalyChases,
           %{world_id: @world, slug: {:anomaly_chases, @world}}}
        ]
      )

    # The chase's own timers (all over a second) are fired by hand: no test races the flight.
    hold_timers(zone, script(zone, "AnomalyChases").id, 1_001)
    {:ok, id: id, zone: zone, chase: chase, start: hd(chase.points)}
  end

  describe "the data" do
    test "the anomaly leaves residues at the nodes the client's spline marks, at 9 m/s", %{
      chase: chase
    } do
      assert [%{node: 2, silent?: false}, %{node: 3, silent?: false}, %{node: 10, silent?: true}] =
               Enum.sort_by(chase.residues, & &1.node)

      # Recording: residue 1 is there 7.6 s after it set off, residue 3 12.3 s later; the end after some 25.6 s.
      ms = Map.new(chase.residues, &{&1.node, &1.ms})
      assert_in_delta ms[2], 7_550, 150
      assert_in_delta ms[10] - ms[2], 12_300, 300
      assert_in_delta chase.fly_ms, 25_600, 150
      assert_in_delta chase.speed, 9.0, 0.5
    end

    test "every world with a chase has its script" do
      for world <- AnomalyChases.worlds() do
        assert Enum.any?(BezgelorWorld.Script.Registry.lookup(:map, world), fn {module, _} ->
                 module == BezgelorWorld.Scripts.AnomalyChases
               end)
      end
    end
  end

  describe "the chase" do
    test "the anomaly appears at the pile, waits 1.5 s, then flies the whole spline in 25.6 s",
         %{id: id, zone: zone, start: start} do
      guid = follow(zone, id, start)
      key = {guid, @objective}

      assert panels(packets_with(&panel?/1)) == [@double_jump]
      assert_action(zone, {:packet, ^guid, %ServerChat{channel_type: 23, text: @appears}})

      assert [at_start] = units(zone, @anomaly)
      assert distance(at_start.entity.position, start) < 0.1
      assert at_start.spawn_def.only_for == guid
      assert units(zone, @residue) == []

      log = for {"AnomalyChases", action} <- actions(zone), do: action
      assert {:timer, {:fly, key, 1}, 1_500} in log
      assert [first] = for({:timer, {:residue, ^key, 1, 2}, ms} <- log, do: ms)
      assert_in_delta first, 1_500 + 7_550, 150

      timer(zone, {:fly, key, 1})
      assert [{points, speed}] = for({_, {:move_path, _, p, v}} <- actions(zone), do: {p, v})
      {:ok, %{nodes: nodes}} = Store.get_spline(6898)
      last = Enum.at(nodes, -2)
      assert distance(List.last(points), {last.position0, last.position1, last.position2}) < 0.1
      assert_in_delta way([start | points]) / speed, 25.6, 0.2
    end

    test "a residue is its player's alone", %{id: id, zone: zone, start: start, chase: chase} do
      guid = follow(zone, id, start)
      packets_with(&panel?/1)
      fire(zone, id, 2)

      assert [residue] = units(zone, @residue)
      assert distance(residue.entity.position, node(chase, 2)) < 0.1
      assert residue.spawn_def.only_for == guid
      assert panels(packets_with(&panel?/1)) == [@left]
    end

    test "a residue gives the jump to the player who comes within 6 m, each time they come, the third without a word",
         %{id: id, zone: zone, start: start, chase: chase} do
      guid = follow(zone, id, start)
      first = node(chase, 2)
      packets_with(&panel?/1)

      fire(zone, id, 2)
      packets_with(&panel?/1)
      Instance.player_moved(zone, guid, node(chase, 3), nil)
      Process.sleep(600)
      refute has?(zone, guid, @jump), "the anomaly has not been at node 3 yet"

      Instance.player_moved(zone, guid, up(first, 6.5), nil)
      Process.sleep(600)
      refute has?(zone, guid, @jump), "6.5 m over it is not in it"
      collect_packets_for(100)

      Instance.player_moved(zone, guid, up(first, 5.5), nil)
      assert eventually(fn -> has?(zone, guid, @jump) end, 1_500)
      assert panels(packets_with(&panel?/1)) == [@taken]

      # Standing in it does nothing more; coming back does.
      assert panels(collect_packets_for(700)) == []
      Instance.player_moved(zone, guid, up(first, 9.0), nil)
      run = fn -> script_state(zone, "AnomalyChases").runs[{guid, @objective}] end
      assert eventually(fn -> run.().inside == [] end, 3_000)
      collect_packets_for(100)
      Instance.player_moved(zone, guid, first, nil)
      packets = packets_with(&panel?/1)
      assert Enum.any?(packets, &spell_start?/1)
      assert panels(packets) == [@taken]

      fire(zone, id, 10)
      Instance.player_moved(zone, guid, node(chase, 10), nil)
      packets = packets_with(&spell_start?/1)
      assert Enum.any?(packets, &spell_start?/1)
      assert panels(packets) == []
    end

    test "the step is done as the player gets to the plateau: the line, and Zum's greeting, once",
         %{id: id, zone: zone, start: start} do
      guid = follow(zone, id, start)
      packets_with(&panel?/1)

      to_plateau(zone, id, guid)
      assert @done in panels(packets_with(&panel?/1))

      Instance.player_moved(zone, guid, @zum_up, nil)
      assert_action(zone, {:say, _, {:text_id, 215_751}}, 2_000)
      Process.sleep(1_000)
      assert [_] = for({_, {:say, _, {:text_id, 215_751}}} <- actions(zone), do: :said)
      assert length(units(zone, @anomaly)) == 1, "the anomaly flies on"

      # The second line comes while the quest is still to be handed in.
      timer(zone, {:greeted, {guid, @objective}, 1})
      assert_action(zone, {:say, _, {:text_id, 361_125}}, 2_000)
    end

    test "the residues stay until the quest is handed in, so a player who falls can climb to Zum again",
         %{id: id, zone: zone, start: start} do
      guid = follow(zone, id, start)
      fire(zone, id, 2)
      to_plateau(zone, id, guid)
      Instance.player_moved(zone, guid, @zum_up, nil)
      assert_action(zone, {:say, _, {:text_id, 215_751}}, 2_000)

      timer(zone, {:gone, {guid, @objective}, 1})
      assert units(zone, @anomaly) == []
      assert length(units(zone, @residue)) == 1

      Instance.quest_complete(zone, guid, @quest, 0, false)
      assert eventually(fn -> units(zone, @residue) == [] end, 2_000)
      timer(zone, {:greeted, {guid, @objective}, 1})
      refute Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, 361_125}}}, &1))

      Instance.player_moved(zone, guid, start, nil)
      Process.sleep(1_500)
      assert units(zone, @anomaly) == [], "handed in: no new chase"
    end

    test "one who has done the step and not handed in gets an anomaly at the pile",
         %{id: id, zone: zone, start: start} do
      MemoryStore.save_quest(id, %{id: @quest, state: 2, flags: 2, objectives: [1], reset: nil})
      enter_at(zone, id, start)
      assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_500)
    end

    test "it starts with the accept, not at the next look", %{id: id, zone: zone, start: start} do
      hold_timers(zone, script(zone, "AnomalyChases").id, 0)
      guid = enter_at(zone, id, start)
      Instance.quest_accept(zone, guid, @quest)
      assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_000)
    end

    test "not while the player's client is still loading", %{id: id, zone: zone, start: start} do
      Application.put_env(:bezgelor_world, :arrival_grace_ms, 3_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, 0) end)
      accept(id)
      entered = System.monotonic_time(:millisecond)
      enter_at(zone, id, start, arriving: true)
      assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 10_000)
      assert System.monotonic_time(:millisecond) - entered >= 3_000
    end

    test "each player chases their own", %{id: id, zone: zone, start: start} do
      for i <- [id, id + 1], do: accept(i)
      one = enter_at(zone, id, start)
      two = enter_at(zone, id + 1, start)

      assert eventually(fn -> length(units(zone, @anomaly)) == 2 end, 2_000)

      assert zone |> units(@anomaly) |> Enum.map(& &1.spawn_def.only_for) |> Enum.sort() ==
               Enum.sort([one, two])

      # One who leaves takes theirs along.
      Instance.leave(zone, two)
      assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_000)
    end

    test "gone at the end, its residues stay for the player; back at the start there is a new one",
         %{id: id, zone: zone, start: start, chase: chase} do
      guid = follow(zone, id, start)
      fire(zone, id, 2)
      Instance.player_moved(zone, guid, node(chase, 2), nil)
      collect_packets_for(500)

      timer(zone, {:gone, {guid, @objective}, 1})
      assert units(zone, @anomaly) == []
      assert length(units(zone, @residue)) == 1

      Instance.player_moved(zone, guid, start, nil)
      assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_500)
      assert units(zone, @residue) == [], "the old chase's residues are gone"

      # A timer of the last chase does nothing to this one, and its first lines are not said again.
      timer(zone, {:gone, {guid, @objective}, 1})
      assert length(units(zone, @anomaly)) == 1
      refute @double_jump in panels(collect_packets_for(500))
    end

    test "nobody without the quest gets one", %{id: id, zone: zone, start: start} do
      enter_at(zone, id, start)
      Process.sleep(1_500)
      assert units(zone, @anomaly) == []
    end
  end

  describe "the plateau's edge" do
    test "crossing it, in or out, takes the falling damage away for a moment", %{
      id: id,
      zone: zone
    } do
      guid = enter_at(zone, id, {-7690.9, -860.0, -578.0})
      seen(zone, guid, false)
      refute has?(zone, guid, @no_fall_damage)

      Instance.player_moved(zone, guid, {-7690.9, -861.0, -588.0}, nil)
      assert eventually(fn -> has?(zone, guid, @no_fall_damage) end, 1_500), "in"

      assert eventually(fn -> not has?(zone, guid, @no_fall_damage) end, 6_000)
      Instance.player_moved(zone, guid, {-7690.9, -865.0, -580.0}, nil)
      assert eventually(fn -> has?(zone, guid, @no_fall_damage) end, 1_500), "out"

      # The rock goes on outside the circle: whoever stands there a while and drops then has it too.
      assert eventually(fn -> not has?(zone, guid, @no_fall_damage) end, 6_000)
      Instance.player_moved(zone, guid, {-7690.9, -872.0, -578.0}, nil)
      assert eventually(fn -> has?(zone, guid, @no_fall_damage) end, 1_500), "the drop"
    end

    test "so does a drop where the rock ends inside the circle", %{id: id, zone: zone} do
      guid = enter_at(zone, id, {-7690.9, -863.0, -588.0})
      seen(zone, guid, true)
      Instance.player_moved(zone, guid, {-7690.9, -873.0, -586.0}, nil)
      assert eventually(fn -> has?(zone, guid, @no_fall_damage) end, 1_500)
    end

    test "running about under it does nothing", %{id: id, zone: zone} do
      guid = enter_at(zone, id, {-7690.9, -873.6, -578.0})
      Process.sleep(600)
      Instance.player_moved(zone, guid, {-7690.9, -873.6, -596.0}, nil)
      Process.sleep(1_200)
      refute has?(zone, guid, @no_fall_damage)
    end
  end

  # -- helpers ------------------------------------------------------------------------------------

  defp accept(id),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

  # The quest accepted at the pile, its anomaly there.
  defp follow(zone, id, start) do
    accept(id)
    guid = enter_at(zone, id, start)
    assert eventually(fn -> units(zone, @anomaly) != [] end, 2_000)
    guid
  end

  defp to_plateau(zone, id, guid) do
    Instance.player_moved(zone, guid, {-7690.0, -862.0, -585.0}, nil)
    assert eventually(fn -> objectives(id) == [1] end, 2_000)
  end

  # The script has seen the player at the ledge's height, over its circle or not.
  defp seen(zone, guid, on?) do
    ledge = fn -> script_state(zone, "AnomalyChases").ledges[{guid, @objective}] end
    assert eventually(fn -> match?(%{on?: ^on?}, ledge.()) end, 2_000)
  end

  defp enter_at(zone, id, position, more \\ []),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 3, faction_id: 166, race: 13] ++ more,
        health: 500
      )

  # The residue of node `node`, now.
  defp fire(zone, id, node), do: timer(zone, {:residue, {player_guid(id), @objective}, 1, node})

  defp timer(zone, name), do: trigger(zone, "AnomalyChases", :on_timer, [name, nil])

  defp units(zone, creature_id),
    do: creatures_of(zone, creature_id, {-7690.0, -900.0, -530.0}, 400.0)

  defp objectives(id) do
    (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
  end

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []
  defp has?(zone, guid, spell), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell))

  defp panels(packets),
    do:
      for({:server_story_panel_custom_show, <<text::little-32, _::binary>>} <- packets, do: text)

  # The packets up to the first for which `found?` holds, and those of a moment after it.
  defp packets_with(found?, tries \\ 20) do
    packets = collect_packets_for(200)

    if tries == 0 or Enum.any?(packets, found?),
      do: packets ++ collect_packets_for(300),
      else: packets ++ packets_with(found?, tries - 1)
  end

  defp panel?({opcode, _payload}), do: opcode == :server_story_panel_custom_show

  defp spell_start?(packet), do: elem(packet, 0) == :server_spell_start

  defp way(points),
    do: points |> Enum.chunk_every(2, 1, :discard) |> Enum.sum_by(fn [a, b] -> distance(a, b) end)

  defp up({x, y, z}, metres), do: {x, y + metres, z}
  defp node(chase, node), do: Enum.find(chase.residues, &(&1.node == node)).at
  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
