defmodule BezgelorWorld.Scripts.EverstarRadioactivePoolsTest do
  @moduledoc """
  The Radioactive Pools of the Everstar Grove hurt no one: a player could stand in the green waste
  round the Dawngrazer Rampage vista forever. Now a radiation meter fills and poisons them
  (`BezgelorWorld.Scripts.EverstarRadioactivePools`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Scripts.EverstarRadioactivePools
  alias BezgelorWorld.Zone.Instance

  @pool {-666.2, -974.7, -3169.9}
  @dry {-686.9, -974.7, -3161.9}

  setup do
    zone =
      start_zone(
        world_id: 990,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, EverstarRadioactivePools, nil}]
      )

    {:ok, zone: zone}
  end

  defp pulse(zone, n),
    do: for(_ <- 1..n, do: trigger(zone, "EverstarRadioactivePools", :on_timer, [:pulse, nil]))

  # {health, max_health}: the player's maximum is their level's, whatever `enter/3` was given.
  defp health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    {e.health, e.max_health}
  end

  @tag skip: @needs_client_data
  test "in a pool the meter appears, and past its first threshold the poison hurts", %{zone: zone} do
    guid = enter(zone, connection(), position: @pool, health: 10_000)
    collect_packets(200)

    pulse(zone, 1)
    await_packet(:server_hazard_action)
    await_packet(:server_hazard_list)

    # 10 (the first threshold) after five seconds: Radiation Poison T1, 2% a second.
    pulse(zone, 6)
    assert await_spell_start([50_276], 2_000)

    assert eventually(
             fn ->
               {h, max} = health(zone, guid)
               h < max
             end,
             3_000
           )
  end

  # The client's ServerHazardAction handler (Enable, Remove, Updated) only finds a hazard its
  # ServerHazardList handler has added; for an unknown hazard it fails the message ("Failure
  # handling network message", a grey screen), so the list must come first.
  @tag skip: @needs_client_data
  test "the hazard's list reaches the client before its first action", %{zone: zone} do
    enter(zone, connection(), position: @pool, health: 10_000)
    collect_packets(200)

    pulse(zone, 1)
    Process.sleep(300)

    names =
      collect_packets(300)
      |> Enum.map(&elem(&1, 0))
      |> Enum.filter(&(&1 in [:server_hazard_list, :server_hazard_action]))

    assert names != []
    assert hd(names) == :server_hazard_list
  end

  @tag skip: @needs_client_data
  test "beside the pools nothing happens", %{zone: zone} do
    guid = enter(zone, connection(), position: @dry, health: 10_000)
    collect_packets(200)
    pulse(zone, 8)
    Process.sleep(300)

    refute Enum.any?(collect_packets(300), &match?({:server_hazard_list, _}, &1))
    assert {max, max} = health(zone, guid)
  end

  defp meter(zone, guid), do: script_state(zone, "EverstarRadioactivePools").meters[guid]

  # Our choice: the poison's Damage row runs while the poison is held, but outside a pool it does no damage.
  @tag skip: @needs_client_data
  test "who steps out is hurt no more, and stepping back in goes on from where the meter stands",
       %{zone: zone} do
    guid = enter(zone, connection(), position: @pool, health: 10_000)
    hold_timers(zone, script(zone, "EverstarRadioactivePools").id)

    # Ten seconds: a meter of 20, over the first threshold.
    before = (meter(zone, guid) || %{value: 0.0}).value
    pulse(zone, 10)
    assert %{value: full, tier: 1} = meter(zone, guid)
    assert full == before + 20.0
    {inside, max} = health(zone, guid)
    assert inside < max

    # Three seconds outside: the meter goes down and is still over the threshold, the health does not.
    :ok = Instance.update_entity_position(zone, guid, @dry)
    pulse(zone, 3)
    assert %{value: outside, tier: 1} = meter(zone, guid)
    assert outside == full - 6.0
    {rested, _} = health(zone, guid)
    assert rested >= inside

    # Back in: on from there, and it hurts at once.
    :ok = Instance.update_entity_position(zone, guid, @pool)
    {again, _} = health(zone, guid)
    pulse(zone, 5)
    assert %{value: back} = meter(zone, guid)
    assert back == outside + 10.0
    {hurt, _} = health(zone, guid)
    assert hurt < again
    assert script_errors(zone) == []
  end

  # Seconds in a pool => the part of the maximum health they cost, by the client's rows.
  defp cost(seconds) do
    entry = Hazard.entry(190)

    {_, cost} =
      Enum.reduce(1..seconds, {nil, 0.0}, fn _, {meter, cost} ->
        {meter, actions} = Hazard.step(entry, meter, true)
        {meter, cost + Enum.sum(for({:damage, f} <- actions, do: f))}
      end)

    cost
  end

  @tag skip: @needs_client_data
  test "crossing a pool costs little, and it takes 36 s to die in one" do
    assert cost(4) == 0.0
    assert_in_delta cost(10), 0.12, 0.001
    assert_in_delta cost(15), 0.22, 0.001
    assert_in_delta cost(35), 0.95, 0.001
    assert_in_delta cost(36), 1.0, 0.001
  end
end
