defmodule BezgelorWorld.Script.CrimelordsNotorietyZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:hurt, amount, _ctx), do: [{:hurt, :players, amount, nil}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.CrimelordsNotorietyZoneTest do
  @moduledoc "Crimelords of Whitevale in a real zone: the client's window for the notoriety and the three gangs, as the adventure goes."
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.CrimelordsNotorietyZoneTest.Driver
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale, as: Adventure
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.{Event, Notoriety}

  @resource 42
  @show 46
  @events [109, 146, 151, 291, 292]

  setup do
    zone =
      start_zone(
        scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:map, :all, Notoriety, nil}, {:public_event, @events, Event, nil}],
        instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[109] end, 3_000), "the intro did not start: #{inspect(script_errors(zone), limit: 4)}"
    player = enter(zone, connection(), position: {4650.0, -934.0, -230.0})
    %{zone: zone, player: player}
  end

  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})
  defp score(zone), do: script_state(zone, "Notoriety").score
  defp status(zone, event), do: public_events(zone)[event][:status]

  # Finish the intro and name the Redmoon Marauders, whose first event then runs.
  defp into_the_first_round(zone) do
    signal(zone, "skip")
    assert eventually(fn -> script_state(zone, "CrimelordsOfWhitevale").step == :retaliation end, 4_000)
    signal(zone, "vote", {24, 1})
    assert eventually(fn -> public_events(zone)[291] end, 4_000)
  end

  test "who arrives sees the window; a won event raises the bar and a player's death lowers it, with the client's panel", %{zone: zone, player: guid} do
    assert_action(zone, {:lua_event, [^guid], @show, [true]})
    assert_action(zone, {:lua_event, [^guid], @resource, [0, 0, 0, 0]})
    await_packet(:server_quest_lua_event)

    into_the_first_round(zone)
    assert score(zone) == 0, "the intro gives nothing"
    signal(zone, "skip")
    assert_action(zone, {:lua_event, :players, @resource, [14, 0, 0, 0]})

    signal(zone, :hurt, 200_000_000)
    assert_action(zone, {:lua_event, :players, @resource, [11, 0, 0, 0]})
    await_packet(:server_story_panel_custom_show)
    assert script_errors(zone) == []
  end

  test "an alliance event that is won marks the gang; a lost one gives nothing", %{zone: zone} do
    trigger(zone, "Notoriety", :on_public_event_finish, [302, :failure])
    assert score(zone) == 0

    trigger(zone, "Notoriety", :on_public_event_finish, [300, :success])
    assert_action(zone, {:lua_event, :players, @resource, [14, 1, 0, 0]})
  end

  test "the Null Point left to its attackers costs some of it, until they are beaten", %{zone: zone} do
    trigger(zone, "Notoriety", :on_public_event_finish, [291, :success])
    signal(zone, "event_151")
    assert_action(zone, {:timer, :slow, 120_000})

    # the attackers' deaths are progress, not a new attack: the time runs on
    trigger(zone, "Notoriety", :on_public_event_objective, [151, 331, :active, 1])
    assert Enum.count(actions(zone), &match?({_, {:timer, :slow, 120_000}}, &1)) == 1

    trigger(zone, "Notoriety", :on_timer, [:slow, nil])
    assert_action(zone, {:lua_event, :players, @resource, [11, 0, 0, 0]})
    assert_action(zone, {:timer, :slow, 60_000})

    trigger(zone, "Notoriety", :on_public_event_finish, [151, :success])
    assert_action(zone, {:cancel_timer, :slow})
    assert status(zone, 146) != :success
    assert score(zone) == 23
  end

  test "after the adventure is over nothing moves it", %{zone: zone} do
    trigger(zone, "Notoriety", :on_public_event_finish, [291, :success])
    trigger(zone, "Notoriety", :on_public_event_finish, [146, :success])
    trigger(zone, "Notoriety", :on_unit_death, [%{type: :player}, nil])
    trigger(zone, "Notoriety", :on_public_event_finish, [292, :success])
    assert score(zone) == 14
  end
end
