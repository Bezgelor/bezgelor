defmodule BezgelorWorld.Script.GeneticArchivesCheckpointTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.GeneticArchives, as: Raid

  @hub {2793.46, -336.96, 87.23}
  @fetid {-528.38, -94.81, -453.08}
  @branches [
    {"phagetech_prototypes", 54_032, {1968.44, -304.72, -216.28}},
    {"phage_maw", 52_974, {3600.47, -304.67, -186.17}},
    {"phageborn_convergence", 53_608, {2811.73, -340.33, -979.39}}
  ]

  defp load(defeated \\ []) do
    z = %{zone_data: %{instance: %{defeated: defeated}}, entities: %{}, player_info: %{}}
    ctx = %Context{now: 0, z: z}
    {_, run} = Raid.on_load(ctx)
    %{ctx | state: run}
  end

  defp apply_result(ctx, {_, run}), do: %{ctx | state: run}
  defp apply_result(ctx, :ok), do: ctx

  defp approach(ctx, pos, hp \\ 100) do
    player = struct(Entity, guid: 1, position: pos, health: hp, max_health: 100)
    z = %{ctx.z | entities: %{1 => player}, player_info: %{1 => %{}}}
    apply_result(ctx, Raid.update(250, %{ctx | z: z}))
  end

  defp signal(ctx, name, boss),
    do: apply_result(ctx, Raid.on_signal(name, %{"boss" => boss}, ctx))

  defp kill(ctx, id),
    do: apply_result(ctx, Raid.on_unit_death(%{type: :creature, creature_id: id}, nil, ctx))

  defp at(ctx, pos) do
    assert {:ok, %{world_id: 1462, position: ^pos, rotation: {_, +0.0, +0.0}}, label} =
             Raid.checkpoint(ctx.state)

    assert is_binary(label)
  end

  test "Act 1 stays off the X-89 floor and Fetid opens the hub" do
    refute Raid.checkpoint(load().state)
    crossroads = {-503.09, -80.96, -192.01}
    at(load(["experiment_x89"]), crossroads)
    ctx = kill(load(), 49_198)
    at(ctx, crossroads)
    ctx = approach(ctx, @fetid)
    at(ctx, @fetid)
    at(kill(ctx, 56_377), @hub)
  end

  test "only a live approach or pull after Fetid selects a wing; reset retains it, kill clears it" do
    for {boss, id, pos} <- @branches do
      locked = load() |> approach(pos) |> signal(:boss_engaged, boss)
      refute Raid.checkpoint(locked.state)
      ctx = load(["fetid_miscreation"])
      at(approach(ctx, pos, 0), @hub)
      at(approach(ctx, pos), pos)
      wiped = ctx |> signal(:boss_engaged, boss) |> signal(:boss_reset, boss)
      at(wiped, pos)
      at(kill(wiped, id) |> approach(pos), @hub)
      at(load(["fetid_miscreation", boss]) |> approach(pos), @hub)
    end
  end

  test "Convergence clears the north crypt before the drop, including on a resumed Ohmna run" do
    saved =
      ~w(experiment_x89 fetid_miscreation phage_maw phagetech_prototypes
               malfunctioning_battery malfunctioning_piston malfunctioning_gear malfunctioning_dynamo)

    {boss, id, north} = List.last(@branches)
    raid = load(saved) |> approach(north) |> signal(:boss_engaged, boss)
    at(raid, north)

    for cleared <- [kill(raid, id), load([boss | saved])] do
      at(cleared, Raid.act2_arrival())
      returning = approach(cleared, north)
      at(returning, @hub)

      wiped =
        returning
        |> signal(:boss_engaged, "dreadphage_ohmna")
        |> signal(:boss_reset, "dreadphage_ohmna")

      at(wiped, @hub)
    end
  end

  test "Ohmna needs four distinct seal parts and keeps the raid above the pit" do
    saved = ~w(fetid_miscreation malfunctioning_battery malfunctioning_piston malfunctioning_gear)
    ctx = load(saved) |> kill(55_066) |> signal(:boss_engaged, "phage_maw")
    at(signal(ctx, :boss_engaged, "dreadphage_ohmna"), {3600.47, -304.67, -186.17})
    at(kill(ctx, 54_935), @hub)
    unlocked = load(["malfunctioning_dynamo" | saved]) |> approach({3600.47, -304.67, -186.17})
    at(signal(unlocked, :boss_engaged, "dreadphage_ohmna"), @hub)
  end
end
