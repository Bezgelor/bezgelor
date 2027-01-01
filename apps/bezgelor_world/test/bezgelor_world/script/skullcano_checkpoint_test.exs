defmodule BezgelorWorld.Script.SkullcanoCheckpointTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Skullcano
  alias BezgelorWorld.Zone.Creatures

  defp fresh(difficulty) do
    ctx = %Context{now: 0, z: %{zone_data: %{instance: %{owner: 1, difficulty: difficulty}}}}
    {_, run} = Skullcano.on_load(ctx)
    %{ctx | state: run}
  end

  defp signal(ctx, name, data \\ nil) do
    {_, run} = Skullcano.on_signal(name, data, ctx)
    %{ctx | state: run}
  end

  defp tick(ctx, position, health \\ 100) do
    player = struct!(Entity, guid: 1, position: position, health: health, max_health: 100)
    z = Map.merge(ctx.z, %{player_info: %{1 => %{}}, entities: %{1 => player}})
    {_, run} = Skullcano.on_timer(:tick, nil, %{ctx | z: z})
    %{ctx | state: run}
  end

  defp guide(ctx, position) do
    entity =
      struct!(Entity,
        guid: 2,
        creature_id: 33_452,
        position: position,
        health: 100,
        max_health: 100
      )

    npc = %{entity: entity, ai: %BezgelorCore.AI{}}
    %{ctx | z: Map.put(ctx.z, :zone_creatures, %Creatures{creatures: %{2 => npc}})}
  end

  test "cavern heat does not reach players returning at Thunderfoot" do
    ctx = fresh(0) |> signal(:branch_cavern) |> signal(:boss_down, %{boss: :thunderfoot})
    start = hd(Skullcano.routes().cavern)
    ctx = ctx |> guide(start) |> tick(start)
    {:ok, %{position: position}, _} = Skullcano.checkpoint(ctx.state)
    assert tick(ctx, position).state.heat[1] == 0
    assert tick(ctx, {-42.0, -904.22, -415.0}).state.heat[1] == 1
  end

  test "a dead escort can catch up to the stopped guide before heat resumes" do
    ctx = fresh(0) |> signal(:branch_cavern) |> signal(:boss_down, %{boss: :thunderfoot})
    [start, _, midway | _] = Skullcano.routes().cavern
    ctx = ctx |> guide(midway) |> tick(midway)
    {_, run} = Skullcano.on_unit_death(%{type: :player, guid: 1, name: "Test"}, nil, ctx)
    returning = tick(%{ctx | state: run}, start)
    assert returning.state.heat[1] == 0
    rejoined = tick(returning, midway)
    assert tick(rejoined, start).state.heat[1] == 1
  end

  test "only a cleared route, then Octog, then live room entry advance the group's crypt" do
    for mode <- [0, 1, 2], branch <- [:branch_chasm, :branch_cavern] do
      ctx = fresh(mode) |> signal(branch)
      assert Skullcano.checkpoint(ctx.state) == nil
      assert signal(ctx, :boss_down, %{boss: :octog}).state |> Skullcano.checkpoint() == nil

      ctx = signal(ctx, :boss_engaged, %{boss: :thunderfoot})

      assert {:ok, %{world_id: 1263, position: {177.43, -920.94, -453.61}}, _} =
               first = Skullcano.checkpoint(ctx.state)

      ctx = signal(ctx, :boss_down, %{boss: :thunderfoot})
      assert Skullcano.checkpoint(signal(ctx, :boss_engaged, %{boss: :octog}).state) == first
      early = signal(ctx, :boss_down, %{boss: :octog})
      assert Skullcano.checkpoint(early.state) == first
      assert Skullcano.checkpoint(signal(early, :boss_down, %{boss: :mordechai}).state) == first

      ctx =
        case branch do
          :branch_chasm ->
            tick(ctx, Skullcano.routes().chasm_end)

          :branch_cavern ->
            last = List.last(Skullcano.routes().cavern)
            ctx |> guide(last) |> tick(last)
        end

      assert Skullcano.checkpoint(ctx.state) == first
      ctx = signal(ctx, :boss_engaged, %{boss: :octog})

      assert {:ok, %{position: {-586.3, -870.32, -1030.26}}, _} =
               second = Skullcano.checkpoint(ctx.state)

      assert :ok = Skullcano.on_timer(:tick, nil, ctx)
      ctx = signal(ctx, :boss_down, %{boss: :octog})
      inside = {-787.34, -692.7, -457.93}
      outside = {-852.3, -693.5, -460.27}
      assert Skullcano.checkpoint(tick(ctx, outside).state) == second
      assert Skullcano.checkpoint(tick(ctx, inside, 0).state) == second
      pulled = signal(ctx, :boss_engaged, %{boss: :mordechai})
      assert {:ok, %{position: ^outside}, _} = Skullcano.checkpoint(pulled.state)
      ctx = tick(ctx, inside)
      {_, wiped} = Skullcano.on_unit_death(%{type: :player, name: "Test"}, nil, ctx)

      assert {:ok, %{world_id: 1263, position: ^outside, rotation: {yaw, +0.0, +0.0}}, _} =
               Skullcano.checkpoint(wiped)

      assert_in_delta yaw, -36.5 * :math.pi() / 180, 0.00001
      assert Skullcano.checkpoint(fresh(mode).state) == nil
    end
  end
end
