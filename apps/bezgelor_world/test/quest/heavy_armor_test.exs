defmodule BezgelorWorld.Quest.HeavyArmorTest do
  @moduledoc """
  "Heavy Armor" (5583, Dominion, Crimson Isle; GitHub #4137, report 4532): sabotaging the Exile tanks usually did
  nothing. The tank's row (Creature2 24255, 24452) offers its use from 15 m (`activateSpellMaxRange`), its activate
  spell 35719 has a range of 5 m, and the server held the cast to the spell's: a use from more than about 10 m hit
  nothing, without a word (the reporter stood 13 m away). The blast, 200 % of the tank's health 3 s after the use, could
  also be deflected (5 %) or be stopped by a rise between the tank and the player who had run on.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorData.Terrain
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SabotagedTanks

  @moduletag timeout: 240_000

  @quest 5583
  @sabotage 35_719
  @hellfire 24_255
  @vindicator 24_452
  # The tank next to where the report was filed, and the player's place.
  @tank_at {-7717.707, -950.3416, -1300.001}
  @reported {-7706.9, -950.3, -1306.5}
  # The tank behind the rises: 12 of 36 directions are covered 25 m from it.
  @covered_tank {-7782.461, -950.3416, -1243.826}
  @far_tank {-7801.106, -950.2526, -1295.368}
  @left_tank {-7771.661, -950.3416, -1340.393}
  @shared_tank {-7696.312, -950.3416, -1330.071}

  @too_far 0x69
  @not_useable 0x64

  # (one zone for all the tests, each of which has tanks of its own)
  setup_all do
    zone =
      start_zone(
        world_id: 870,
        scripts: [{:spell, [@sabotage], SabotagedTanks, nil}],
        load_timeout: 120_000
      )

    # (read before a test destroys one: a wreck goes, and its tank comes back)
    middle = {-7755.0, -950.0, -1353.0}

    tanks =
      for id <- [@hellfire, @vindicator],
          %{entity: entity} <- creatures_of(zone, id, middle, 400.0),
          into: %{},
          do: {entity.position, entity.guid}

    assert map_size(tanks) == 9
    {:ok, zone: zone, tanks: tanks}
  end

  defp enter_with_quest(zone, at, progress \\ [0, 0]) do
    id = 62_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: at,
        health: 100_000,
        character: [faction_id: 166, level: 5, race: 13]
      )

    # (a client's connection notes the units it was sent; these stand for one that has every Hellfire Tank before it)
    tanks = for %{entity: %{guid: tank}} <- creatures_of(zone, @hellfire, at, 400.0), do: tank
    Enum.each(tanks, &CreatureViewers.add(&1, conn))
    on_exit(fn -> Enum.each(tanks, &CreatureViewers.remove(&1, conn)) end)

    %{id: id, guid: guid, conn: conn}
  end

  defp press(zone, player, at, tank_at, tank, cast_id \\ 7) do
    Instance.player_moved(zone, player.guid, at, {Telegraph.angle_to(at, tank_at), 0.0, 0.0})
    Instance.activate_unit(zone, player.guid, tank, :cast, cast_id)
  end

  defp away({x, y, z}, metres, degrees \\ 0) do
    a = degrees * :math.pi() / 180
    {x + metres * :math.cos(a), y, z + metres * :math.sin(a)}
  end

  defp objectives(%{id: id}),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp dead?(zone, tank) do
    case Instance.get_creature(zone, tank) do
      {:ok, %{ai: %{state: state}}} -> state == :dead
      %{ai: %{state: state}} -> state == :dead
    end
  end

  # The texts of the story panels among `packets`, in order.
  defp panels(packets) do
    for {:server_story_panel_custom_show, payload} <- packets do
      {:ok, text, _} = payload |> PacketReader.new() |> PacketReader.read_uint32()
      text
    end
  end

  # Is `unit` in use for the client, by the ServerUnitInUse among `packets`, in order?
  defp in_use(packets, unit) do
    for {:server_unit_in_use, payload} <- packets,
        r = PacketReader.new(payload),
        {:ok, ^unit, r} <- [PacketReader.read_uint32(r)] do
      {:ok, in_use, _} = PacketReader.read_bits(r, 1)
      in_use == 1
    end
  end

  # Wait for the ServerUnitInUse that frees `unit`; the one that marked it may still be on its way.
  defp await_free(unit) do
    packet = {:server_unit_in_use, await_packet(:server_unit_in_use, 15_000)}
    if in_use([packet], unit) == [false], do: :ok, else: await_free(unit)
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, payload} <- packets do
      r = PacketReader.new(payload)
      {:ok, cast_id, r} = PacketReader.read_uint32(r)
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {spell4_id, result, cast_id}
    end
  end

  test "from where the report was filed the tank blows up 3 s after the use, with a countdown, and counts to 2/2",
       %{
         zone: zone,
         tanks: tanks
       } do
    player = enter_with_quest(zone, @reported, [1, 0])
    tank = tanks[@tank_at]
    _ = collect_packets(300)
    press(zone, player, @reported, @tank_at, tank)

    # (the bar is 1 s: the row's, not the spell's 2 s)
    early = collect_packets_for(3_300)
    refute dead?(zone, tank)
    assert objectives(player) == [1, 0]
    late = collect_packets_for(1_700)
    assert dead?(zone, tank)
    assert objectives(player) == [2, 0]
    assert panels(early ++ late) == [106_576, 106_578, 106_579]

    # (the client takes the prompt and the highlight away; that a wreck is not handed back: sabotaged_tanks_test.exs)
    assert in_use(early ++ late, tank) == [true]
  end

  test "from the edge of the 15 m of the row it works, from beyond the player is told", %{
    zone: zone,
    tanks: tanks
  } do
    tank = tanks[@far_tank]
    far = away(@far_tank, 26.0)
    player = enter_with_quest(zone, far)
    _ = collect_packets(300)
    press(zone, player, far, @far_tank, tank)
    packets = collect_packets_for(4_800)
    refute dead?(zone, tank)
    assert {@sabotage, @too_far, 0} in cast_results(packets)
    assert panels(packets) == []

    edge = away(@far_tank, 14.9)
    press(zone, player, edge, @far_tank, tank, 8)
    _ = collect_packets_for(4_800)
    assert dead?(zone, tank)
    assert objectives(player) == [1, 0]
  end

  @tag :terrain
  test "the blast comes also when the player has run behind a rise, and a tank does not deflect it",
       %{zone: zone, tanks: tanks} do
    tank = tanks[@covered_tank]

    # It would deflect every hit.
    :ok =
      Instance.update_creature(zone, tank, fn c ->
        %{c | entity: Map.put(c.entity, :properties, %{101 => 1.0})}
      end)

    at = away(@covered_tank, 8.0, 90)
    player = enter_with_quest(zone, at)
    _ = collect_packets(300)
    press(zone, player, at, @covered_tank, tank)
    _ = collect_packets_for(1_300)
    {x, _, z} = away(@covered_tank, 25.0, 90)
    [ground] = Terrain.heights(Terrain.map_name(870), [{x, z}])
    behind = {x, ground, z}
    refute BezgelorWorld.Sight.clear?(870, behind, @covered_tank)
    Instance.player_moved(zone, player.guid, behind, {0.0, 0.0, 0.0})
    _ = collect_packets_for(3_500)
    assert dead?(zone, tank)
    assert objectives(player) == [1, 0]
  end

  test "a second player at a charged tank is told so, and takes nothing from the first", %{
    zone: zone,
    tanks: tanks
  } do
    at = @shared_tank
    tank = tanks[at]
    first = enter_with_quest(zone, away(at, 5.0))
    second = enter_with_quest(zone, away(at, 5.0, 180))
    _ = collect_packets(300)
    press(zone, first, away(at, 5.0), at, tank)
    await_packet(:server_story_panel_custom_show, 4_000)

    # Both press again while the charge is on it.
    press(zone, second, away(at, 5.0, 180), at, tank, 9)
    press(zone, first, away(at, 5.0), at, tank, 10)
    packets = collect_packets_for(4_500)
    assert {@sabotage, @not_useable, 9} in cast_results(packets)
    assert length(panels(packets)) == 2
    assert dead?(zone, tank)
    assert objectives(first) == [1, 0]
    assert objectives(second) == [0, 0]
  end

  test "a tank whose user leaves the zone in the 3 s can be used again", %{
    zone: zone,
    tanks: tanks
  } do
    at = @left_tank
    tank = tanks[at]
    first = enter_with_quest(zone, away(at, 5.0))
    second = enter_with_quest(zone, away(at, 5.0, 180))
    _ = collect_packets(300)
    press(zone, first, away(at, 5.0), at, tank)
    await_packet(:server_story_panel_custom_show, 4_000)
    Instance.leave(zone, first.guid)
    # (busy for 5 s, `Spell.UnitEffects.default_busy_ms/0`)
    await_free(tank)
    refute dead?(zone, tank)

    press(zone, second, away(at, 5.0, 180), at, tank, 8)
    _ = collect_packets_for(4_800)
    assert dead?(zone, tank)
    assert objectives(second) == [1, 0]
  end

  test "every other tank of the station is destroyed by the first use from 13 m", %{
    zone: zone,
    tanks: tanks
  } do
    others = Map.drop(tanks, [@tank_at, @covered_tank, @far_tank, @shared_tank, @left_tank])
    assert map_size(others) == 4

    players =
      for {{at, tank}, i} <- Enum.with_index(others) do
        from = away(at, 13.0, i * 40)
        player = enter_with_quest(zone, from)
        press(zone, player, from, at, tank)
        {player, tank, at}
      end

    _ = collect_packets_for(5_500)

    for {player, tank, at} <- players do
      assert dead?(zone, tank), "the tank at #{inspect(at)} stands"
      assert objectives(player) == [1, 0], "the tank at #{inspect(at)} did not count"
    end
  end
end
