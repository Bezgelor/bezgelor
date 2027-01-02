defmodule BezgelorWorld.Matching.OutpostM13ShardsTest do
  @moduledoc """
  Outpost M-13's cargo hold in a real zone instance (ScriptCase): the
  Accelerite Shards lie on the floor, Novaburn marauders come in at the west
  and east exits, take a shard (Spell4 30191) and run for an exit with it; a
  thief killed on the way drops its shard (`BezgelorWorld.Scripts.OutpostM13Shards`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.{OutpostM13, OutpostM13Shards}

  @shard 23_451
  @thieves [23_453, 23_454]

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp m13_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, OutpostM13, nil},
          {:map, :all, OutpostM13Shards, nil},
          {:public_event, [108], OutpostM13.Event, nil}
        ]
      )

  defp everywhere(zone, creature_id), do: creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)

  defp thieves(zone), do: Enum.flat_map(@thieves, &everywhere(zone, &1))

  defp shards_state(zone) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == OutpostM13Shards))
    with {:ok, state} <- Instance.scripts(zone, {:state, id}), do: state
  end

  # Why a step did not come: the script's instance (its timers, errors, whether it is disabled), its state,
  # and its last actions with their age.
  defp diagnosis(zone) do
    now = System.system_time(:millisecond)
    instance = Enum.find(script_list(zone), &(&1.module == OutpostM13Shards))
    log = for e <- Enum.take(Enum.filter(Instance.scripts(zone, :log), &(&1.name == instance.name)), 25), do: {now - e.at, e.action}

    "instance #{inspect(Map.drop(instance, [:state]))}; errors #{inspect(script_errors(zone), limit: 5)}; " <>
      "state #{inspect(shards_state(zone), limit: :infinity)}; last actions (ms ago) #{inspect(log, limit: :infinity)}"
  end

  defp carrier(zone) do
    case shards_state(zone) do
      %{thieves: thieves} -> Enum.find_value(thieves, fn {guid, t} -> if t.state == :carrying, do: guid end)
      _ -> nil
    end
  end

  # Into the hold: objective 253 opens, the shards are spawned (phase 1).
  defp to_the_hold(zone) do
    conn = connection()
    _player = enter(zone, conn, position: wl(16_970), id: 7_701, health: 100_000_000)
    assert eventually(fn -> public_events(zone)[108] end, 3_000)
    assert :ok = activity(zone, {:advance, 108, 1441, 1})
    assert eventually(fn -> objective_active?(zone, 1442) end, 10_000)
    Instance.player_moved(zone, player_guid(7_701), wl(33_115), {0.0, 0.0, 0.0})
    assert eventually(fn -> objective_active?(zone, 253) end, 10_000)
    assert eventually(fn -> length(everywhere(zone, @shard)) == 17 end, 10_000)
    # The tracker shows "(Optional) [17 remaining] Defend the Accelerite Shards" (retail).
    assert eventually(fn -> defend_count(zone) == 17 end, 3_000), "252 counts #{inspect(defend_count(zone))}"
  end

  defp defend_count(zone) do
    case public_events(zone)[108] do
      nil -> nil
      e -> Enum.find_value(e.objective_states, &(&1.id == 252 && &1.count))
    end
  end

  defp objective_active?(zone, id) do
    case public_events(zone)[108] do
      nil -> false
      e -> Enum.any?(e.objective_states, &(&1.id == id and &1.status == :active))
    end
  end

  # Owner's T1-X-M13-DOOR: "crystals are floating 4m off the ground". A shard is created without the Walk bit the
  # client sets a unit down on the terrain with (`keep_height`, as the Exit Panel): the hold's floor is a ship's
  # deck the client's terrain lookup does not find, so it put them about 4 m up instead.
  test "the shards are created at their own height, in the hold and where a thief drops one" do
    zone = m13_zone()
    to_the_hold(zone)

    shards = everywhere(zone, @shard)
    assert length(shards) == 17

    for shard <- shards do
      create = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(shard)
      assert create.initial_commands == :explicit, "a shard at #{inspect(shard.entity.position)} is set down by the client"
      # ... at the hold's floor (-942.5 to -943.1 measured in the client), not lifted on the way
      {_, y, _} = create.position
      assert_in_delta y, -942.9, 0.5
    end

    # A killed thief's shard is created the same way.
    guid = eventually(fn -> carrier(zone) end, 45_000) || flunk("nobody took a shard")
    on_floor = MapSet.new(everywhere(zone, @shard), & &1.entity.guid)
    damage(zone, guid, player_guid(7_701), 100_000_000)
    assert eventually(fn -> Enum.any?(everywhere(zone, @shard), &(&1.entity.guid not in on_floor)) end, 5_000)

    for shard <- everywhere(zone, @shard), shard.entity.guid not in on_floor do
      assert BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(shard).initial_commands == :explicit
    end
  end

  test "the gold medal's timer (4702) runs from the hold on, with the shards' script loaded" do
    zone = m13_zone()
    to_the_hold(zone)
    assert objective_active?(zone, 4702)
    Process.sleep(3_000)
    assert objective_active?(zone, 4702)

    # ... and the player was told: an ObjectiveUpdate (id 15 bits, then the status u32: 1 Active) for it.
    updates = for {:sent, :server_public_event_objective_update, data, _} <- drain(), do: data

    assert Enum.any?(updates, fn data ->
             bits = :binary.decode_unsigned(data, :little)
             Bitwise.band(bits, 0x7FFF) == 4702 and Bitwise.band(Bitwise.bsr(bits, 15), 0xFFFFFFFF) == 1
           end),
           "no active ObjectiveUpdate for 4702 reached the player (#{length(updates)} updates)"
  end

  defp drain(acc \\ []) do
    receive do
      msg -> drain([msg | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "two marauders come in at each of the west and east exits when the hold opens" do
    zone = m13_zone()
    to_the_hold(zone)

    assert eventually(fn -> length(thieves(zone)) == 4 end, 3_000), "not four marauders at the opening: #{length(thieves(zone))}"
    [west, east] = OutpostM13Shards.entries()
    near = fn at -> Enum.count(thieves(zone), &(BezgelorWorld.Script.Context.distance(&1.entity.position, at) < 10.0)) end
    assert near.(west) == 2 and near.(east) == 2
    # They come for the shards, not for the group: sent at it, they ran straight through the walls.
    refute Enum.any?(actions(zone), &match?({_, {:spawn, k, _, %{aggro: true}}} when k in @thieves, &1))
    # (the first pair after 16 to 24 s; nobody at the lower exit, Rorgh's door)
    Process.sleep(2_000)
    assert length(thieves(zone)) == 4
  end

  test "the twelfth kill sends the marauders away and brings Rorgh up into the hold" do
    zone = m13_zone()
    to_the_hold(zone)
    assert eventually(fn -> length(thieves(zone)) == 4 end, 3_000)

    assert :ok = activity(zone, {:advance, 108, 253, 12})
    assert eventually(fn -> Enum.all?(thieves(zone), &(&1.entity.health == 0)) or thieves(zone) == [] end, 3_000)
    assert eventually(fn -> creatures_of(zone, 23_455, {0.0, 0.0, 0.0}, 100_000.0) != [] end, 5_000), "Rorgh did not come in"
    # Up the lower corridor first (its first bend), not straight through the air.
    assert_action(zone, {:move_to, {:creature_id, 23_455}, {9783.0, -945.0, 5160.0}, _}, 3_000)

    # Rorgh down: "Defend the Accelerite Shards" is done, with the count it had.
    assert eventually(fn -> objective_active?(zone, 254) end, 5_000)
    assert :ok = activity(zone, {:advance, 108, 254, 1})
    assert eventually(fn -> Enum.any?(public_events(zone)[108].objective_states, &(&1.id == 252 and &1.status == :succeeded)) end, 3_000)
    assert defend_count(zone) == 17
  end

  test "every way runs from its exit to the hold's floor" do
    for {exit, [first | _] = route} <- OutpostM13Shards.routes() do
      assert first == exit
      {_, y, _} = List.last(route)
      assert_in_delta y, -942.0, 0.6
    end
  end

  test "a marauder takes a shard and carries it off; killed, it drops the shard where it fell" do
    zone = m13_zone()
    to_the_hold(zone)

    # The theft: 30191 cast at a shard, which leaves the floor.
    assert_action(zone, {:cast, _, 30_191, _}, 40_000)
    # (at most 16: a second thief may take one in the same moment)
    assert eventually(fn -> length(everywhere(zone, @shard)) <= 16 end, 5_000),
           "the shard is still on the floor: #{diagnosis(zone)}"

    guid = eventually(fn -> carrier(zone) end, 5_000) || flunk("nobody carries the shard: #{inspect(shards_state(zone))}")

    # Killed on its way out: the shard is back on the floor, where the thief was. (Not counted against the 17: the
    # other marauders go on stealing meanwhile, and with four in the hold one may take a shard in the same seconds.)
    thief = Enum.find(thieves(zone), &(&1.entity.guid == guid)).entity
    on_floor = MapSet.new(everywhere(zone, @shard), & &1.entity.guid)
    damage(zone, guid, player_guid(7_701), 100_000_000)

    # A new shard, within 5 m of where the thief was.
    near_corpse = fn ->
      Enum.any?(everywhere(zone, @shard), fn shard ->
        shard.entity.guid not in on_floor and
          BezgelorWorld.Script.Context.distance(shard.entity.position, thief.position) < 5.0
      end)
    end

    assert eventually(near_corpse, 5_000), "the shard did not fall: #{diagnosis(zone)}"
  end

  # Issue #5049: a run stood still at eight kills. A marauder that gave up a fight got its next order while it still
  # ran home, lost it there and stood at its exit for good; with eight of them about, no more came in.
  test "marauders that gave up a fight go for the shards again" do
    zone = m13_zone()
    to_the_hold(zone)
    player = player_guid(7_701)

    assert eventually(fn -> length(thieves(zone)) == 4 end, 3_000)
    assert eventually(fn -> map_size(shards_state(zone).thieves) == 4 end, 3_000)
    hit = for %{entity: %{guid: guid}} <- thieves(zone), do: guid

    for guid <- hit, do: damage(zone, guid, player, 1)
    assert eventually(fn -> Enum.all?(hit, &(ai_state(zone, &1) == :combat)) end, 3_000)

    # The group goes back to the bridge, out of their reach: they give up.
    Instance.player_moved(zone, player, wl(16_970), {0.0, 0.0, 0.0})
    assert eventually(fn -> Enum.all?(hit, &(ai_state(zone, &1) not in [:combat, :evade])) end, 30_000)

    # Each of them takes a shard after all.
    Process.put(:left, hit)

    all_took_one = fn ->
      at_it = for {guid, %{state: state}} <- shards_state(zone).thieves, state in [:stealing, :carrying], do: guid
      Process.put(:left, Process.get(:left) -- at_it)
      Process.get(:left) == []
    end

    assert eventually(all_took_one, 60_000), "#{inspect(Process.get(:left))} took no shard: #{diagnosis(zone)}"
  end

  test "with no shard left, a marauder that gave up a fight attacks the group again" do
    zone = m13_zone()
    to_the_hold(zone)
    player = player_guid(7_701)

    assert eventually(fn -> length(thieves(zone)) == 4 end, 3_000)
    [%{entity: %{guid: guid}} | _] = thieves(zone)

    for shard <- everywhere(zone, @shard),
        do: Instance.update_creature(zone, shard.entity.guid, &Map.put(&1, :despawned, true))

    damage(zone, guid, player, 1)
    assert eventually(fn -> ai_state(zone, guid) == :combat end, 3_000)
    Instance.player_moved(zone, player, wl(16_970), {0.0, 0.0, 0.0})
    assert eventually(fn -> ai_state(zone, guid) != :combat end, 30_000)

    Instance.player_moved(zone, player, wl(33_115), {0.0, 0.0, 0.0})
    assert eventually(fn -> ai_state(zone, guid) == :combat end, 30_000), "it stands about: #{diagnosis(zone)}"
  end

  defp ai_state(zone, guid) do
    case Enum.find(thieves(zone), &(&1.entity.guid == guid)) do
      %{ai: %{state: state}} -> state
      nil -> nil
    end
  end

  test "a marauder that reaches an exit with its shard vanishes with it" do
    zone = m13_zone()
    to_the_hold(zone)

    guid = eventually(fn -> carrier(zone) end, 45_000) || flunk("nobody took a shard")
    # From the shards to the nearest exit is about 80 m at 4.2 m/s.
    assert eventually(fn -> not Enum.any?(thieves(zone), &(&1.entity.guid == guid)) end, 45_000),
           "the carrier is still in the hold"

    assert %{lost: lost} = shards_state(zone)
    assert lost >= 1
    assert defend_count(zone) == 17 - lost
    # One shard of 17 lost: the optional objective holds until the last one is gone.
    assert objective_active?(zone, 252)
  end
end
