defmodule BezgelorWorld.Scripts.DustDevilsTest do
  @moduledoc """
  GitHub #1059: a player who walked into a dust devil of Malgrave or the Grimvault was not thrown up.
  In the real world 1061 with its captured units.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.{DustDevils, ForgottenArenaDustDevils}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @world 1061
  @tanglewind 36_581
  @arena 58_626

  # A Tanglewind Dust Devil that stands still (spawn 4051), and one of the Forgotten Arena (4958).
  @standing {1768.895, -610.0601, 3180.665}
  @in_arena {1872.746, -872.3699, 1430.294}

  # The ForcedMove rows (kind 11, the launch the client flies) of 39913 and 78965.
  @swoop_launch 88_112
  @arena_launch 207_099

  setup do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, [@tanglewind], DustDevils, nil},
          {:creature, [@arena], ForgottenArenaDustDevils, nil}
        ]
      )

    {:ok, zone: zone}
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  defp join(zone, position) do
    enter(zone, watching(zone), position: position, health: 26_000, character: [level: 42])
  end

  # A connection that has the devils: a creature's spell packets go to those only (`BezgelorWorld.CreatureViewers`).
  defp watching(zone) do
    conn = connection()

    for {creature, at} <- [{@tanglewind, @standing}, {@arena, @in_arena}],
        devil <- creatures_of(zone, creature, at, 1_000.0),
        do: CreatureViewers.add(devil.entity.guid, conn)

    on_exit(fn -> CreatureViewers.remove_all(conn) end)
    conn
  end

  defp carried?({world, instance}, guid) do
    info = GenServer.call(Instance.via_tuple(world, instance), :get_state).player_info[guid]
    info.taxi != nil or info.vehicle != nil
  end

  # Is the launch row `effect` listed for player `guid` in a ServerSpellGo among `packets`?
  defp launched?(packets, guid, effect) do
    Enum.any?(packets, fn
      {:server_spell_go, bin} ->
        Enum.any?(SpellPacketDecode.go(bin).targets, fn t ->
          t.unit_id == guid and Enum.any?(t.effects, &(&1.spell4_effect_id == effect))
        end)

      _ ->
        false
    end)
  end

  test "a Tanglewind Dust Devil throws up the player who walks into it, each time", %{zone: zone} do
    guid = join(zone, beside(@standing, 12.0))
    refute launched?(collect_packets_for(1_000), guid, @swoop_launch), "thrown from 12 m away"

    for _ <- 1..2 do
      Instance.player_moved(zone, guid, beside(@standing, 2.0), nil)
      assert launched?(collect_packets_for(1_000), guid, @swoop_launch)

      Instance.player_moved(zone, guid, beside(@standing, 12.0), nil)
      refute launched?(collect_packets_for(1_000), guid, @swoop_launch)
    end

    assert script_errors(zone) == []
  end

  test "a dust devil on its patrol throws where it is, not where it started", %{zone: zone} do
    # Spawn 4052 patrols down the canyon from here; 4057 stands 7 m from its start.
    start = {1835.719, -389.2312, 3136.399}
    guid = join(zone, beside(start, -30.0))

    away = fn ->
      zone
      |> creatures_of(@tanglewind, start, 150.0)
      |> Enum.map(& &1.entity.position)
      |> Enum.find(&(distance(&1, start) > 15.0))
    end

    assert eventually(fn -> away.() != nil end, 30_000), "the devil does not leave its start"

    # It moves on between the look and the step: a few tries.
    assert Enum.any?(1..5, fn _ ->
             Instance.player_moved(zone, guid, away.() || start, nil)
             launched?(collect_packets_for(600), guid, @swoop_launch)
           end)

    assert script_errors(zone) == []
  end

  test "a dust devil of the Forgotten Arena throws up a player within 10 m", %{zone: zone} do
    guid = join(zone, beside(@in_arena, 16.0))
    refute launched?(collect_packets_for(1_000), guid, @arena_launch), "thrown from 16 m away"

    Instance.player_moved(zone, guid, beside(@in_arena, 8.0), nil)
    assert launched?(collect_packets_for(1_000), guid, @arena_launch)
    assert script_errors(zone) == []
  end

  test "a player who is still loading is not thrown; once they walk they are", %{zone: zone} do
    grace = Application.get_env(:bezgelor_world, :arrival_grace_ms)
    Application.put_env(:bezgelor_world, :arrival_grace_ms, 60_000)
    on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, grace) end)

    guid =
      enter(zone, watching(zone),
        position: beside(@standing, 2.0),
        health: 26_000,
        character: [level: 42, arriving: true]
      )

    refute launched?(collect_packets_for(1_000), guid, @swoop_launch), "thrown while loading"

    # The first position is where they stand; the next, 10 m from it, ends the arrival (`Zone.Arrival.moved/2`).
    Instance.player_moved(zone, guid, beside(@standing, 2.0), nil)
    Instance.player_moved(zone, guid, beside(@standing, 12.0), nil)
    collect_packets_for(600)
    Instance.player_moved(zone, guid, beside(@standing, 2.0), nil)
    assert launched?(collect_packets_for(1_000), guid, @swoop_launch)
    assert script_errors(zone) == []
  end

  test "a taxi's passenger is not thrown; the same player on foot is", %{zone: zone} do
    guid = join(zone, beside(@standing, 12.0))
    assert %{} = vehicle = BezgelorWorld.Taxi.vehicle(@world)
    assert {:ok, _taxi} = Instance.board_taxi(zone, guid, vehicle)

    Instance.player_moved(zone, guid, beside(@standing, 2.0), nil)
    refute launched?(collect_packets_for(1_000), guid, @swoop_launch), "thrown off the taxi"

    :ok = Instance.land_taxi(zone, guid, beside(@standing, 12.0), {0.0, 0.0, 0.0})
    Instance.player_moved(zone, guid, beside(@standing, 12.0), nil)
    collect_packets_for(600)

    assert eventually(fn -> not carried?(zone, guid) end, 10_000),
           "the taxi does not set its passenger down"

    Instance.player_moved(zone, guid, beside(@standing, 2.0), nil)
    assert launched?(collect_packets_for(1_000), guid, @swoop_launch)
    assert script_errors(zone) == []
  end

  test "neither devil throws a player who is dead, loading or carried" do
    player = %{guid: 7, alive?: true, arriving?: false, carried?: false}

    for script <- [DustDevils, ForgottenArenaDustDevils] do
      assert [{:apply_aura, 7, _spell, :self}] = script.on_enter_range(player, nil)
      assert :ok = script.on_enter_range(%{player | alive?: false}, nil)
      assert :ok = script.on_enter_range(%{player | arriving?: true}, nil)
      assert :ok = script.on_enter_range(%{player | carried?: true}, nil)
    end

    # What the zone knows of a player on a taxi, or in the seat of a world vehicle (`Zone.VehicleSeats`).
    entity = %BezgelorCore.Entity{
      guid: 7,
      type: :player,
      position: {0.0, 0.0, 0.0},
      health: 1,
      max_health: 1
    }

    refute Context.player_view(entity, %{taxi: nil, vehicle: nil}).carried?
    assert Context.player_view(entity, %{taxi: %{guid: 8}, vehicle: nil}).carried?
    assert Context.player_view(entity, %{taxi: nil, vehicle: %{guid: 9}}).carried?
  end

  test "both scripts are bound to their dust devils" do
    assert {DustDevils, nil} in Registry.lookup(:creature, @tanglewind)
    assert {ForgottenArenaDustDevils, nil} in Registry.lookup(:creature, @arena)
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
