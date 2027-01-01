defmodule BezgelorWorld.Scripts.RadiationSpillsTest do
  @moduledoc """
  The Radiation Spills of Coldwater Gulch hurt no one (GitHub #1289). Now a
  radiation meter fills in them and poisons the player (`BezgelorWorld.Scripts.RadiationSpills`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Scripts.RadiationSpills
  alias BezgelorWorld.Zone.Instance

  # A spill, and a place 8 m from it.
  @spill {3203.351, -815.6476, -4799.194}
  @beside {3211.4, -815.6476, -4799.194}

  setup do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, RadiationSpills, nil}],
        load_timeout: 60_000
      )

    {:ok, zone: zone}
  end

  defp pulse(zone, n),
    do: for(_ <- 1..n, do: trigger(zone, "RadiationSpills", :on_timer, [:pulse, nil]))

  # {health, max_health}: the player's maximum is their level's, whatever `enter/3` was given.
  defp health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    {e.health, e.max_health}
  end

  defp meter(zone, guid), do: script_state(zone, "RadiationSpills").meters[guid]

  test "in a spill the meter appears and the poison hurts", %{zone: zone} do
    guid = enter(zone, connection(), position: @spill, health: 10_000)
    collect_packets(200)

    pulse(zone, 2)
    await_packet(:server_hazard_action)
    assert await_spell_start([46_858], 2_000)

    assert eventually(
             fn ->
               {h, max} = health(zone, guid)
               h < max
             end,
             3_000
           )

    assert script_errors(zone) == []
  end

  # Our choice (GitHub #1289): the meter empties at the rate it fills, and the poison, held meanwhile, does no damage.
  test "who walks out of a spill is hurt no more while the meter empties", %{zone: zone} do
    guid = enter(zone, connection(), position: @spill, health: 10_000)
    hold_timers(zone, script(zone, "RadiationSpills").id)
    pulse(zone, 8)
    %{value: full, tier: 1} = meter(zone, guid)
    {inside, max} = health(zone, guid)
    assert inside < max

    # The meter is still there and goes down; the health does not.
    :ok = Instance.update_entity_position(zone, guid, @beside)
    pulse(zone, 3)
    {outside, _} = health(zone, guid)
    assert outside >= inside
    assert %{value: left, tier: 1} = meter(zone, guid)
    assert left == full - 3.0
    assert script_errors(zone) == []
  end

  test "beside a spill nothing happens", %{zone: zone} do
    guid = enter(zone, connection(), position: @beside, health: 10_000)
    collect_packets(200)
    pulse(zone, 5)

    refute Enum.any?(collect_packets(500), &match?({:server_hazard_list, _}, &1))
    assert {max, max} = health(zone, guid)
  end

  test "the ten captured spills are found" do
    assert length(RadiationSpills.places(51)) == 10
  end

  # Seconds in a spill => the part of the maximum health they cost, by the client's rows.
  defp cost(seconds) do
    entry = Hazard.entry(95)

    {_, cost} =
      Enum.reduce(1..seconds, {nil, 0.0}, fn _, {meter, cost} ->
        {meter, actions} = Hazard.step(entry, meter, true)
        {meter, cost + Enum.sum(for({:damage, f} <- actions, do: f))}
      end)

    cost
  end

  test "a step through a spill costs little, and it takes about 20 s to die in one" do
    assert_in_delta cost(1), 0.025, 0.001
    assert_in_delta cost(9), 0.225, 0.001
    assert_in_delta cost(15), 0.525, 0.001
    assert cost(18) < 1.0
    assert cost(21) > 1.0
  end
end
