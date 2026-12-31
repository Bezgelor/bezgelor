defmodule BezgelorWorld.Script.InitializationCoreY83CheckpointTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.InitializationCoreY83, as: Raid

  @moduletag :no_client_data
  @player %{name: "Tester", guid: 1}
  @door %{creature_id: 66_047}
  @point {:ok,
          %{world_id: 3040, position: {1286.869, -765.852, 1039.269}, rotation: {0.0, 0.0, 0.0}},
          "Quarantine Door"}

  defp load(defeated \\ []) do
    instance = %{defeated: defeated}
    ctx = %Context{zone: {3040, 1}, now: 0, z: %{zone_data: %{instance: instance}}}
    {_, state} = Raid.on_load(ctx)
    %{ctx | state: state}
  end

  defp panel(ctx, guid) do
    {_, state} = Raid.on_activate(@player, %{creature_id: 68_824, guid: guid}, :interact, ctx)
    %{ctx | state: state}
  end

  test "only the credited door unlocks the approach, retained through a hard mode reset" do
    ctx = Enum.reduce(1..5, load(), &panel(&2, &1))
    assert :ok = Raid.on_activate(@player, %{creature_id: 68_824, guid: 5}, :interact, ctx)
    assert [{:whisper, _, _, _}] = Raid.on_activate(@player, @door, :interact, ctx)
    assert Raid.checkpoint(ctx.state) == nil

    ctx = panel(ctx, 6)
    assert Raid.checkpoint(ctx.state) == nil
    {_, opened} = Raid.on_activate(@player, @door, :interact, ctx)
    # Without the Freebots the physical door can open but 2682 cannot succeed.
    assert Raid.checkpoint(opened) == nil
    ctx = %{ctx | state: opened}
    assert :ok = Raid.on_public_event_objective(595, 4633, :succeeded, 4, ctx)
    assert :ok = Raid.on_public_event_objective(595, 2682, :active, 0, ctx)
    {[], credited} = Raid.on_public_event_objective(595, 2682, :succeeded, 1, ctx)
    assert Raid.checkpoint(credited) == @point

    {_, hard} =
      Raid.on_activate(@player, %{creature_id: 65_932}, :interact, %{ctx | state: credited})

    {_, engaged} = Raid.on_signal("boss_engaged", %{}, %{ctx | state: hard})
    {_, reset} = Raid.on_signal("boss_reset", %{}, %{ctx | state: engaged})
    assert reset.hard and not reset.engaged
    assert Raid.checkpoint(reset) == @point
    assert Raid.checkpoint(load().state) == nil
  end

  test "only the raid save that reopens the gate restores the approach" do
    assert Raid.checkpoint(load(["prime_evolutionary_operants"]).state) == @point
    assert Raid.checkpoint(load(["other"]).state) == nil
  end
end
