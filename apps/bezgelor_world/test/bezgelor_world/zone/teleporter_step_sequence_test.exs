defmodule BezgelorWorld.Zone.TeleporterStepSequenceTest do
  @moduledoc """
  Walks over the Eldan Teleporters' pads, step by step with the player's state carried on: a step that
  `BezgelorWorld.Zone.TeleporterHooks.moved/4` leaves alone ends as the whole rule says (`Teleporters.step/4`, `near/3`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.TeleporterHooks

  @world 51
  @guid 11
  # Exo-Lab 83, the way in: for who has had "The Eldan Augmentor".
  @pad "wl16051-wl16000:in"
  @spurious_logic 4850
  @the_eldan_augmentor 4851

  setup do
    on_exit(fn ->
      for key <- [:teleporters_off, :teleporter_radius], do: Application.delete_env(:bezgelor_world, key)
    end)

    %{position: {x, y, z} = on} = Teleporters.get(@pad)
    new = with_quest(@the_eldan_augmentor, 1)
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

  # The client draws the pad's unit (Creature2 35678) lit under prerequisite 13663, quest 4851 taken, and off otherwise:
  # the key out of "Spurious Logic" opens it.
  test "the pad into Exo-Lab 83 carries nobody before the quest behind the key, and a player who has it or is done with it",
       %{on: on, far: far} do
    assert Teleporters.get(@pad).open_by == 13_663
    assert Teleporters.get("wl16051-wl16000:out").open_by == nil

    for {quest, quest_state} <- [{@spurious_logic, 1}, {@spurious_logic, 2}, {@spurious_logic, 3}] do
      state = with_quest(quest, quest_state)
      state = TeleporterHooks.moved(state, @guid, far, &cast/2)
      state = TeleporterHooks.moved(state, @guid, on, &cast/2)

      # (the step reached the pad, which carries nobody)
      assert @pad in state.player_info[@guid].teleporters
      refute_received {:cast, _}
    end

    for quest_state <- [1, 2, 3] do
      assert {[nil, @pad], _} = walk(with_quest(@the_eldan_augmentor, quest_state), [far, on])
    end
  end

  defp with_quest(id, quest_state) do
    quest = %{id: id, state: quest_state, flags: 2, objectives: [0, 0, 0], reset: nil}
    log = QuestLog.new([quest])
    player = %{connection: self(), character: %{name: "Tester"}, quests: log}
    %{zone_id: @world, player_info: %{@guid => player}}
  end

  defp cast(state, spell) do
    send(self(), {:cast, spell})
    state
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

    state = TeleporterHooks.moved(state, @guid, position, &cast/2)
    now = state.player_info[@guid]
    assert {now[:teleporters], now[:teleporter_near]} == {disarmed, near}
    if fired, do: assert_received({:cast, _}), else: refute_received({:cast, _})

    {fired && fired.id, state}
  end
end
