defmodule BezgelorWorld.Zone.ScriptSweepTest.Swept do
  @moduledoc false
  # A unit drawn 4 m above its origin, touched on the way through.
  use BezgelorWorld.Script, creature: [1], range: 2.0, range_height: 4.0, sweep: true

  def on_enter_range(player, _ctx), do: note(:enter, player.guid)
  def on_exit_range(player, _ctx), do: note(:exit, player.guid)

  defp note(hook, guid) do
    Process.put(:hook_log, Process.get(:hook_log, []) ++ [{hook, guid}])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptSweepTest.Ticked do
  @moduledoc false
  # The same unit, looked at only by the creature tick.
  use BezgelorWorld.Script, creature: [1], range: 2.0, range_height: 4.0

  def on_enter_range(player, _ctx), do: note(:enter, player.guid)
  def on_exit_range(player, _ctx), do: note(:exit, player.guid)

  defp note(hook, guid) do
    Process.put(:hook_log, Process.get(:hook_log, []) ++ [{hook, guid}])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptSweepTest.Gated do
  @moduledoc false
  # A unit that is only there for the players who run challenge 494.
  use BezgelorWorld.Script, creature: [1], range: 2.0, sweep: true, challenges: [494]

  def on_enter_range(player, _ctx), do: note(:enter, player.guid)
  def on_exit_range(player, _ctx), do: note(:exit, player.guid)

  defp note(hook, guid) do
    Process.put(:hook_log, Process.get(:hook_log, []) ++ [{hook, guid}])
    :ok
  end
end

defmodule BezgelorWorld.Zone.ScriptSweepTest do
  @moduledoc """
  A creature script's `range_height:` (the range's centre above the unit) and `sweep: true` (a player who
  passes through the range between two position updates enters it): `ScriptHooks.player_moved/5` and the
  creature tick (`ScriptHooks.creatures_ticked/4`). The Whirlwind's crystals use both
  (`BezgelorWorld.Scripts.Housing.AirInfusedCrystal`). `challenges:` keeps both to the players who run one
  of these challenges (`BezgelorWorld.Scripts.ChallengePassThrough`).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Zone.{Creatures, ScriptHooks, Scripts}
  alias BezgelorWorld.Zone.ScriptSweepTest.{Gated, Swept, Ticked}

  @unit 100
  @player 7

  setup do
    Process.put(:hook_log, [])
    :ok
  end

  defp state(module, at) do
    origin = {0.0, 0.0, 0.0}

    creature = %{
      entity: %Entity{
        guid: @unit,
        type: :creature,
        creature_id: 1,
        name: "Unit",
        position: origin,
        health: 100,
        max_health: 100,
        level: 5
      },
      ai: %AI{state: :idle, spawn_position: origin, wander_enabled: false},
      spawn_position: origin
    }

    player = %Entity{
      guid: @player,
      type: :player,
      name: "P",
      position: at,
      health: 300,
      max_health: 300,
      level: 5
    }

    %{
      zone_id: 1,
      instance_id: 1,
      zone_creatures: %Creatures{world_id: 1, creatures: %{@unit => creature}},
      player_info: %{
        @player => %{character: %{id: 1, name: "P", race: 1, class: 1, faction_id: 167}}
      },
      entities: %{@player => player},
      scripts:
        Scripts.add(Scripts.new(), {:creature, @unit, module}, :creature, module, nil, @unit)
    }
  end

  defp effect(state, _action), do: state

  # The player moves from `from` to `to`: the zone's position, then the movement hook.
  defp move(state, from, to) do
    state = put_in(state.entities[@player].position, to)
    ScriptHooks.player_moved(state, @player, from, to, &effect/2)
  end

  defp tick(state),
    do: ScriptHooks.creatures_ticked(state, 250, System.monotonic_time(:millisecond), &effect/2)

  defp log, do: Process.get(:hook_log)

  test "a player who passes through the raised range between two updates enters it, and leaves at the next tick" do
    state = state(Swept, {-5.0, 4.0, 0.0})

    state = move(state, {-5.0, 4.0, 0.0}, {5.0, 4.0, 0.0})
    assert log() == [{:enter, @player}]

    # Still in it until the tick looks: the movement on does not enter it again.
    state = move(state, {5.0, 4.0, 0.0}, {6.0, 4.0, 0.0})
    assert log() == [{:enter, @player}]

    _ = tick(state)
    assert log() == [{:enter, @player}, {:exit, @player}]
  end

  test "a movement through the unit's own position, under the raised centre, does not enter it" do
    state = state(Swept, {-5.0, 0.0, 0.0})
    _ = move(state, {-5.0, 0.0, 0.0}, {5.0, 0.0, 0.0})
    assert log() == []
  end

  test "a relocation counts only where it ends" do
    state = state(Swept, {-50.0, 4.0, 0.0})
    _ = move(state, {-50.0, 4.0, 0.0}, {50.0, 4.0, 0.0})
    assert log() == []
  end

  test "a dead player does not enter it" do
    state = state(Swept, {-5.0, 4.0, 0.0})
    state = put_in(state.entities[@player].health, 0)
    _ = move(state, {-5.0, 4.0, 0.0}, {5.0, 4.0, 0.0})
    assert log() == []
  end

  test "without sweep, the movement through it does not enter it; the tick looks at the raised centre" do
    state = state(Ticked, {-5.0, 4.0, 0.0})
    state = move(state, {-5.0, 4.0, 0.0}, {5.0, 4.0, 0.0})
    assert log() == []

    # At the unit's own position, 4 m under the centre: out of the 2 m range.
    state = move(state, {5.0, 4.0, 0.0}, {0.0, 0.0, 0.0})
    state = tick(state)
    assert log() == []

    # At the centre.
    state = move(state, {0.0, 0.0, 0.0}, {0.0, 4.0, 0.0})
    _ = tick(state)
    assert log() == [{:enter, @player}]
  end

  # The player runs the challenges `ids` and no other.
  defp running(state, ids) do
    active = Map.new(ids, &{&1, %{count: 0, tier: 0, deadline: 1}})
    Map.put(state, :player_challenges, %{@player => %{challenges: %{active: active}}})
  end

  test "a range kept to a challenge is nobody's who does not run it" do
    for ids <- [[], [410]] do
      state = Gated |> state({-5.0, 0.0, 0.0}) |> running(ids)
      state = move(state, {-5.0, 0.0, 0.0}, {5.0, 0.0, 0.0})
      state = move(state, {5.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      _ = tick(state)
      assert log() == []
    end
  end

  test "a player who runs it passes through, and one already inside enters as it starts and leaves as it ends" do
    state = Gated |> state({-5.0, 0.0, 0.0}) |> running([494])
    state = move(state, {-5.0, 0.0, 0.0}, {5.0, 0.0, 0.0})
    assert log() == [{:enter, @player}]
    state = tick(state)
    assert log() == [{:enter, @player}, {:exit, @player}]

    Process.put(:hook_log, [])
    state = state |> running([]) |> move({5.0, 0.0, 0.0}, {0.0, 0.0, 0.0}) |> tick()
    assert log() == []
    state = state |> running([494]) |> tick()
    assert log() == [{:enter, @player}]
    _ = state |> running([]) |> tick()
    assert log() == [{:enter, @player}, {:exit, @player}]
  end

  test "a removed instance is swept by nobody" do
    key = {:creature, @unit, Gated}
    state = Gated |> state({-5.0, 0.0, 0.0}) |> running([494])
    assert Scripts.challenge_sweep_keys(state.scripts, [494]) == [key]
    assert Scripts.sweep_keys(state.scripts) == MapSet.new()
    assert Scripts.challenge_sweep_keys(Scripts.remove(state.scripts, key), [494]) == []
  end
end
