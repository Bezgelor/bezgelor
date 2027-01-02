defmodule BezgelorWorld.Zone.DiscoveriesTest do
  @moduledoc """
  Production report 12 (bez-wb66): "Interacting with a discovery does nothing". Uncovering a
  discovery indicator turns up a Discovery Stash (`BezgelorWorld.Zone.Discoveries`); the player opens
  it for the loot, and it goes. Players reported a chest that stayed and could not be opened, the loot
  having dropped when the indicator was used.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorCore.Entity
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Creatures, Discoveries, Instance}

  # The Tier 2 indicator (Creature2 11255) of Northern Wilds 3.6 m from where report 12 was filed.
  @indicator {4421.6, -740.1295, -5468.103}
  @beside {4420.3, -740.7, -5471.4}
  # Within reach of the stash's "Opening Chest" (Spell4 83883, 2 m).
  @at_hand {4421.0, -740.13, -5468.6}
  @opening_chest 83_883
  # "Uncovering Tier 2 Discovery".
  @uncovering_tier2 83_956
  # The Discovery Stash a level 5 player turns up (Levels 06-09).
  @stash 72_341
  @tier1 11_254
  @tier2 11_255
  @tier4 11_257
  # "Uncovering Discovery", Tier 1's and Tier 4's.
  @uncovering 7105
  @explorer 3
  @soldier 0
  @collectable_unit 8

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 426, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp stashes(zone), do: creatures_of(zone, @stash, @indicator, 1.0)

  defp uncover(zone, guid) do
    assert [%{entity: %{guid: unit}} | _] = creatures_of(zone, @tier2, @indicator, 1.0)
    Instance.activate_unit(zone, guid, unit)
    unit
  end

  # The stash's unit id, once it has appeared (the uncovering is a 2 s cast).
  defp await_stash(zone) do
    assert [%{entity: %{guid: stash}}] =
             eventually(fn -> if (s = stashes(zone)) != [], do: s end, 5_000) || []

    stash
  end

  # A connection whose packets go nowhere: a player whose packets the test does not read.
  defp quiet_connection, do: connection(spawn_link(fn -> Process.sleep(:infinity) end))

  defp ops(packets), do: for({op, _} <- packets, do: op)

  # The path XP gained with each ServerPathUpdateXP among `packets`, for a path that had none (each has the total).
  defp path_xp_gains(packets) do
    totals = for {:server_path_update_xp, <<total::little-32>>} <- packets, do: total
    Enum.zip_with([totals, [0 | totals]], fn [total, before] -> total - before end)
  end

  defp created?({:server_entity_create, <<unit::little-32, _::bits>>}, guid), do: unit == guid
  defp created?(_packet, _guid), do: false

  # The Spell4 ids of the ServerSpellStarts among `packets` (cast id 32 bits, then the id, 18).
  defp spell_starts(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
      spell4_id
    end
  end

  # The units of the ServerEntityCreates the view sent this process (`CreatureView.maybe_sync/1`).
  defp sent_creates do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_create, <<unit::little-32, _::bits>>}} ->
        [unit | sent_creates()]

      {:"$gen_cast", {:send_packet, _, _}} ->
        sent_creates()
    after
      50 -> []
    end
  end

  test "uncovering a discovery turns up a Discovery Stash at it, the loot inside, and an Explorer's path XP",
       %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)

    uncover(zone, guid)

    # The uncovering is a 2 s cast.
    assert eventually(fn -> stashes(zone) != [] end, 5_000)
    ops = ops(collect_packets(1_000))
    assert :server_path_update_xp in ops
    # The loot waits in the stash until the player opens it.
    refute :server_loot_notify in ops

    # A CollectableUnit, as the retail Secret Stashes of the same model were sent: the client
    # offers it and casts its "Opening Chest".
    assert [%{spawn_def: %{entity_type: @collectable_unit}}] = stashes(zone)
  end

  test "opening the stash drops the player's loot, and the stash goes", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @at_hand,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    uncover(zone, guid)
    stash = await_stash(zone)
    collect_packets(500)

    # "Opening Chest" is a 2 s cast.
    Instance.activate_unit(zone, guid, stash)
    await_spell_start(@opening_chest)
    assert eventually(fn -> stashes(zone) == [] end, 5_000)
    assert :server_loot_notify in ops(collect_packets(1_000))
  end

  test "a stash opens for the player who uncovered it, not for another", %{id: id, zone: zone} do
    owner =
      enter(zone, quiet_connection(),
        id: id,
        position: @at_hand,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    other =
      enter(zone, connection(),
        id: id + 1,
        position: @at_hand,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    uncover(zone, owner)
    stash = await_stash(zone)
    collect_packets(500)

    # The other player's "Opening Chest" goes through, and gives nothing.
    Instance.activate_unit(zone, other, stash)
    await_spell_start(@opening_chest)
    ops = ops(collect_packets_for(4_000))
    assert :server_spell_go in ops
    refute :server_loot_notify in ops
    assert [%{entity: %{guid: ^stash}}] = stashes(zone)
  end

  test "a stash shows only to the player who uncovered it",
       %{id: id, zone: {world_id, instance_id} = zone} do
    owner =
      enter(zone, quiet_connection(),
        id: id,
        position: @at_hand,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    other =
      enter(zone, connection(),
        id: id + 1,
        position: @at_hand,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    uncover(zone, owner)
    stash = await_stash(zone)

    # The other player beside it is not sent it. It stood for everyone, and only its owner could
    # open it.
    refute Enum.any?(collect_packets(500), &created?(&1, stash))

    # Nor does it come into the view of a player who enters the zone, or walks up, while it stands:
    # the view leaves it out for everyone but its owner.
    late = player_guid(id + 2)
    session = fn guid -> %{entity_guid: guid, instance_id: instance_id} end

    entering = fn guid ->
      {packets, _} = CreatureView.enter_world(session.(guid), world_id, @at_hand)
      Enum.any?(packets, &created?(&1, stash))
    end

    walking_up = fn guid ->
      CreatureView.clear(%{})

      CreatureView.maybe_sync(%{
        session_data:
          Map.merge(session.(guid), %{
            world_id: world_id,
            entity: %Entity{guid: guid, type: :player, position: @at_hand}
          })
      })

      Enum.any?(sent_creates(), &(&1 == stash))
    end

    refute entering.(other)
    refute entering.(late)
    assert entering.(owner)
    refute walking_up.(other)
    refute walking_up.(late)
    assert walking_up.(owner)
    CreatureView.clear(%{})
  end

  test "a player uncovers an indicator once", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)

    unit = uncover(zone, guid)
    assert eventually(fn -> stashes(zone) != [] end, 5_000)
    collect_packets(500)

    # Again, if the indicator is still there: no second stash.
    if creatures_of(zone, @tier2, @indicator, 1.0) != [],
      do: Instance.activate_unit(zone, guid, unit)

    collect_packets_for(3_000)
    assert length(stashes(zone)) == 1
  end

  test "the uncovered indicator leaves the player's view for good, and pressing it again casts nothing",
       %{id: id, zone: {world_id, instance_id} = zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)
    unit = uncover(zone, guid)
    await_stash(zone)

    # Out of the player's view as the stash appears: it stood over the stash and took the clicks
    # meant for it (Tiers 1, 3 and 4 never go of themselves; Tier 2 goes 6 s later).
    assert_receive {:connection_message, {:hide_creature, ^unit}}, 1_000
    assert unit in Instance.hidden_units(zone, guid)

    # A press that still reaches the server casts nothing: the uncovering spell's own
    # PathXpModify gave 1 path XP for each cast, again and again.
    collect_packets(200)
    Instance.activate_unit(zone, guid, unit)
    packets = collect_packets_for(3_000)
    refute @uncovering_tier2 in spell_starts(packets)
    refute :server_path_update_xp in ops(packets)

    # It stays out of view when the zone looks at the player's spent units again, and so while it
    # is away (Tier 2 despawns itself 6 s after the uncovering): a look then brought it back
    # into view when it respawned.
    instance = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    send(instance, {:recheck_hidden, guid})
    refute_receive {:connection_message, {:unhide_creature, ^unit}}, 500
    assert eventually(fn -> creatures_of(zone, @tier2, @indicator, 1.0) == [] end, 10_000)
    send(instance, {:recheck_hidden, guid})
    refute_receive {:connection_message, {:unhide_creature, ^unit}}, 500
    assert unit in Instance.hidden_units(zone, guid)

    # Nor does its respawn: the zone sent the respawned unit to every player in range.
    collect_packets(200)
    send(instance, {:respawn_creature, unit})
    assert eventually(fn -> creatures_of(zone, @tier2, @indicator, 1.0) != [] end, 5_000)
    refute Enum.any?(collect_packets(1_000), &created?(&1, unit))
  end

  test "an uncovered indicator stays spent when the player logs out and comes back",
       %{id: id, zone: zone} do
    guid =
      enter(zone, quiet_connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @explorer],
        health: 10_000
      )

    unit = uncover(zone, guid)
    await_stash(zone)

    # A new session of the same character: the indicator is out of their view from the start, and
    # their press turns up no second stash and no path XP (a logout gave both at once).
    Instance.leave(zone, guid)
    collect_packets(200)

    ^guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @explorer],
        health: 10_000
      )

    assert unit in Instance.hidden_units(zone, guid)
    collect_packets(200)
    Instance.activate_unit(zone, guid, unit)
    packets = collect_packets_for(3_000)
    refute @uncovering_tier2 in spell_starts(packets)
    refute :server_path_update_xp in ops(packets)
    assert length(stashes(zone)) == 1
  end

  # GitHub #936: a Tier 1 and a Tier 2 at the exact same point, as at the Crowe Family Homestead. Each
  # was a discovery of its own: a second stash and path XP a second time for one spot.
  # The spot gives its higher tier whichever is pressed: 4 of the 14 pair a Tier 1 with a Tier 4.
  for {first, second, spell} <- [
        {@tier1, @tier2, @uncovering_tier2},
        {@tier2, @tier1, @uncovering},
        {@tier1, @tier4, @uncovering},
        {@tier4, @tier1, @uncovering}
      ] do
    test "two indicators at one spot are one discovery: uncovering #{first} spends #{second} too, and gives the higher tier",
         %{id: id} do
      {world_id, instance_id} = zone = start_zone()
      at = {100.0, 0.0, 100.0}
      indicator = &spawn_creature(world_id, &2, creature_id: &1, faction: 219)
      pressed = indicator.(unquote(first), at)
      twin = indicator.(unquote(second), at)
      # Another spot, 5 m on.
      apart = indicator.(unquote(second), {105.0, 0.0, 100.0})
      stashes = fn -> creatures_of(zone, @stash, at, 50.0) end

      opts = [
        id: id,
        position: {102.0, 0.0, 100.0},
        character: [level: 5, active_path: @explorer],
        health: 10_000
      ]

      guid = enter(zone, connection(), opts)
      collect_packets(200)

      Instance.activate_unit(zone, guid, pressed)
      assert eventually(fn -> length(stashes.()) == 1 end, 5_000)

      # Both leave the player's view as the stash appears; the other spot's stays.
      hidden = Instance.hidden_units(zone, guid)
      assert pressed in hidden
      assert twin in hidden
      refute apart in hidden

      # The stash and the path XP are the higher tier's (the spell's own PathXpModify gives 1 more).
      top = max(Discoveries.tier(unquote(first)), Discoveries.tier(unquote(second)))
      %{discovery_stashes: record} = :sys.get_state(Instance.via_tuple(world_id, instance_id))
      assert [%{owner: ^guid, tier: ^top}] = Map.values(record)
      gains = path_xp_gains(collect_packets(1_000))
      assert Discoveries.path_xp(top) in gains
      assert Enum.sum(gains) <= Discoveries.path_xp(top) + 1

      # A press on the second that still reaches the server casts nothing, and gives nothing.
      Instance.activate_unit(zone, guid, twin)
      packets = collect_packets(3_000)
      refute unquote(spell) in spell_starts(packets)
      refute :server_path_update_xp in ops(packets)
      assert length(stashes.()) == 1

      # The other spot is a discovery of its own.
      Instance.activate_unit(zone, guid, apart)
      assert eventually(fn -> length(stashes.()) == 2 end, 5_000)
    end
  end

  test "an indicator that is away when its twin is uncovered is spent too when it is back", %{
    id: id
  } do
    {world_id, instance_id} = zone = start_zone()
    at = {100.0, 0.0, 100.0}
    pressed = spawn_creature(world_id, at, creature_id: @tier1, faction: 219)
    twin = spawn_creature(world_id, at, creature_id: @tier2, faction: 219)
    instance = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

    # Uncovered by another player a moment ago: it despawned itself (its spell's DespawnUnit).
    :sys.replace_state(
      instance,
      &%{&1 | zone_creatures: Creatures.despawn_unit(&1.zone_creatures, twin)}
    )

    guid =
      enter(zone, connection(),
        id: id,
        position: {102.0, 0.0, 100.0},
        character: [level: 5, active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)
    Instance.activate_unit(zone, guid, pressed)
    assert eventually(fn -> creatures_of(zone, @stash, at, 1.0) != [] end, 5_000)
    collect_packets(500)

    send(instance, {:respawn_creature, twin})
    assert eventually(fn -> creatures_of(zone, @tier2, at, 1.0) != [] end, 5_000)
    refute Enum.any?(collect_packets(1_000), &created?(&1, twin))
    assert twin in Instance.hidden_units(zone, guid)
  end

  test "the captured indicators either share their exact position or are far apart" do
    at = fn
      [x, y, z] -> {x, y, z}
      {_, _, _} = position -> position
    end

    for {world_id, pairs} <- [{22, 11}, {51, 2}, {1061, 1}] do
      {:ok, defs, _} = Creatures.world_spawn_defs(world_id)
      places = for d <- defs, d.creature_id in Discoveries.indicators(), do: at.(d.position)

      near =
        for {a, i} <- Enum.with_index(places),
            {b, j} <- Enum.with_index(places),
            i < j,
            BezgelorCore.AI.distance(a, b) < 30.0,
            do: {a, b}

      assert length(near) == pairs, "world #{world_id}: #{inspect(near)}"
      assert Enum.all?(near, fn {a, b} -> a == b and Discoveries.same_spot?(a, b) end)
    end

    refute Discoveries.same_spot?({0.0, 0.0, 0.0}, {1.1, 0.0, 0.0})
  end

  test "an uncovered indicator is spent for an hour" do
    uncovered = Discoveries.uncover(%{}, 7, 1_000)
    assert Discoveries.uncovered?(uncovered, 7, 1_000 + 3_599_999)
    refute Discoveries.uncovered?(uncovered, 7, 1_000 + 3_600_000)
    refute Discoveries.uncovered?(uncovered, 8, 1_000)
    refute Discoveries.uncovered?(nil, 7, 1_000)
    assert Discoveries.left_ms(uncovered, 7, 1_000 + 600_000) == 3_000_000
    # A later uncovering drops the ones whose hour is up.
    assert Discoveries.uncover(uncovered, 8, 1_000 + 3_600_000) == %{8 => 1_000 + 7_200_000}
    # The indicators of one spot, together.
    assert Discoveries.uncover(nil, [7, 8], 0) == %{7 => 3_600_000, 8 => 3_600_000}
    assert Discoveries.spent_ms() == 3_600_000
  end

  test "the zone's record of uncovered indicators keeps only what is still spent" do
    by_player = %{1 => %{7 => 2_000, 8 => 500}, 2 => %{9 => 900}}
    # A player whose hours are all up has no place in it.
    assert Discoveries.prune(by_player, 1_000) == %{1 => %{7 => 2_000}}
    assert Discoveries.prune(nil, 1_000) == %{}
  end

  test "an uncovering drops from the zone's record what is no longer spent, for every player",
       %{id: id, zone: {world_id, instance_id} = zone} do
    instance = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    # A player gone since, whose hour is up: their entry stayed for as long as the zone ran.
    gone = player_guid(id + 1)
    up = System.monotonic_time(:millisecond) - 1
    :sys.replace_state(instance, &Map.put(&1, :uncovered_discoveries, %{gone => %{1 => up}}))

    guid =
      enter(zone, quiet_connection(),
        id: id,
        position: @beside,
        character: [level: 5, active_path: @soldier],
        health: 10_000
      )

    unit = uncover(zone, guid)
    await_stash(zone)

    assert %{^guid => %{^unit => _}} = record = :sys.get_state(instance).uncovered_discoveries
    assert Map.keys(record) == [guid]
  end

  test "the stash by the player's level, its loot profile and the designed values" do
    assert Discoveries.tier(11_254) == 1 and Discoveries.tier(11_257) == 4 and
             Discoveries.tier(1) == nil

    # Discovery Stash - Discovery - Micro Loot - Levels 06-09 (72341), 09-12 (72342), 14-16 (72343),
    # 46-48 (72348), 50-50 (72350); bands share their ends and the higher one takes it; a level
    # between bands or below the first takes the nearest.
    assert Discoveries.stash(5) == @stash
    assert Discoveries.stash(7) == 72_341
    assert Discoveries.stash(9) == 72_342
    assert Discoveries.stash(10) == 72_342
    assert Discoveries.stash(15) == 72_343
    assert Discoveries.stash(47) == 72_348
    assert Discoveries.stash(50) == 72_350
    assert Discoveries.stash(1) == 72_341
    assert Discoveries.stash(13) in [72_342, 72_343]
    assert Discoveries.stash?(72_346) and not Discoveries.stash?(18_021)

    assert BezgelorWorld.Loot.Profile.lootable?(Discoveries.profile(1, 5))
    assert Discoveries.profile(1, 5).rank == :challenger
    assert Discoveries.profile(2, 5).rank == :superior
    assert Discoveries.chest_ms() == 120_000
    assert Discoveries.path_xp(2) == 200
    assert Discoveries.roll(2, 10, 1) |> Enum.any?(&(&1.kind == :cash))
  end
end
