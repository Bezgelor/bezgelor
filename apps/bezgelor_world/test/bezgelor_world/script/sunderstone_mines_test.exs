defmodule BezgelorWorld.Script.SunderstoneMinesTest do
  @moduledoc """
  GitHub #1139: "Demolitions Disposal" (5450, Sunderstone Hold, Whitevale), objective 8025 "Disarm
  Sunderstone Proximity Mines" (8 of TargetGroup 5274 = Creature2 23151). The mines never went off. The mines are
  the captured ones of world 51; each is disarmed with its activate spell 34512.

  A mine now arms when a Dominion player comes within 1.5 m (a red circle for 2 s, the picture of 34072) and then goes off
  (Sunderstone Mine Explosion 29856, 5 m, 30% of the maximum health before armor). It is disarmed from 3 m in 2 s
  (Creature2 activateSpellCastTime), and its fuse stands still meanwhile (`Zone.Hazards`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{EntityId, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 120_000

  @mine 23_151
  @arming 34_072
  @blast 29_856
  @health 1_000
  # Two mines 4.9 m apart, and a point within 5 m of both.
  @pair [{2332.992, -999.577, -200.9148}, {2337.443, -997.9477, -202.2423}]
  @between {2335.2, -998.7, -201.6}
  # The eight mines nearest to where the report was made; the nearest two are 7 m apart.
  @mines [
    {2119.104, -997.3429, -401.0345},
    {2114.132, -997.2179, -395.8401},
    {2124.704, -997.4828, -414.4811},
    {2111.865, -996.9679, -389.1431},
    {2111.289, -996.9906, -382.42},
    {2134.536, -997.151, -419.8385},
    {2137.174, -996.6915, -426.1515},
    {2143.669, -995.9313, -427.2503}
  ]

  setup do
    id = 64_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 5450, state: 1, flags: 2, objectives: [0], reset: nil})

    scripts =
      for {module, args} <- Registry.lookup(:creature, @mine),
          do: {:creature, [@mine], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 997_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: beside(hd(@mines), 12.0),
        character: [faction_id: 166, level: 23],
        health: @health,
        luck: false
      )

    {:ok, id: id, zone: zone, conn: conn, guid: guid, full: full_bar(zone, guid)}
  end

  # The bar the zone gave the player on entry: `Instance.enter` recalculates its maximum from its properties and fills it
  # (zone/instance.ex). `@health` is only what the entry asks for. Each check below compares against this number.
  defp full_bar(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    assert entity.health == entity.max_health,
           "entered at #{entity.health} of #{entity.max_health}"

    assert entity.max_health > 0, "entered with no maximum health"
    entity.max_health
  end

  defp beside({x, y, z}, distance), do: {x + distance, y, z}

  defp mine_at(zone, conn, at) do
    [%{entity: %{guid: mine}} | _] = creatures_of(zone, @mine, at, 1.0)
    BezgelorWorld.CreatureViewers.add(mine, conn)
    mine
  end

  defp walk_to(zone, guid, mine, distance) do
    near = beside(mine, distance)
    Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, mine), 0.0, 0.0})
  end

  defp counted(id), do: hd(MemoryStore.dump(id).quests[5450].objectives)

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  # The spells `mine` begins within `ms`.
  defp casts(mine, ms) do
    for {:server_spell_start, p} <- collect_packets_for(ms),
        {spell, ^mine} <- [cast(p)],
        do: spell
  end

  defp cast?(mine, spell, ms), do: eventually(fn -> spell in casts(mine, 100) end, ms)

  # A second player, and the full bar of its own that the zone set as it entered.
  defp another_player(ctx, faction, position) do
    guid =
      enter(ctx.zone, connection(),
        id: ctx.id + 1_000_000,
        position: position,
        character: [faction_id: faction, level: 23],
        health: @health,
        luck: false
      )

    {guid, full_bar(ctx.zone, guid)}
  end

  test "a mine arms when a player comes within 1.5 m, and its blast takes about a third, not from who stands farther off",
       ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    {far, far_full} = another_player(ctx, 166, beside(at, 9.0))
    assert far == EntityId.player(ctx.id + 1_000_000)
    walk_to(ctx.zone, ctx.guid, at, 2.0)
    assert casts(mine, 1_500) == [], "it is set off from where it is disarmed"

    walk_to(ctx.zone, ctx.guid, at, 1.2)
    assert cast?(mine, @arming, 2_000)
    assert health(ctx.zone, ctx.guid) == ctx.full, "the warning hurts"
    assert cast?(mine, @blast, 4_000)

    assert eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 2_000),
           "the blast hurt nobody"

    # (30% of the maximum before armor)
    left = health(ctx.zone, ctx.guid)
    assert left in div(ctx.full * 65, 100)..div(ctx.full * 95, 100), "#{ctx.full} -> #{left}"
    assert health(ctx.zone, far) == far_full
    assert script_errors(ctx.zone) == []
  end

  test "a player who leaves while the mine arms is not hurt", ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 1.2)
    assert cast?(mine, @arming, 2_000)
    walk_to(ctx.zone, ctx.guid, at, 9.0)
    assert cast?(mine, @blast, 4_000)
    _ = collect_packets_for(1_000)
    assert health(ctx.zone, ctx.guid) == ctx.full
  end

  # The rows of its spell would hold it open for 5 s more, though none of them runs.
  test "the warning is over with its circle", ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 1.2)
    packets = collect_packets_for(4_500) ++ packets_so_far(ctx.zone, ctx.guid)

    assert [warning] =
             for(
               {:server_spell_start, p} <- packets,
               {@arming, ^mine} <- [cast(p)],
               do: cast_id(p)
             )

    finished = for {:server_spell_finish, p} <- packets, do: cast_id(p)
    assert warning in finished, "the warning is still open: #{inspect(finished)}"
  end

  test "a mine that is being disarmed does not go off, though disarming takes as long as its fuse",
       ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 1.2)
    assert cast?(mine, @arming, 2_000)
    Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, 1)

    assert @blast not in casts(mine, 5_000)
    assert counted(ctx.id) == 1, "not disarmed"
    assert health(ctx.zone, ctx.guid) == ctx.full
  end

  test "the fuse goes on when the disarming is broken off", ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 1.2)
    assert cast?(mine, @arming, 2_000)
    Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, 1)
    assert @blast not in casts(mine, 1_500)

    # (a step in the cast's first second does not end it, `Spell.Caster.moved/3`)
    walk_to(ctx.zone, ctx.guid, at, 4.0)
    assert cast?(mine, @blast, 4_000), "the fuse stands still for good"
    assert eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 2_000)
    assert counted(ctx.id) == 0
  end

  # As a player does it: who stops where the mine can be used, and who walks right up to it.
  for {distance, armed?} <- [{2.5, false}, {1.0, true}] do
    test "disarming eight mines from #{distance} m completes the objective, and nobody is hurt",
         ctx do
      for {at, n} <- Enum.with_index(@mines, 1) do
        mine = mine_at(ctx.zone, ctx.conn, at)
        walk_to(ctx.zone, ctx.guid, at, unquote(distance))
        assert cast?(mine, @arming, 1_000) == unquote(armed?)
        Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, n)

        assert eventually(fn -> counted(ctx.id) == n end, 6_000),
               "mine #{n}: #{counted(ctx.id)}/8"

        assert health(ctx.zone, ctx.guid) == ctx.full, "hurt at mine #{n}"
      end

      # (the last fuse would have run out by now)
      _ = collect_packets_for(2_500)
      assert health(ctx.zone, ctx.guid) == ctx.full
      assert script_errors(ctx.zone) == []
    end
  end

  # The mine is busy for 33 s (SetBusy of 34512) and out of the disarmer's view for minutes (a spent unit).
  test "a mine does nothing to the player who disarmed it when it lies there again unseen by them",
       ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 2.5)
    Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, 1)
    assert eventually(fn -> counted(ctx.id) == 1 end, 6_000), "not disarmed"

    assert eventually(fn -> mine in Instance.hidden_units(ctx.zone, ctx.guid) end, 5_000),
           "still in view"

    walk_to(ctx.zone, ctx.guid, at, 1.0)

    refute eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 38_000),
           "hurt by a mine they do not see"

    # Live again: another player sets it off and is hurt, and the one who disarmed it, as near, is not.
    assert mine in Instance.hidden_units(ctx.zone, ctx.guid)
    {other, other_full} = another_player(ctx, 166, beside(at, 1.2))
    assert eventually(fn -> health(ctx.zone, other) < other_full end, 15_000), "it is not live"
    refute eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 1_500)
    assert script_errors(ctx.zone) == []
  end

  test "who was caught by one blast is spared by the next", ctx do
    [{at_first, first}, {at_second, second}] =
      for at <- @pair, do: {at, mine_at(ctx.zone, ctx.conn, at)}

    walk_to(ctx.zone, ctx.guid, at_first, 1.0)
    assert cast?(first, @arming, 2_000)
    walk_to(ctx.zone, ctx.guid, at_second, 1.0)
    assert cast?(second, @arming, 1_500)
    Instance.player_moved(ctx.zone, ctx.guid, @between, {0.0, 0.0, 0.0})

    assert cast?(first, @blast, 3_000)
    assert eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 1_000)
    left = health(ctx.zone, ctx.guid)

    # (back from where the knock threw them)
    Instance.player_moved(ctx.zone, ctx.guid, @between, {0.0, 0.0, 0.0})
    assert cast?(second, @blast, 3_000)
    _ = collect_packets_for(500)
    assert health(ctx.zone, ctx.guid) >= left, "caught twice"
  end

  test "an Exile neither sets a mine off nor is hurt by it", ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    {exile, exile_full} = another_player(ctx, 167, beside(at, 1.0))
    assert casts(mine, 3_000) == []

    walk_to(ctx.zone, ctx.guid, at, 1.2)
    assert cast?(mine, @blast, 5_000)
    assert eventually(fn -> health(ctx.zone, ctx.guid) < ctx.full end, 2_000)
    assert health(ctx.zone, exile) == exile_full
  end

  # The cast's server unique id: the first 32 bits of ServerSpellStart and of ServerSpellFinish.
  defp cast_id(payload) do
    {:ok, cast_id, _} = payload |> PacketReader.new() |> PacketReader.read_uint32()
    cast_id
  end

  # ServerSpellStart: {spell4 id, caster}.
  defp cast(payload) do
    r = PacketReader.new(payload)
    {:ok, _cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end
end
