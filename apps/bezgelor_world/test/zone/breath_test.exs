defmodule BezgelorWorld.Zone.BreathTest do
  @moduledoc """
  Breath under water (`BezgelorWorld.Zone.Breath`): the rule on a plain zone state, with the test
  process as the player's connection.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorCore.{Breath, Entity}
  alias BezgelorWorld.Zone.Breath, as: Zone

  @guid 7
  @max_health 1_000

  defp state(info \\ %{}, health \\ @max_health) do
    %{
      player_info: %{@guid => Map.put(info, :connection, self())},
      entities: %{
        @guid => %Entity{
          guid: @guid,
          type: :player,
          level: 5,
          health: health,
          max_health: @max_health
        }
      }
    }
  end

  # The hit the zone would deal: recorded, and taken off the health.
  defp hit(state, guid, amount, mask) do
    send(self(), {:hit, guid, amount, mask})
    update_in(state.entities[guid], &%{&1 | health: &1.health - amount})
  end

  defp swim(state, now), do: Zone.mode(state, @guid, 1, now)
  defp tick(state, now), do: Zone.tick(state, &hit/4, now)
  defp meter(state), do: state.player_info[@guid][:breath]

  # The breath the client was last told, from the stat packets sent to the connection.
  defp sent do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_stat_update_float, payload}} ->
        r = BezgelorProtocol.PacketReader.new(payload)
        {:ok, unit, r} = BezgelorProtocol.PacketReader.read_uint32(r)
        {:ok, stat, r} = BezgelorProtocol.PacketReader.read_bits(r, 5)
        {:ok, value, _r} = BezgelorProtocol.PacketReader.read_float32(r)
        [{unit, stat, value} | sent()]
    after
      0 -> []
    end
  end

  test "a swimmer's breath runs down, and the client is told on stat 19" do
    s = state() |> swim(0) |> tick(1_000)
    assert_in_delta meter(s), 100.0 - Breath.default_decay(), 1.0e-6
    assert [{@guid, 19, value}] = sent()
    assert_in_delta value, 99.2, 1.0e-4
    refute_received {:hit, _, _, _}

    s = tick(s, 5_000)
    assert_in_delta meter(s), 100.0 - 5 * Breath.default_decay(), 1.0e-6
  end

  test "an empty meter hurts with the Suffocate flag until the player surfaces" do
    s = state(%{breath: 0.0}) |> swim(0) |> tick(1_000)
    expected = round(@max_health * Breath.damage_fraction())
    assert_received {:hit, @guid, ^expected, 0x200}
    assert s.entities[@guid].health == @max_health - expected

    # Out of the water (SetModeDefault is mode 0): it fills at once, and nothing more is taken.
    s = Zone.mode(s, @guid, 0, 1_000) |> tick(2_000)
    refute_received {:hit, _, _, _}
    assert meter(s) == Breath.refill_step()
  end

  test "surfacing fills the meter, tells the client 100 once and forgets it" do
    s = state(%{breath: 40.0}) |> swim(0) |> Zone.mode(@guid, 0, 0)
    _ = sent()
    s = tick(s, 1_000)
    assert_in_delta meter(s), 65.0, 1.0e-6
    # 25 points every 2 s, as the recordings show (GitHub #3466), not on every tick.
    s = tick(s, 2_000)
    assert_in_delta meter(s), 65.0, 1.0e-6
    s = tick(s, 2_950)
    assert_in_delta meter(s), 90.0, 1.0e-6
    s = tick(s, 5_000)
    assert meter(s) == nil
    values = for {_, 19, v} <- sent(), do: Float.round(v, 1)
    assert List.last(values) == 100.0

    # Nothing further is sent for a player with no swim and no meter.
    tick(s, 6_000)
    assert sent() == []
  end

  test "coming up often gives no more air than staying up" do
    depth = fn metres -> &Zone.tick(&1, fn s, g, a, m -> hit(s, g, a, m) end, &2, fn _, _ -> {:ok, metres} end) end
    s = state(%{breath: 40.0}) |> swim(0) |> depth.(0.0).(1_000)
    assert_in_delta meter(s), 65.0, 1.0e-6
    s = s |> depth.(9.0).(1_500) |> depth.(0.0).(2_000)
    assert_in_delta meter(s), 65.0 - 0.5 * Breath.default_decay(), 1.0e-6
    s = depth.(0.0).(s, 3_000)
    assert_in_delta meter(s), 90.0 - 0.5 * Breath.default_decay(), 1.0e-6
  end

  test "after a dive between two steps the next ones are 2 s apart again" do
    depth = fn metres -> &Zone.tick(&1, fn s, g, a, m -> hit(s, g, a, m) end, &2, fn _, _ -> {:ok, metres} end) end
    s = state(%{breath: 20.0}) |> swim(0) |> depth.(0.0).(1_000)
    s = s |> depth.(9.0).(2_000) |> depth.(9.0).(3_000) |> depth.(0.0).(4_000)
    left = 70.0 - 2 * Breath.default_decay()
    assert_in_delta meter(s), left, 1.0e-6
    assert_in_delta meter(depth.(0.0).(s, 5_000)), left, 1.0e-6
  end

  test "a player who is not in the water costs the tick nothing and is not touched" do
    s = state(%{auras: %{}})
    assert tick(s, 5_000) == s
    assert sent() == []
  end

  test "a mounted rider, a vehicle, a taxi passenger and a ghost keep their breath" do
    for key <- [:mount, :vehicle, :taxi, :ghost] do
      s = state(%{key => %{}}) |> swim(0) |> tick(10_000)
      assert (meter(s) || 100.0) == 100.0, "#{key} lost breath"
      refute_received {:hit, _, _, _}
    end
  end

  # #2476: the meter ran down for a swimmer at the surface.
  test "a swimmer at the surface breathes, and one below it does not" do
    under = fn metres -> &Zone.tick(&1, fn s, g, a, m -> hit(s, g, a, m) end, &2, fn _, _ -> metres end) end

    s = state() |> swim(0) |> under.({:ok, 1.2}).(5_000)
    assert (meter(s) || 100.0) == 100.0
    assert sent() == []

    # Diving costs breath, the way up gives it back while the client still swims, and the bar is told 100.
    s = under.({:ok, 6.0}).(s, 10_000)
    assert_in_delta meter(s), 100.0 - 5 * Breath.default_decay(), 1.0e-6
    s = under.({:ok, Zone.head_depth()}).(s, 12_000)
    assert meter(s) == 100.0
    assert {@guid, 19, 100.0} = List.last(sent())

    # No known water there: a swimmer is under it, as before.
    s = under.(:unknown).(s, 13_000)
    assert_in_delta meter(s), 100.0 - Breath.default_decay(), 1.0e-6
  end

  test "the depth is asked for the swimmer's place in the zone's world" do
    test = self()

    depth = fn world, position ->
      send(test, {:asked, world, position})
      {:ok, 0.0}
    end

    s = state() |> Map.put(:zone_id, 22)
    s = put_in(s.entities[@guid].position, {1682.8, -813.0, -2922.4})
    Zone.tick(s, &hit/4, 1_000, depth)
    refute_received {:asked, _, _}
    s |> swim(0) |> Zone.tick(&hit/4, 1_000, depth)
    assert_received {:asked, 22, {1682.8, -813.0, -2922.4}}
  end

  test "a dead player takes nothing" do
    s = state(%{breath: 0.0}, 0) |> swim(0) |> tick(2_000)
    refute_received {:hit, _, _, _}
    assert meter(s) == 25.0
  end

  test "a BreathDecay modifier of 0 (water breathing) needs no air; a smaller one slows the drain" do
    # As the client data has them: "Permanent Breath" (25031) is flat -0.8 against the default 0.8;
    # the Explorer's Enduring Breath (57758) is x0.7, x0.55 and x0.4.
    aura = fn percentage, flat ->
      %{
        modifier: %{
          property: 125,
          priority: 1,
          percentage: percentage,
          flat: flat,
          per_level: 0.0
        }
      }
    end

    s = state(%{breath: 0.0, auras: %{1 => aura.(1.0, -0.8)}}) |> swim(0) |> tick(3_000)
    refute_received {:hit, _, _, _}
    assert meter(s) == 25.0

    s = state(%{auras: %{1 => aura.(0.5, 0.0)}}) |> swim(0) |> tick(5_000)
    assert_in_delta meter(s), 100.0 - 5 * 0.4, 1.0e-6
  end

  test "a stalled tick is charged at most five seconds" do
    s = state() |> swim(0) |> tick(600_000)
    assert_in_delta meter(s), 100.0 - 5 * Breath.default_decay(), 1.0e-6
  end

  test "a player the hit removed from the zone is not put back" do
    gone = fn state, guid, _amount, _mask ->
      update_in(state.player_info, &Map.delete(&1, guid))
    end

    s = state(%{breath: 0.0}) |> swim(0) |> then(&Zone.tick(&1, gone, 1_000))
    refute Map.has_key?(s.player_info, @guid)
  end

  test "a mode for a player the zone does not know changes nothing" do
    s = state()
    assert Zone.mode(s, 99, 1, 0) == s
  end
end
