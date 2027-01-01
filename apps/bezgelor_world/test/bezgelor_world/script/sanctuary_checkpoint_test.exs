defmodule BezgelorWorld.Script.SanctuaryCheckpointTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.SanctuaryOfTheSwordmaiden, as: Dungeon

  defp fresh(difficulty) do
    instance = %{difficulty: difficulty, owner: :party}
    {_, run} = Dungeon.on_load(%Context{now: 0, z: %{zone_data: %{instance: instance}}})
    run
  end

  defp signal(run, name, boss) do
    case Dungeon.on_signal(name, %{"boss" => boss}, %Context{state: run, zone: {1271, 1}}) do
      :ok -> run
      {_, next} -> next
    end
  end

  test "only the engaged wing survives a wipe, and its pad leads back to the hub" do
    for difficulty <- [0, 1] do
      start = fresh(difficulty)
      refute Dungeon.checkpoint(signal(start, :boss_engaged, "skash"))
      run = signal(start, :boss_down, "shallaos")
      assert {:ok, %{position: {4271.8, -799.9, -3805.5}}, _} = Dungeon.checkpoint(run)

      wings = [
        {"rayna", {4642.77, -810.70, -3298.48}, {5010.5, -757.3, -3359.3}},
        {"skash", {3884.60, -810.77, -3307.84}, {3514.4, -728.6, -3492.3}},
        {"ondu", {4229.16, -813.89, -2950.54}, {4095.8, -772.8, -2542.4}}
      ]

      Enum.reduce(wings, run, fn {boss, position, crypt}, run ->
        pull = signal(run, :boss_engaged, boss)
        point = Dungeon.checkpoint(pull)
        assert {:ok, %{world_id: 1271, position: ^position, rotation: {_, +0.0, +0.0}}, _} = point
        wiped = signal(pull, :boss_reset, boss)
        assert {:ok, %{position: ^crypt}, _} = Dungeon.checkpoint(wiped)
        assert Dungeon.checkpoint(signal(wiped, :boss_engaged, boss)) == point
        cleared = signal(pull, :boss_down, boss)
        assert {:ok, %{position: {4187.5, -785.4, -3428.8}}, _} = Dungeon.checkpoint(cleared)

        assert Dungeon.checkpoint(signal(cleared, :boss_engaged, boss)) ==
                 Dungeon.checkpoint(cleared)

        cleared
      end)

      refute Dungeon.checkpoint(fresh(difficulty))
    end
  end

  test "ritual and Selene keep the hub even with an optional wing left" do
    run =
      fresh(1)
      |> signal(:boss_down, "shallaos")
      |> signal(:boss_down, "ondu")
      |> signal(:boss_down, "rayna")
      |> signal(:boss_engaged, "skash")
      |> signal(:relics_placed, nil)

    assert {:ok, %{position: {4187.5, -785.4, -3428.8}}, _} = hub = Dungeon.checkpoint(run)
    running = signal(run, :echo_spoken, nil)
    assert Dungeon.checkpoint(signal(running, :boss_engaged, "skash")) == hub
    assert Dungeon.checkpoint(signal(%{running | ritual: :done}, :boss_reset, "selene")) == hub
  end
end
