defmodule BezgelorWorld.Script.GuardianPyralosTest do
  @moduledoc """
  Guardian Pyralos on the tower of Kel Ulgar (Creature2 59543, "The Guardian's Pattern" 9478; GitHub #1545): his Heat Wave
  burns everyone round the pit until a player opens the valve of an extinguisher, and his mines go off under who steps on
  them (`BezgelorWorld.Scripts.GuardianPyralos`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.GuardianPyralos
  alias BezgelorWorld.Scripts.GuardianPyralos.{Extinguisher, LavaMine}

  @pyralos 59_543
  @extinguisher 59_569
  @heat_wave 59_567
  @mine 59_549

  @blaze 69_813
  @spew 69_832
  @summon 69_842
  @open_valve 69_853

  # As captured: he in his pit, one of the six extinguishers 19.6 m from him.
  @pit {3420.512, -561.122, -4242.24}
  @valve {3440.101, -555.536, -4242.232}
  # A player at that extinguisher, inside the circle of 20 m.
  @at_valve {3439.6, -555.536, -4242.232}
  @sturdy 100_000_000

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:place, {creature_id, at, opts}, _ctx),
      do: [{:spawn, creature_id, at, [keep_height: true] ++ opts}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # His encounter with one spell of it alone, due at once, and without his swings.
  defp only(spell4_id) do
    spec = GuardianPyralos.encounter()
    ability = Enum.find(spec.abilities, &(&1.spell4_id == spell4_id))
    %{spec | auto_attack: false, abilities: [%{ability | index: 0, first_ms: 300, jitter_ms: 0}]}
  end

  defp tower(spell4_id) do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Spawner, nil},
          {:creature, [@pyralos], GuardianPyralos, only(spell4_id)},
          {:creature, [@extinguisher], Extinguisher, nil},
          {:creature, [@mine], LavaMine, nil}
        ]
      )

    player = enter(zone, connection(), position: @at_valve, character: [level: 50], luck: false)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})

    boss = place(zone, @pyralos, @pit, level: 50, faction: 872)
    valve = place(zone, @extinguisher, @valve, entity_type: 32, faction: 219)
    {zone, player, boss, valve}
  end

  defp place(zone, creature_id, at, opts) do
    Instance.scripts(zone, {:signal_maps, :place, {creature_id, at, opts}})

    eventually(
      fn -> with [c | _] <- creatures_of(zone, creature_id, at, 3.0), do: c.entity.guid end,
      5_000
    ) || flunk("creature #{creature_id} is not there")
  end

  defp pull(zone, boss, player), do: {:ok, :damaged, _} = damage(zone, boss, player, 1)

  defp heat_waves(zone), do: creatures_of(zone, @heat_wave, GuardianPyralos.middle(), 5.0)
  defp mines(zone), do: creatures_of(zone, @mine, @valve, 60.0)
  defp health(zone, guid), do: (fn {:ok, e} -> e.health end).(Instance.get_entity(zone, guid))

  # The use of the extinguisher: the client's interaction opens, and it answers that the player did it.
  defp open_valve(zone, player, valve) do
    Instance.activate_unit(zone, player, valve)
    start = await_spell_start(@open_valve)
    {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(start))
    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
  end

  test "his fight, the extinguishers and the mines are bound to their creatures" do
    assert [{GuardianPyralos, spec}] = Registry.lookup(:creature, @pyralos)
    assert Enum.map(spec.abilities, & &1.spell4_id) == [@blaze, @spew, @summon]
    assert [{Extinguisher, _}] = Registry.lookup(:creature, @extinguisher)
    assert [{LavaMine, _}] = Registry.lookup(:creature, @mine)
  end

  test "the Heat Wave burns who stands in it, and an extinguisher puts it out" do
    {zone, player, boss, valve} = tower(@summon)
    pull(zone, boss, player)

    assert eventually(fn -> match?([_], heat_waves(zone)) end, 5_000), "no Heat Wave"

    assert eventually(
             fn -> health(zone, player) < @sturdy end,
             GuardianPyralos.warning_ms() + 3_000
           ),
           "the Heat Wave does not burn"

    # a second one is not summoned while it burns
    trigger(zone, "Guardian Pyralos", :on_timer, [{:ability, 0}, nil])
    assert [_] = heat_waves(zone)

    open_valve(zone, player, valve)
    assert eventually(fn -> heat_waves(zone) == [] end, 5_000), "the fire is not out"

    left = health(zone, player)
    Process.sleep(1_000)
    assert health(zone, player) >= left
    assert script_errors(zone) == []
  end

  test "a valve opened before the fire starts keeps it from starting" do
    {zone, player, boss, valve} = tower(@summon)
    pull(zone, boss, player)
    assert eventually(fn -> match?([_], heat_waves(zone)) end, 5_000)

    open_valve(zone, player, valve)
    assert eventually(fn -> heat_waves(zone) == [] end, GuardianPyralos.warning_ms() - 500)
    Process.sleep(GuardianPyralos.warning_ms())
    assert health(zone, player) >= @sturdy
    assert script_errors(zone) == []
  end

  test "the fire goes when the fight is lost" do
    {zone, player, boss, _valve} = tower(@summon)
    pull(zone, boss, player)
    assert eventually(fn -> match?([_], heat_waves(zone)) end, 5_000)

    Instance.remove_entity(zone, player)
    assert eventually(fn -> heat_waves(zone) == [] end, 10_000)
    assert script_errors(zone) == []
  end

  test "a mine lands where a player stood, goes off under them and is gone" do
    {zone, player, boss, _valve} = tower(@spew)
    pull(zone, boss, player)

    assert eventually(fn -> mines(zone) != [] end, 5_000), "no mine"
    assert health(zone, player) == @sturdy

    assert eventually(fn -> health(zone, player) < @sturdy end, LavaMine.arm_ms() + 3_000),
           "the mine does not go off"

    assert script_errors(zone) == []
  end

  test "a mine nobody steps on lies there, and a use disarms it" do
    {zone, player, boss, _valve} = tower(@spew)
    pull(zone, boss, player)
    Instance.scripts(zone, {:signal_maps, :place, {@mine, {3440.1, -555.536, -4262.2}, []}})

    far = fn -> creatures_of(zone, @mine, {3440.1, -555.536, -4262.2}, 1.0) end
    assert eventually(fn -> match?([_], far.()) end, 3_000)
    Process.sleep(LavaMine.arm_ms() + 1_000)
    assert [%{entity: %{guid: mine}}] = far.()

    %{id: id} = Enum.find(script_list(zone), &(&1.name == "LavaMine" and &1.owner == mine))
    unit = %{guid: mine, creature_id: @mine}
    Instance.scripts(zone, {:trigger, id, :on_activate, [%{guid: player}, unit, :activate]})
    assert eventually(fn -> far.() == [] end, 2_000)
  end
end
