defmodule BezgelorWorld.Quest.AvrasLairRoomsTest do
  @moduledoc """
  The side rooms of Avra's Lair (Whitevale; GitHub #3576): the interrogation and the jabbit test go on as in a recording
  of the live game while a player is near their
  room, and rest when nobody is (`BezgelorWorld.Scripts.AvrasLairRooms`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take minutes to load on a loaded machine.
  @moduletag timeout: 300_000

  alias BezgelorWorld.Scripts.AvrasLairRooms

  @script "AvrasLairRooms"
  @entrance {4566.53, -1069.05, -1184.17}
  @controller {4444.2, -1063.39, -1269.61}
  @avras_hall {4404.0, -1066.73, -1183.6}
  @middle_hall {4450.0, -1066.7, -1184.0}
  @interrogation {4451.0, -1063.3, -1133.0}
  @weapons {4451.0, -1063.3, -1234.0}

  test "every line of the two rooms is a text of the client's, said without its token" do
    lines =
      for room <- [:interrogation, :weapons],
          {_ms, beat} <- AvrasLairRooms.beats(room),
          elem_line?(beat),
          do: elem(beat, 2)

    assert length(lines) == 24

    for text <- lines do
      line = BezgelorWorld.Scripts.AvrasLair.line(text)
      assert line != ""
      refute line =~ "$("
    end
  end

  test "the beats of a round come in order and end with the next round" do
    for room <- [:interrogation, :weapons] do
      times = for {ms, _} <- AvrasLairRooms.beats(room), do: ms
      assert times == Enum.sort(times) and hd(times) == 0
      assert {_, :again} = List.last(AvrasLairRooms.beats(room))
    end
  end

  describe "in the zone" do
    setup do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 849_000 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [
            {:map, :all, AvrasLairRooms, nil},
            {:creature, [22_016], AvrasLairRooms.Interrogation, nil},
            {:creature, [21_994], AvrasLairRooms.Weapons, nil}
          ]
        )

      {:ok, zone: zone}
    end

    test "a room begins as a player comes to it, and only that room", ctx do
      zone_pid = pid(ctx.zone)

      # At the entrance and in Avra's hall nothing begins: looked at once a third player has started a room.
      for {id, at} <- [{73_001, @entrance}, {73_002, @avras_hall}] do
        guid = enter(ctx.zone, connection(), id: id, position: at, character: [level: 24])
        Instance.zone_entered(ctx.zone, guid, 1117)
      end

      guid =
        enter(ctx.zone, connection(), id: 73_003, position: @middle_hall, character: [level: 24])

      Instance.player_moved(ctx.zone, guid, @interrogation, nil)

      assert_action(ctx.zone, {:say, {:creature_id, 22_044}, _}, 15_000)
      assert rooms(ctx.zone) == [:interrogation]

      Instance.player_moved(ctx.zone, guid, @weapons, nil)
      assert_action(ctx.zone, {:say, {:creature_id, 21_994}, _}, 15_000)
      assert :weapons in rooms(ctx.zone)
      assert pid(ctx.zone) == zone_pid
      assert script_errors(ctx.zone) == []
    end

    test "every beat plays: the shock, the blast where the jabbit ends, and the round after",
         ctx do
      conn = connection()
      guid = enter(ctx.zone, conn, id: 73_004, position: @interrogation, character: [level: 24])
      [captive] = creatures_of(ctx.zone, 22_044, @interrogation, 30.0)
      [shocker] = creatures_of(ctx.zone, 35_568, @interrogation, 30.0)

      for unit <- [captive, shocker],
          do: BezgelorWorld.CreatureViewers.add(unit.entity.guid, conn)

      hold_timers(ctx.zone, script(ctx.zone, @script).id, 0)

      for {{_ms, beat}, index} <- Enum.with_index(AvrasLairRooms.beats(:interrogation)) do
        play(ctx.zone, :interrogation, index)

        if beat == :shock and index == 2 do
          await_spell_start(AvrasLairRooms.shock(), 3_000)
          # What throws the captive up.
          await_spell_start(54_038, 3_000)
        end
      end

      Instance.player_moved(ctx.zone, guid, @weapons, nil)

      for {{_ms, beat}, index} <- Enum.with_index(AvrasLairRooms.beats(:weapons)) do
        play(ctx.zone, :weapons, index)

        case beat do
          :deploy ->
            assert [jabbit] = jabbits(ctx.zone)
            BezgelorWorld.CreatureViewers.add(jabbit.entity.guid, conn)

          {:run, :to_controller} ->
            assert eventually(fn -> at_controller?(ctx.zone) end, 8_000),
                   "the jabbit did not reach the controller"

          :blast ->
            await_spell_start(AvrasLairRooms.blast(), 3_000)
            # (the client draws no blast of a unit that is gone)
            assert [_] = jabbits(ctx.zone)

          :gone ->
            assert jabbits(ctx.zone) == []

          _ ->
            :ok
        end
      end

      assert script_errors(ctx.zone) == []

      # The next round follows: the last thing the last beat does (the room's own start logs the same).
      assert {_, {:timer, {:weapons, 0}, 0}} = List.last(actions(ctx.zone))
    end

    test "the assistant walks on after she has come to an end of her path", ctx do
      enter(ctx.zone, connection(), id: 73_005, position: @interrogation, character: [level: 24])
      assert_action(ctx.zone, {:patrol, {:creature_id, 22_017}, _, _}, 15_000)

      # (4.8 s from end to end and 5 s at each)
      xs =
        for _ <- 1..32 do
          Process.sleep(500)

          [%{entity: %{position: {x, _, _}}}] =
            creatures_of(ctx.zone, 22_017, @interrogation, 40.0)

          x
        end

      assert Enum.min(xs) < 4_448.0 and Enum.max(xs) > 4_459.0, inspect(xs)
    end

    test "a room rests when the player has gone to Avra, and begins again for the next", ctx do
      guid =
        enter(ctx.zone, connection(), id: 73_006, position: @middle_hall, character: [level: 24])

      Instance.player_moved(ctx.zone, guid, @interrogation, nil)
      assert eventually(fn -> rooms(ctx.zone) == [:interrogation] end, 15_000)

      Instance.player_moved(ctx.zone, guid, @avras_hall, nil)
      play(ctx.zone, :interrogation, 1)
      assert rooms(ctx.zone) == []

      # (who is in range is looked at with the zone's ticks: a player takes longer for the way than this one)
      Process.sleep(2_000)
      Instance.player_moved(ctx.zone, guid, @interrogation, nil)
      assert eventually(fn -> rooms(ctx.zone) == [:interrogation] end, 15_000)
    end

    test "the guards of the archive and the cage stand in the lair", ctx do
      at = {4530.0, -1069.0, -1184.0}

      guards =
        creatures_of(ctx.zone, 22_007, at, 60.0) ++ creatures_of(ctx.zone, 22_014, at, 60.0)

      assert length(for g <- guards, elem(g.entity.position, 0) > 4480, do: g) == 16
      assert [_] = creatures_of(ctx.zone, 22_264, {4526.5, -1069.0, -1168.5}, 3.0)
    end

    test "the captives and the scanner bots of the first hall go along the client's paths", ctx do
      hall = {4527.0, -1066.0, -1185.0}

      units =
        for id <- [22_078, 22_104, 22_106, 22_107, 22_108, 22_261, 22_262, 22_032],
            unit <- creatures_of(ctx.zone, id, hall, 45.0),
            do: unit

      assert length(units) == 9

      enter(ctx.zone, connection(), id: 73_008, position: hall, character: [level: 24])
      guids = MapSet.new(units, & &1.entity.guid)

      where = fn ->
        for id <- Enum.uniq(Enum.map(units, & &1.entity.creature_id)),
            unit <- creatures_of(ctx.zone, id, hall, 45.0),
            unit.entity.guid in guids,
            into: %{},
            do: {unit.entity.guid, unit.entity.position}
      end

      before = where.()

      assert eventually(
               fn -> Enum.all?(where.(), fn {guid, at} -> at != before[guid] end) end,
               10_000
             )
    end
  end

  test "the scripts are bound to Whitevale's map and to the rooms' people" do
    alias BezgelorWorld.Script.Registry
    assert Enum.any?(Registry.lookup(:map, 51), &(inspect(&1) =~ "AvrasLairRooms"))

    assert Enum.any?(
             Registry.lookup(:creature, 22_016),
             &(inspect(&1) =~ "AvrasLairRooms.Interrogation")
           )

    assert Enum.any?(
             Registry.lookup(:creature, 21_994),
             &(inspect(&1) =~ "AvrasLairRooms.Weapons")
           )
  end

  defp play(zone, room, index), do: trigger(zone, @script, :on_timer, [{room, index}, nil])
  defp rooms(zone), do: zone |> script_state(@script) |> Enum.sort()
  defp pid({w, i}), do: GenServer.whereis(Instance.via_tuple(w, i))
  defp jabbits(zone), do: creatures_of(zone, 21_992, {4450.0, -1063.0, -1255.0}, 60.0)

  defp at_controller?(zone) do
    {x, _, z} = @controller

    case jabbits(zone) do
      [%{entity: %{position: {jx, _, jz}}}] -> abs(jx - x) + abs(jz - z) < 5.0
      _ -> false
    end
  end

  defp elem_line?(beat), do: is_tuple(beat) and elem(beat, 0) == :line
end
