defmodule BezgelorWorld.Script.SkashGazeTest.Layer do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_add_to_map(_ctx), do: [{:auto_attack, :self, false}, {:set_flags, :self, %{stationary: true}}]

  @impl true
  def on_signal(:lay, {egg, at}, _ctx), do: [{:spawn, egg, at, tag: :eggs, level: 50}]
end

defmodule BezgelorWorld.Script.SkashGazeTest.Nest do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature, at}, _ctx), do: [{:spawn, creature, at, tag: :boss, level: 50, faction: 978}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.SkashGazeTest do
  @moduledoc """
  A Gaze of the Moldwood comes out of an egg that is gone with it, not from Moldwood Overlord Skash himself: who fights
  only Gazes still takes part in his fight (`fight_of:`), for the item he gives.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.SkashGazeTest.{Layer, Nest}
  alias BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden.MoldwoodGrowth
  alias BezgelorWorld.Zone.CreatureCombat

  @skash 28_728
  @egg 70_950
  @gaze 40_404
  @home {12.0, 0.0, 0.0}
  @at {30.0, 0.0, 0.0}

  test "a Gaze is part of Skash's fight" do
    zone = start_zone(scripts: [{:map, :all, Nest, nil}, {:creature, [@skash], Layer, nil}, {:creature, [@egg], MoldwoodGrowth, nil}])

    [one, two] =
      for id <- [7_801, 7_802] do
        guid = enter(zone, connection(), id: id, position: {10.0, 0.0, 0.0})
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})
        guid
      end

    Instance.scripts(zone, {:signal_maps, :spawn, {@skash, @home}})
    assert eventually(fn -> creatures_of(zone, @skash, @home, 5.0) != [] end, 3_000)
    [%{entity: %{guid: skash}}] = creatures_of(zone, @skash, @home, 5.0)
    {:ok, :damaged, _} = damage(zone, skash, one, 1)
    trigger(zone, "Layer", :on_signal, [:lay, {@egg, @at}])
    assert eventually(fn -> creatures_of(zone, @egg, @at, 5.0) != [] end, 3_000)
    trigger(zone, "MoldwoodGrowth", :on_timer, [:hatch, nil])
    assert eventually(fn -> creatures_of(zone, @gaze, @at, 40.0) != [] end, 3_000)

    part? = fn -> CreatureCombat.shared_fight?(Instance.get_creature(zone, skash), two) end
    refute part?.()
    [%{entity: %{guid: gaze}}] = creatures_of(zone, @gaze, @at, 40.0)
    {:ok, _, _} = damage(zone, gaze, two, 1)
    assert part?.()
    assert script_errors(zone) == []
  end
end
