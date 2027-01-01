defmodule BezgelorWorld.Challenges.DanceMachineTest do
  @moduledoc """
  GitHub #1582: the dance machine in the Lair of the Black Hoods (Thayd) put the player on its pad and nothing came.
  `BezgelorWorld.Scripts.DanceMachine` runs "Dan's Dancer Evolution!" (challenge 1005): the four arrow buttons, the
  arrows on the screen, a count for each one pressed in time.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Scripts.DanceMachine

  @moduletag timeout: 180_000

  @dance 1005
  @pad {4273.333, -800.366, -1919.892}
  @machine_at {4275.672, -798.068, -1925.274}
  # The buttons of ActionBarShortcutSet 478, in their order.
  @buttons [:left, :down, :up, :right]

  describe "the client's rows" do
    test "the bar of the dance shows the four buttons in the order of the arrows on the screen" do
      assert Enum.map(0..3, &Store.action_bar_shortcut(478, &1)) ==
               Enum.map(@buttons, &{6, DanceMachine.lanes()[&1].button})

      effects = Store.get_spell4_effects(DanceMachine.bar())
      assert Enum.any?(effects, &(Map.get(&1, :dataBits00) == 478))

      across = Enum.map(@buttons, fn lane -> elem(DanceMachine.lanes()[lane].top, 2) end)
      assert across == Enum.sort(across)
    end

    test "the medals can be danced for in the time of the run" do
      assert Challenge.info(@dance).tiers == [20, 25, 30]
      assert DanceMachine.arrows() > 30

      %{first: first, beat: beat, rise: rise} = DanceMachine.times()
      last = first + (DanceMachine.arrows() - 1) * beat + rise + DanceMachine.window().late
      assert last < Challenge.duration_ms(@dance)
    end
  end

  describe "a press" do
    @coming %{1 => {:left, 10_000}, 2 => {:up, 10_750}, 3 => {:up, 11_500}}

    test "hits the arrow of its lane that is at its top, a little early or late" do
      assert DanceMachine.judge(@coming, :left, 10_000) == {:hit, 1}
      assert DanceMachine.judge(@coming, :left, 10_500) == {:hit, 1}
      assert DanceMachine.judge(@coming, :up, 10_400) == {:hit, 2}
      # Two of a lane are due: the nearer one.
      assert DanceMachine.judge(@coming, :up, 11_200) == {:hit, 3}
    end

    test "of another lane loses the arrow that is due" do
      assert DanceMachine.judge(@coming, :right, 10_050) == {:missed, 1}
      assert DanceMachine.judge(@coming, :right, 10_700) == {:missed, 2}
    end

    test "with no arrow due does nothing" do
      assert DanceMachine.judge(@coming, :left, 9_600) == :nothing
      assert DanceMachine.judge(@coming, :up, 12_100) == :nothing
      assert DanceMachine.judge(%{}, :up, 0) == :nothing
    end
  end

  describe "the machine" do
    setup do
      spells = Enum.map(@buttons, &DanceMachine.lanes()[&1].button)

      zone =
        start_zone(
          world_id: 51,
          instance_id: 880_000 + System.unique_integer([:positive]),
          load_timeout: 60_000,
          scripts: [
            {:creature, [DanceMachine.machine()], DanceMachine, nil},
            {:spell, spells, DanceMachine.Buttons, nil}
          ]
        )

      id = 78_000 + System.unique_integer([:positive])
      guid = enter(zone, connection(), id: id, position: @pad, health: 100_000)
      :ok = activity(zone, {:challenge, guid, :unlock, @dance, 1})

      assert [%{entity: %{guid: machine}}] =
               creatures_of(zone, DanceMachine.machine(), @machine_at, 1.0)

      {:ok, zone: zone, guid: guid, machine: machine}
    end

    defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

    defp count(zone, guid) do
      with %{count: count} <- challenges(zone, guid).active[@dance], do: count
    end

    defp coming(zone, guid) do
      get_in(script_state(zone, "DanceMachine"), [:dances, guid, :coming]) || %{}
    end

    defp now, do: System.monotonic_time(:millisecond)

    defp press(zone, guid, lane) do
      index = Enum.find_index(@buttons, &(&1 == lane))

      # (the vehicle's slot: the bar stands in the action bar's place)
      Instance.bar_button(zone, guid, %{
        set: 0,
        index: index,
        target: 0,
        position: nil,
        client_cast_id: System.unique_integer([:positive])
      })
    end

    # The arrow that reaches its top next: waits until it is there.
    defp next_arrow(zone, guid) do
      {n, {lane, at}} =
        eventually(
          fn -> zone |> coming(guid) |> Enum.min_by(fn {_, {_, at}} -> at end, fn -> nil end) end,
          10_000
        )

      Process.sleep(max(at - now(), 0))
      {n, lane}
    end

    defp start_dance(zone, guid, machine) do
      Instance.activate_unit(zone, guid, machine)
      assert eventually(fn -> count(zone, guid) == 0 end, 5_000), "the challenge did not start"
    end

    defp dance(zone, guid) do
      due = for {_, {lane, at}} <- coming(zone, guid), at <= now(), do: lane
      if due != [], do: press(zone, guid, hd(due))

      if count(zone, guid) != nil do
        Process.sleep(20)
        dance(zone, guid)
      end
    end

    test "every arrow pressed in time counts, to gold", %{
      zone: zone,
      guid: guid,
      machine: machine
    } do
      start_dance(zone, guid, machine)
      assert challenges(zone, guid).active[@dance].duration == 33_000

      dance(zone, guid)

      assert %{best_tier: 3, completion_count: 1} = challenges(zone, guid).records[@dance]
      assert eventually(fn -> script_state(zone, "DanceMachine").dances == %{} end, 3_000)
      assert script_errors(zone) == []
    end

    test "an arrow rises to the arrow on the screen, turned as that one is", %{
      zone: zone,
      guid: guid,
      machine: machine
    } do
      start_dance(zone, guid, machine)
      {_, lane} = next_arrow(zone, guid)
      %{arrow: arrow, top: {_, y, _} = top, rotation: rotation} = DanceMachine.lanes()[lane]

      risen =
        for %{entity: e} <- creatures_of(zone, arrow, top, 12.0),
            elem(e.rotation, 2) == elem(rotation, 2),
            do: e

      assert [_ | _] = risen
      assert Enum.any?(risen, &(&1.rotation == rotation and abs(elem(&1.position, 1) - y) < 0.2))

      # The captured arrows mark the tops of the lanes.
      for {_, %{top: {tx, _, tz}}} <- DanceMachine.lanes() do
        on_screen = for %{entity: e} <- creatures_of(zone, 47_948, top, 12.0), do: e.position

        assert Enum.any?(on_screen, fn {ax, _, az} ->
                 abs(ax - tx) < 0.01 and abs(az - tz) < 0.01
               end)
      end
    end

    test "standing on the pad counts nothing, and the wrong button loses the arrow", %{
      zone: zone,
      guid: guid,
      machine: machine
    } do
      start_dance(zone, guid, machine)
      {n, lane} = next_arrow(zone, guid)
      assert count(zone, guid) == 0

      press(zone, guid, Enum.find(@buttons, &(&1 != lane)))
      assert eventually(fn -> not Map.has_key?(coming(zone, guid), n) end, 300)
      assert count(zone, guid) == 0

      {_, lane} = next_arrow(zone, guid)
      press(zone, guid, lane)
      assert eventually(fn -> count(zone, guid) == 1 end, 1_000)
    end

    test "given up, the dance stops and its arrows go", %{
      zone: zone,
      guid: guid,
      machine: machine
    } do
      start_dance(zone, guid, machine)
      next_arrow(zone, guid)
      :ok = activity(zone, {:challenge, guid, :abandon, @dance, 1})

      assert eventually(fn -> script_state(zone, "DanceMachine").dances == %{} end, 3_000)

      for {_, %{arrow: arrow, top: top}} <- DanceMachine.lanes(), arrow != 47_948 do
        assert creatures_of(zone, arrow, top, 12.0) == []
      end
    end

    test "a run begun from the log gets its dance at the machine", %{
      zone: zone,
      guid: guid,
      machine: machine
    } do
      :ok = activity(zone, {:challenge, guid, :activate, @dance, 1})
      assert count(zone, guid) == 0
      assert coming(zone, guid) == %{}

      Instance.activate_unit(zone, guid, machine)
      assert {_, lane} = next_arrow(zone, guid)
      press(zone, guid, lane)
      assert eventually(fn -> count(zone, guid) == 1 end, 1_000)
    end
  end
end
