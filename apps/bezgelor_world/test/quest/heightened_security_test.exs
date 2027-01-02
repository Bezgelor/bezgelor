defmodule BezgelorWorld.Quest.HeightenedSecurityTest do
  @moduledoc """
  "Heightened Security" (6607, Dominion, Ellevar, GitHub #4983): a failed window at a Lightreach Defense Turret brings
  Dagun, who attack the player and count for the kill step (`BezgelorWorld.Scripts.HeightenedSecurity`).
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Stage do
    @moduledoc false
    use BezgelorWorld.Script

    # A turret that looks along -z, and a Dagun of the fields, out of everybody's way.
    @impl true
    def on_load(_ctx),
      do: [
        {:spawn, 30_470, {0.0, 0.0, 0.0}, %{tag: :turret}},
        {:spawn, 30_263, {0.0, 0.0, 30.0}, %{tag: :field}}
      ]
  end

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.HeightenedSecurity
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @quest 6607
  @turret 30_470
  @press 34_282
  @stalker 52_559
  @field_stalker 30_263
  @turret_shock 51_602
  @script "HeightenedSecurity"
  @origin {0.0, 0.0, 0.0}

  # CSIResponse
  @failed 0
  @passed 1
  @closed 2

  setup do
    zone =
      start_zone(
        scripts: [{:map, :all, Stage, nil}, {:creature, @turret, HeightenedSecurity, nil}]
      )

    # (the turret's shocks and its looks at the group are fired by hand)
    hold_timers(zone, script(zone, @script).id, 1)
    {:ok, zone: zone}
  end

  defp arrive(zone, opts \\ []) do
    id = System.unique_integer([:positive]) + 4_983_000
    on_exit(fn -> MemoryStore.reset(id) end)
    objectives = Keyword.get(opts, :objectives, [0, 0])

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    guid =
      enter(zone, connection(),
        id: id,
        position: Keyword.get(opts, :position, {1.0, 0.0, 0.0}),
        health: Keyword.get(opts, :health, 1_000_000),
        luck: false,
        character: [level: 8, faction_id: 166]
      )

    collect_packets(200)
    %{id: id, guid: guid}
  end

  # The window of two taps, answered as the client does: started, then the result.
  defp press(zone, guid, result) do
    [turret] = creatures_of(zone, @turret, @origin)
    Instance.activate_unit(zone, guid, turret.entity.guid, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start(@press)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, result)
  end

  # The same, heard by the turret's script alone.
  defp fail_again(zone, guid) do
    trigger(zone, @script, :on_interaction_failed, [%{guid: guid}, %{}, @press])
    Instance.info(zone)
  end

  defp living(zone, creature_id \\ @stalker),
    do: Enum.filter(creatures_of(zone, creature_id, @origin), &(&1.ai.state != :dead))

  defp after_players(zone, guid), do: Enum.filter(living(zone), &(&1.ai.target_guid == guid))
  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives

  defp kill(zone, unit, guid) do
    damage(zone, unit.entity.guid, guid, 10_000_000)

    assert eventually(
             fn -> unit.entity.guid not in Enum.map(living(zone), & &1.entity.guid) end,
             3_000
           )
  end

  defp look(zone, guid), do: trigger(zone, @script, :on_timer, [{:look, guid}, nil])

  test "a failed window brings three Dagun in front of the turret, who attack the player", %{
    zone: zone
  } do
    %{id: id, guid: guid} = arrive(zone)
    press(zone, guid, @failed)
    assert eventually(fn -> length(after_players(zone, guid)) == 3 end, 3_000)

    places = for unit <- living(zone), do: unit.spawn_position
    for {_x, _y, z} <- places, do: assert_in_delta(z, -12.0, 0.01)

    for {{x, _, _}, side} <- Enum.zip(Enum.sort(places), [-4.0, 0.0, 4.0]),
        do: assert_in_delta(x, side, 0.01)

    assert Enum.all?(living(zone), &(&1.entity.level in 6..9))
    # A failed window does not count as a turret started.
    assert objectives(id) == [0, 0]
    assert script_errors(zone) == []
  end

  test "a passed window counts and brings nobody", %{zone: zone} do
    %{id: id, guid: guid} = arrive(zone)
    press(zone, guid, @passed)
    assert eventually(fn -> hd(objectives(id)) == 1 end, 6_000), inspect(objectives(id))
    assert living(zone) == []
    assert script_errors(zone) == []
  end

  test "a closed window brings nobody and does not count", %{zone: zone} do
    %{id: id, guid: guid} = arrive(zone)
    press(zone, guid, @closed)
    Process.sleep(500)
    assert living(zone) == []
    assert objectives(id) == [0, 0]
    assert script_errors(zone) == []
  end

  test "they count as the Dagun of the fields do, and come again until the step is done", %{
    zone: zone
  } do
    %{id: id, guid: guid} = arrive(zone)
    fail_again(zone, guid)
    assert [first | _] = living(zone)

    # Not while one of the last ones lives.
    fail_again(zone, guid)
    assert length(living(zone)) == 3
    kill(zone, first, guid)
    fail_again(zone, guid)
    assert length(living(zone)) == 2

    for unit <- living(zone), do: kill(zone, unit, guid)
    assert eventually(fn -> List.last(objectives(id)) > 0 end, 3_000)
    three = List.last(objectives(id))
    assert three < 1_000

    fail_again(zone, guid)
    assert length(living(zone)) == 3

    [field] = living(zone, @field_stalker)
    damage(zone, field.entity.guid, guid, 10_000_000)
    assert eventually(fn -> List.last(objectives(id)) == 1_000 end, 3_000), inspect(objectives(id))

    for unit <- living(zone), do: kill(zone, unit, guid)
    fail_again(zone, guid)
    assert living(zone) == []
    assert script_errors(zone) == []
  end

  test "nobody comes without the quest, or with the kill step done", %{zone: zone} do
    for objectives <- [nil, [1, 1_000]] do
      %{guid: guid} = arrive(zone, objectives: objectives)
      fail_again(zone, guid)
      assert living(zone) == []
    end

    assert script_errors(zone) == []
  end

  test "two players at one turret get a group each", %{zone: zone} do
    %{guid: one} = arrive(zone)
    %{guid: other} = arrive(zone, position: {-1.0, 0.0, 0.0})
    for guid <- [one, other], do: fail_again(zone, guid)
    assert length(living(zone)) == 6
    assert length(after_players(zone, one)) == 3
    assert length(after_players(zone, other)) == 3

    # The one leaves the zone: only that group goes.
    Instance.leave(zone, one)

    assert eventually(
             fn ->
               look(zone, one)
               length(living(zone)) == 3
             end,
             15_000
           )

    look(zone, other)
    Instance.info(zone)
    assert length(after_players(zone, other)) == 3
    assert script_errors(zone) == []
  end

  test "they leave when the player is dead", %{zone: zone} do
    %{guid: guid} = arrive(zone, health: 1)
    fail_again(zone, guid)
    look(zone, guid)
    Instance.info(zone)
    assert length(living(zone)) == 3

    # (they kill the player first)
    assert eventually(
             fn ->
               look(zone, guid)
               living(zone) == []
             end,
             30_000
           )

    assert script_errors(zone) == []
  end

  test "the turret knocks each of them down once, and hurts none", %{zone: zone} do
    %{guid: guid} = arrive(zone)
    fail_again(zone, guid)
    dagun = for unit <- living(zone), do: unit.entity.guid

    # (none deflects the shock)
    for unit <- dagun do
      :ok =
        Instance.update_creature(zone, unit, fn c ->
          %{c | entity: Map.put(c.entity, :properties, %{33 => 0.0, 101 => 0.0})}
        end)
    end

    shocked =
      for n <- 1..3, reduce: [] do
        before ->
          trigger(zone, @script, :on_timer, [{:shock, guid}, before])
          assert eventually(fn -> length(shocks(zone)) == n end, 2_000)
          now = List.last(shocks(zone))

          assert eventually(
                   fn ->
                     at = System.monotonic_time(:millisecond)

                     Enum.any?(
                       living(zone),
                       &(&1.entity.guid == now and CreatureCombat.incapacitated?(&1, at))
                     )
                   end,
                   2_000
                 )

          [now | before]
      end

    assert Enum.sort(shocked) == Enum.sort(dagun)
    assert Enum.all?(living(zone), &(&1.entity.health == &1.entity.max_health))

    trigger(zone, @script, :on_timer, [{:shock, guid}, shocked])
    Instance.info(zone)
    assert length(shocks(zone)) == 3
    assert script_errors(zone) == []
  end

  defp shocks(zone),
    do: for({@script, {:cast, :self, @turret_shock, guid, _opts}} <- actions(zone), do: guid)
end
