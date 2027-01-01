defmodule BezgelorWorld.Quest.BonfireEffigiesTest do
  @moduledoc """
  Reports 293, 1299, 1920, 1964, 1969: the Shade's Eve quests 9588 (Exile) and 9589 (Dominion) ask the
  player to set 15 Sinister Effigies (63228) alight with a torch, and no torch was ever offered.
  QuestObjectives 18322 and 18324 are ActivateEntity with `data` Spell4 72901 "Q9588/9589 Throw Torch",
  which no client table grants. It is linked as a designed quest ability
  (`BezgelorWorld.Quest.ZoneAbilities`, docs/design/designed-values.md, "Quest abilities"), behind
  `config :bezgelor_world, :effigy_torch` (off by default: the client's press is not yet seen).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @torch 72_901
  @effigy 63_228

  defp log(quest, progress),
    do: QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  # The links are read once and kept: the switch is seen after the kept copy is dropped.
  defp with_switch(value) do
    Application.put_env(:bezgelor_world, :effigy_torch, value)
    :persistent_term.erase({ZoneAbilities, :data})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :effigy_torch)
      :persistent_term.erase({ZoneAbilities, :data})
    end)
  end

  test "off by default: no torch is offered, and the other links stay" do
    Application.delete_env(:bezgelor_world, :effigy_torch)
    :persistent_term.erase({ZoneAbilities, :data})

    assert ZoneAbilities.spell_for(18_322) == nil
    assert ZoneAbilities.spell_for(18_324) == nil
    refute {@torch, 18_322} in Abilities.wanted(log(9588, [0]))
    assert ZoneAbilities.spell_for(9447) == 32_541
  end

  describe "switched on" do
    setup do
      with_switch(true)
      :ok
    end

    test "the torch is on the tracker of both quests until 15 effigies burn" do
      assert ZoneAbilities.spell_for(18_322) == @torch
      assert ZoneAbilities.spell_for(18_324) == @torch
      assert ZoneAbilities.radius(@torch) == 20.0

      for {quest, objective} <- [{9588, 18_322}, {9589, 18_324}] do
        assert {@torch, objective} in Abilities.wanted(log(quest, [0]))
        refute {@torch, objective} in Abilities.wanted(log(quest, [15]))
      end

      # The other links are unchanged.
      assert ZoneAbilities.spell_for(9447) == 32_541
      assert ZoneAbilities.spell_for(10_392) == 34_493
    end
  end

  describe "by an effigy" do
    setup do
      with_switch(true)
      id = 74_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: 9588, state: 1, flags: 2, objectives: [0], reset: nil})
      {:ok, id: id, zone: celestion()}
    end

    test "a throw burns one effigy and counts one", %{id: id, zone: zone} do
      {x, y, z} = at = effigy_spot()
      guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 15])
      assert [_ | _] = creatures_of(zone, @effigy, at, 1.0)
      collect_packets(200)

      Instance.cast_objective_ability(zone, guid, %{spell4_id: @torch, target_id: 0, client_cast_id: 7})

      assert eventually(fn -> objectives(id) == [1] end, 5_000), inspect(objectives(id))
      # Once: the spell's own proxy does not count it a second time.
      Process.sleep(2_000)
      assert objectives(id) == [1]
    end

    @tag timeout: 300_000
    test "fifteen throws, one at each effigy, do the quest", %{id: id, zone: zone} do
      [{x, y, z} | _] = spots = effigy_spots()
      guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 15])

      spots
      |> Enum.with_index(1)
      |> Enum.reduce_while(0, fn {{x, y, z}, n}, _ ->
        [before] = objectives(id)
        Instance.player_moved(zone, guid, {x + 3.0, y, z}, nil)
        Instance.info(zone)

        # Thrown until it counts: the torch has a cooldown of 5 s.
        assert eventually(
                 fn ->
                   request = %{spell4_id: @torch, target_id: 0, client_cast_id: n}
                   Instance.cast_objective_ability(zone, guid, request)
                   Instance.info(zone)
                   objectives(id) != [before]
                 end,
                 10_000
               ),
               "a torch thrown at the effigy at #{inspect({x, y, z})} did not count"

        assert objectives(id) == [before + 1]
        if before + 1 == 15, do: {:halt, 15}, else: {:cont, before + 1}
      end)

      assert objectives(id) == [15]
      assert state(id) == 2
      assert script_errors(zone) == []
    end
  end

  # A cold start of Celestion can outlast the helper's wait on a loaded machine: try again.
  defp celestion(tries \\ 3) do
    start_zone(world_id: 51, instance_id: 845_000 + System.unique_integer([:positive]))
  catch
    :exit, {{:timeout, _}, _} when tries > 1 -> celestion(tries - 1)
    :exit, {:timeout, _} when tries > 1 -> celestion(tries - 1)
  end

  # The captured effigy nearest to where report 1920 stood.
  defp effigy_spot, do: hd(effigy_spots())

  # The captured effigies, the nearest to there first.
  defp effigy_spots do
    BezgelorData.Store.get_creature_spawns(51)
    |> then(fn {:ok, data} -> data.creature_spawns end)
    |> Enum.filter(&(&1.creature_id == @effigy))
    |> Enum.map(fn %{position: [x, y, z]} -> {x, y, z} end)
    |> Enum.sort_by(fn {x, _, z} -> (x - 3690.7) ** 2 + (z + 1759.2) ** 2 end)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, 9588]) || %{})[:objectives]

  defp state(id), do: id |> MemoryStore.dump() |> get_in([:quests, 9588, :state])
end
