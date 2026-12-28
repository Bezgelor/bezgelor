defmodule BezgelorWorld.Zone.TeleporterStepSequenceTest do
  @moduledoc """
  Walks over the Eldan Teleporters' pads, step by step with the player's state carried on: a step that
  `BezgelorWorld.Zone.TeleporterHooks.moved/4` leaves alone ends as the whole rule says (`Teleporters.step/4`, `near/3`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.TeleporterHooks

  @world 51
  @guid 11
  # Exo-Lab 83, the way in.
  @pad "wl16051-wl16000:in"

  setup do
    on_exit(fn ->
      for key <- [:teleporters_off, :teleporter_radius], do: Application.delete_env(:bezgelor_world, key)
    end)

    %{position: {x, y, z} = on} = Teleporters.get(@pad)
    player = %{connection: self(), character: %{name: "Tester"}}
    new = %{zone_id: @world, player_info: %{@guid => player}}
    {:ok, on: on, beside: {x + 5.0, y, z}, far: {x + 500.0, y, z}, new: new}
  end

  test "a first step far from any pad, then onto one, off it and on again", %{on: on, beside: beside, far: far, new: new} do
    # (Still disarmed beside the pad; far away in one step it is armed again.)
    assert {[nil, @pad, nil, nil, nil, nil, @pad], _} = walk(new, [far, on, on, beside, on, far, on])
  end

  test "an arrival on a pad fires it only after the player has left it", %{on: on, far: far, new: new} do
    assert {[nil, nil, nil, @pad], _} = walk(new, [on, on, far, on])
  end

  test "a pad switched off and on again, and a wider trigger, while the player walks", %{on: on, far: far, new: new} do
    {_, state} = walk(new, [far])
    {x, y, z} = on

    Application.put_env(:bezgelor_world, :teleporters_off, [@pad])
    assert {[nil, nil], state} = walk(state, [on, far])
    Application.delete_env(:bezgelor_world, :teleporters_off)
    assert {[@pad, nil], state} = walk(state, [on, far])

    assert {[nil, nil], state} = walk(state, [{x + 10.0, y, z}, far])
    Application.put_env(:bezgelor_world, :teleporter_radius, 12.0)
    assert {[@pad], _} = walk(state, [{x + 10.0, y, z}])
  end

  defp walk(state, positions), do: Enum.map_reduce(positions, state, &step/2)

  # One step, against the whole rule: `{the pad that fired or nil, the state after it}`.
  defp step(position, state) do
    info = state.player_info[@guid]
    pads = Teleporters.live(@world)
    {fired, disarmed} = Teleporters.step(pads, position, info[:teleporters])
    near = if fired == nil, do: MapSet.new(Teleporters.near(pads, position), fn {pad, _} -> pad.id end)

    exempt = TeleporterHooks.fall_exempt(state, @guid, position).player_info[@guid]
    assert Map.has_key?(exempt, :fall_exempt_until) == (fired != nil)

    cast = fn state, spell ->
      send(self(), {:cast, spell})
      state
    end

    state = TeleporterHooks.moved(state, @guid, position, cast)
    now = state.player_info[@guid]
    assert {now[:teleporters], now[:teleporter_near]} == {disarmed, near}
    if fired, do: assert_received({:cast, _}), else: refute_received({:cast, _})

    {fired && fired.id, state}
  end
end
