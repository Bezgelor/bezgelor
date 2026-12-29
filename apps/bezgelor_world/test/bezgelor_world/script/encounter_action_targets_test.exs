defmodule BezgelorWorld.Script.EncounterActionTargetsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.EncounterActionTargetsTest do
  @moduledoc """
  An encounter's own actions name their targets the way its abilities do (`"target": "random_player"` on a
  `cast` or a `fixate` in a phase's `on_enter` or an ability's `actions`): the runner picks the player when the
  action runs. Found over the wire (`test/e2e/boss_abilities_20_25_session_test.exs`): at 40% Slavemaster Drokk
  (Ruins of Kel Voreth) enters his Reorient phase with a cast of 63237 at a random player and a fixate of the
  chasers, and his Reorient ability casts 63237 again; the three failed with a CaseClauseError on
  `:random_player`, so nobody was ever targeted. On normal his stage is now the map script's (he leaves for his gate
  and the constructs come out one by one), so the veteran one (63 %) carries the test.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.EncounterActionTargetsTest.Spawner

  # (veteran: his chase at 63 % keeps the phase's cast and fixate, and Reorient)
  @drokk 32_539
  @chasers [35_424, 56_496]
  @sturdy 100_000_000

  defp spec do
    [{Encounter, spec}] = Registry.lookup(:creature, @drokk)

    abilities =
      spec.abilities
      |> Enum.filter(&(&1.name == "Reorient"))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: 150, every_ms: 60_000, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: false, stationary: true}
  end

  test "Drokk at 63% (veteran): 63237 and the chasers' fixate go to a player, and so does Reorient's cast" do
    zone =
      start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [@drokk], Encounter, spec()}])

    player = enter(zone, connection(), position: {4.0, 0.0, 0.0})
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, {0.0, 0.0, 0.0}, 25}})

    guid =
      eventually(
        fn ->
          with [c | _] <- creatures_of(zone, @drokk, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid
        end,
        3_000
      )

    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    c = Instance.get_creature(zone, guid)
    {:ok, _, _} = damage(zone, guid, player, c.entity.health - trunc(c.entity.max_health * 0.55))

    # The phase's own cast and fixate, then Reorient (its timer starts with the phase).
    assert_action(zone, {:cast, :self, 63_237, ^player})
    assert_action(zone, {:fixate, {:spawned, :chasers}, ^player, 15_000})

    assert eventually(
             fn -> length(for(id <- @chasers, c <- creatures_of(zone, id, {600.0, -882.0, 930.0}, 200.0), do: c)) == 3 end,
             3_000
           ),
           "the chasers"

    assert eventually(
             fn ->
               Enum.count(actions(zone), &match?({_, {:cast, :self, 63_237, ^player}}, &1)) >= 2
             end,
             3_000
           ),
           "Reorient's cast of 63237"

    assert script_errors(zone) == []
  end
end
