defmodule BezgelorWorld.Zone.HoldoutAttackerSummonsTest do
  @moduledoc """
  A creature with a creature script puts no creatures through its own SummonCreature rows: they are left to that script
  (`BezgelorWorld.Zone.Summons`). Every attacker of a quest's holdout is given `PathHoldout.Attacker`, which only listens
  for who hits it and places nothing, so an attacker that summons keeps its creatures; so does `FightStep`, which only
  listens for the fight of a "Check on" step.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.FightStep
  alias BezgelorWorld.Scripts.PathHoldout.Attacker

  # The Shadow Master's "Summon Minions In Combat" (five rows of one minion each round its caster, for 70 s).
  @summon 2230
  @minion 4181
  @at {1000.0, 10.0, 1000.0}
  @far {1080.0, 10.0, 1000.0}

  defmodule Own do
    @moduledoc false
    use BezgelorWorld.Script, name: "OwnScript"
  end

  defmodule Caller do
    @moduledoc false
    use BezgelorWorld.Script, name: "Caller"

    # The scripts the unit is given, before it casts.
    @impl true
    def on_load(%{args: %{at: at}}),
      do: {[{:spawn, 62_742, at, tag: :caster, level: 50}, {:timer, :cast, 200}], nil}

    @impl true
    def on_timer(:cast, _data, %{args: args} = ctx) do
      [caster] = Context.spawned(ctx, :caster)

      for(module <- args.scripts, do: {:start_script, {:creature, caster, module}, module, args}) ++
        [{:cast, caster, args.spell, :self}]
    end
  end

  # The minions there are once the unit has cast, with these scripts on it. (The player who keeps the zone awake stands
  # too far off to be fought.)
  defp minions(scripts) do
    args = %{at: @at, spell: @summon, scripts: scripts, objective_id: 0, position: @at}
    zone = start_zone(scripts: [{:map, :all, Caller, args}])
    enter(zone, connection(), position: @far)
    assert_action(zone, {:cast, _, @summon, _}, 5_000)
    there = fn -> length(creatures_of(zone, @minion, @at, 40.0)) end
    # (they come at the end of the spell's own cast bar, 4 s)
    {:ok, %{cast_time: bar}} = BezgelorData.get_spell(@summon)
    Process.sleep(bar)
    eventually(fn -> there.() == 5 end, 3_000)
    assert script_errors(zone) == []
    there.()
  end

  test "a unit a script only listens to still summons" do
    assert minions([]) == 5
    assert minions([Attacker]) == 5
    assert minions([FightStep]) == 5
  end

  test "one with a script of its own leaves them to that script" do
    assert minions([Own]) == 0
    assert minions([Attacker, Own]) == 0
  end
end
