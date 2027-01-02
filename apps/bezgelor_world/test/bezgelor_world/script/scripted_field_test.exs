defmodule BezgelorWorld.Script.ScriptedFieldTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {id, at}, _ctx), do: [{:spawn, id, at, tag: :boss}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ScriptedFieldTest.Layer do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:lay, spell, _ctx), do: [{:cast, :self, spell, :self}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ScriptedFieldTest do
  @moduledoc """
  GitHub #2304 in scripted fights: the field that an encounter's cast lays hurts who stands in it (`Spell.GroundField`,
  `test/spell/creature_field_test.exs` for an unscripted creature's), in the raids too.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [move: 3]

  alias BezgelorWorld.Script.ScriptedFieldTest.{Layer, Spawner}

  # A level 3 Yeti (Famished Boreal Snowstalker), as in the runtime tests.
  @yeti 11_441
  # Contamination Cloud: 5 m round its creature, 5 s, a tick every 0.5 s.
  @cloud 57_396
  @genetic_archives 1462
  @away {60.0, 0.0, 60.0}

  defp fight(opts) do
    zone = start_zone([scripts: [{:map, :all, Spawner, nil}, {:creature, [@yeti], Layer, nil}]] ++ opts)
    inside = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: 10_000_000, luck: false)
    outside = enter(zone, connection(), id: 7_702, position: @away, health: 10_000_000, luck: false)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@yeti, {2.0, 0.0, 0.0}}])
    [%{entity: %{guid: guid}} | _] = eventually(fn -> creatures_of(zone, @yeti, {2.0, 0.0, 0.0}) end, 2_000)
    script = eventually(fn -> Enum.find(script_list(zone), &(&1.name == "Layer" and &1.owner == guid)) end, 1_000)
    Instance.scripts(zone, {:trigger, script.id, :on_signal, [:lay, @cloud]})
    eventually(fn -> ticks?(zone, inside) end, 3_000)
    {zone, inside, outside}
  end

  defp ticks?({world_id, instance}, player) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance)))
    Enum.any?(Map.get(state.player_info[player], :auras) || %{}, fn {_, a} -> match?(%{spell4_id: @cloud, periodic: %{}}, a) end)
  end

  test "who steps out of an encounter's field takes nothing more, and who walks in takes its ticks" do
    {zone, inside, outside} = fight([])
    refute ticks?(zone, outside)
    move(zone, inside, @away)
    eventually(fn -> not ticks?(zone, inside) end, 1_000)
    move(zone, outside, {0.0, 0.0, 0.0})
    eventually(fn -> ticks?(zone, outside) end, 1_000)
  end

  test "so it is in a raid" do
    {zone, inside, outside} = fight(world_id: @genetic_archives)
    refute ticks?(zone, outside)
    move(zone, inside, @away)
    eventually(fn -> not ticks?(zone, inside) end, 1_000)
    move(zone, outside, {0.0, 0.0, 0.0})
    eventually(fn -> ticks?(zone, outside) end, 1_000)
  end
end
