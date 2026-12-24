defmodule BezgelorWorld.Zone.EnduranceMeterZoneTest do
  @moduledoc """
  The sprint meter refilling in a zone instance: the player's Endurance
  (Stat 2) comes back in steps of one tenth of a second, 11.25 of 500 each,
  as the client's meter needs to look filled smoothly (it shows each value it
  is sent and does not regenerate by itself), at the same 112.5 a second.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @guid EntityId.player(93)
  @character %{id: 93, name: "Tester", race: 1, sex: 0, class: 1, level: 14, faction_id: 167}
  @endurance 5
  @dash 16
  @stat_endurance 2
  @stat_dash 9

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  # A connection that passes on each float stat update of the player with the millisecond it came at.
  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast",
           {:send_packet, :server_entity_stat_update_float, <<@guid::little-32, rest::binary>>}} ->
            bits = :binary.decode_unsigned(rest, :little)
            <<value::float-32>> = <<bits >>> 5 &&& 0xFFFF_FFFF::32>>
            send(test, {:stat, bits &&& 31, value, System.monotonic_time(:millisecond)})

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone) do
    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Tester",
      level: 14,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, @character, connection())
    # Entry sends both full: Endurance 500 and Dash 200.
    updates_until(@stat_dash, &(&1 == 200.0))
    updates_until(@stat_endurance, &(&1 == 500.0))
  end

  # The `{value, at_ms}` updates of `stat`, up to and including the first whose value `done?` accepts.
  defp updates_until(stat, done?, timeout \\ 10_000) do
    receive do
      {:stat, ^stat, value, at} ->
        if done?.(value),
          do: [{value, at}],
          else: [{value, at} | updates_until(stat, done?, timeout)]
    after
      timeout -> flunk("no update of stat #{stat} that ends the wait came within #{timeout} ms")
    end
  end

  test "an empty sprint meter refills in steps of 11.25 Endurance, ten a second", %{zone: zone} do
    enter(zone)
    Instance.change_vital(zone, @guid, @endurance, -500)
    updates_until(@stat_endurance, &(&1 == 0.0))

    refill = updates_until(@stat_endurance, &(&1 == 500.0))
    values = Enum.map(refill, &elem(&1, 0))
    steps = Enum.zip_with([0.0 | values], values, &(&2 - &1))

    # 0.0225 of 500 every 100 ms: 44 steps of 11.25 and the last 5 to the maximum.
    assert Enum.all?(Enum.drop(steps, -1), &(&1 == 11.25)),
           "Endurance should come back 11.25 at a time (one 100 ms share), but the updates added #{inspect(Enum.uniq(steps))}"

    assert length(values) == 45

    # 45 updates one tenth of a second apart: 4.4 s between the first and the last, 112.5 a second.
    {_, first} = hd(refill)
    {_, last} = List.last(refill)
    interval = (last - first) / (length(refill) - 1)

    assert_in_delta interval,
                    100,
                    15,
                    "Endurance updates should be 100 ms apart, but came every #{interval} ms"
  end

  test "the fast step is Endurance's only: Dash still refills every 500 ms, and a full meter sends nothing",
       %{zone: zone} do
    enter(zone)
    Instance.change_vital(zone, @guid, @dash, -200)
    updates_until(@stat_dash, &(&1 == 0.0))

    # 0.045 of 200 every half second, on the zone's 500 ms resource tick: 9 at once.
    dash = updates_until(@stat_dash, &(&1 >= 27.0))
    assert Enum.map(dash, &elem(&1, 0)) == [9.0, 18.0, 27.0]

    # Endurance stayed full all the while: no update of it was sent.
    refute_received {:stat, @stat_endurance, _, _}
    assert Instance.spell_state(zone, @guid).vitals[@endurance] == 500.0
  end
end
