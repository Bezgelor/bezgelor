defmodule BezgelorWorld.Zone.FailedWindowTest do
  @moduledoc """
  GitHub #4264: the memory game of the Security Station (20709, "Security Breach" 5172) gives two seconds a press, and a
  player who failed it had to win it all the same. The client's tables have another way: the station's first activate slot
  is a plain use of 10 s (69789) for a player under 63097 "Shocked - Q5172 - CSI Fail". Nothing gave the player that spell.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{ClientSideInteractions, Instance}

  @quest 5172
  @station {5178.11, -892.14, -3138.67}
  @window 29_089
  @shocked 63_097
  @plain_use 69_789

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 900_000 + System.unique_integer([:positive]))

    # The panels were tried; the station is the open step.
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0],
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: {5178.5, -893.3, -3137.0},
        character: [level: 16],
        health: 10_000
      )

    collect_packets(300)
    assert [station] = creatures_of(zone, 20_709, @station, 1.0)
    {:ok, id: id, zone: zone, guid: guid, station: station.entity.guid}
  end

  test "who fails the station's game is shocked, and then needs no game", ctx do
    Instance.activate_unit(ctx.zone, ctx.guid, ctx.station)
    cast = started!(@window, 3_000)
    Instance.client_side_interaction(ctx.zone, ctx.guid, cast, 3)
    Instance.client_side_interaction(ctx.zone, ctx.guid, cast, 0)
    started!(@shocked, 3_000)
    assert objectives(ctx.id) == [1, 0]

    # (The shock holds the player for two seconds.)
    Process.sleep(2_500)
    Instance.activate_unit(ctx.zone, ctx.guid, ctx.station)
    started!(@plain_use, 3_000)
    assert eventually(fn -> objectives(ctx.id) == [1, 1] end, 13_000), inspect(objectives(ctx.id))
  end

  test "a window that was cancelled before its start costs nothing", ctx do
    Instance.activate_unit(ctx.zone, ctx.guid, ctx.station)
    cast = started!(@window, 3_000)
    Instance.client_side_interaction(ctx.zone, ctx.guid, cast, 2)
    Process.sleep(500)
    Instance.activate_unit(ctx.zone, ctx.guid, ctx.station)
    started!(@window, 3_000)
  end

  test "the slots of a unit name the spell of a failure" do
    # a plain use for who is under the spell, before the window
    assert failure(20_709, @window, []) == @shocked
    assert failure(20_709, @window, [@shocked]) == nil
    # the window is for who is not under it (a Honeyworks valve)
    assert failure(26_260, 32_299, []) == 32_300
    # two steps: the same window once more, then a plain use (the Transfer Pod Power Controls)
    assert failure(22_858, 29_659, []) == 69_404
    assert failure(22_858, 29_659, [69_404]) == 69_405
    assert failure(22_858, 29_659, [69_405]) == nil
    # its only slot asks for nothing (a Departures Terminal)
    assert failure(33_710, 34_680, []) == nil
  end

  defp failure(creature_id, window, auras) do
    {:ok, creature} = BezgelorData.Store.get_creature_full(creature_id)
    ClientSideInteractions.failure_spell(creature, window, %{auras: auras})
  end

  # Waits for the ServerSpellStart of `spell4_id` and gives its cast id.
  defp started!(spell4_id, ms) do
    assert_receive {:sent, :server_spell_start, data, _}, ms
    {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, started, _} = PacketReader.read_bits(r, 18)
    if started == spell4_id, do: cast, else: started!(spell4_id, ms)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
