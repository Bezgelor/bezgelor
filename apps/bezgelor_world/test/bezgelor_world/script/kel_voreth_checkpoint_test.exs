defmodule BezgelorWorld.Script.KelVorethCheckpointTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data
  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.RuinsOfKelVoreth, as: Dungeon
  alias BezgelorWorld.Zone.Creatures

  @pit {253.43, -896.78, 279.83}
  @drokk {483.71, -872.74, 930.41}
  @forge {112.39, -757.34, 872.2}

  defp context(difficulty) do
    z = %{
      zone_data: %{instance: %{difficulty: difficulty, owner: :party}},
      player_info: %{},
      zone_creatures: Creatures.new(1336)
    }

    ctx = %Context{z: z, now: 0, world_id: 1336, zone: {1336, 1}}
    {_, state} = Dungeon.on_load(ctx)
    %{ctx | state: state}
  end

  defp signal(ctx, name, boss) do
    {actions, state} = Dungeon.on_signal(name, %{boss: boss}, ctx)
    {actions, %{ctx | state: state}}
  end

  defp poll(ctx, position, health) do
    player = struct!(Entity, guid: 1, position: position, health: health, max_health: 100)
    z = Map.merge(ctx.z, %{entities: %{1 => player}, player_info: %{1 => %{}}})
    Dungeon.on_timer(:forge_checkpoint, nil, %{ctx | z: z})
  end

  defp check(ctx, position) do
    assert {:ok, %{world_id: 1336, position: ^position, rotation: {yaw, +0.0, +0.0}}, label} =
             Dungeon.checkpoint(ctx.state)

    assert is_float(yaw) and is_binary(label)
  end

  test "only ordered gates and a live arrival advance the run; wipes preserve it" do
    for difficulty <- [0, 1, 2] do
      start = context(difficulty)
      assert is_nil(Dungeon.checkpoint(start.state))
      assert :ok = Dungeon.on_signal(:boss_down, %{boss: :gurka}, start)
      {_, early} = signal(start, :boss_down, :drokk)
      assert is_nil(Dungeon.checkpoint(early.state))
      assert :ok = poll(early, @forge, 100)

      {actions, pit} = signal(start, :boss_down, :grond)
      assert {:door, {:spawned, {:door, 32_779}}, :open} in actions
      {_, wiped} = signal(pit, :boss_reset, :drokk)
      check(wiped, @pit)
      assert :ok = poll(wiped, @forge, 100)

      {actions, drokk} = signal(wiped, :boss_down, :drokk)
      assert {:door, {:spawned, {:door, 54_221}}, :open} in actions
      timer = {:timer, :forge_checkpoint, 1_000}
      assert timer in actions
      check(drokk, @drokk)
      assert [^timer] = poll(drokk, {457.15, -858.95, 815.21}, 100)
      assert [^timer] = poll(drokk, @forge, 0)
      {_, cleared} = signal(drokk, :boss_down, :trogun)
      assert :ok = poll(cleared, @forge, 100)
      check(cleared, @drokk)
      assert {[], state} = poll(drokk, @forge, 100)
      {_, wiped} = signal(%{drokk | state: state}, :boss_reset, :trogun)
      {_, repeated} = signal(wiped, :boss_down, :grond)
      check(repeated, @forge)
      assert is_nil(Dungeon.checkpoint(context(difficulty).state))
    end
  end

  test "pulling a boss also proves arrival if the group walked past the station" do
    {_, pit} = signal(context(0), :boss_down, :grond)
    {_, early} = signal(pit, :boss_engaged, :trogun)
    check(early, @pit)
    {_, pull} = signal(pit, :boss_engaged, :drokk)
    {_, wipe} = signal(pull, :boss_reset, :drokk)
    check(wipe, @drokk)
    assert :ok = poll(wipe, @forge, 100)
    {_, clear} = signal(wipe, :boss_down, :drokk)
    {_, pull} = signal(clear, :boss_engaged, :trogun)
    {_, wipe} = signal(pull, :boss_reset, :trogun)
    check(wipe, @forge)
  end
end
