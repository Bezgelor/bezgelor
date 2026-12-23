defmodule BezgelorWorld.Script.SunderstoneMinesTest do
  @moduledoc """
  GitHub #1139: "Demolitions Disposal" (5450, Sunderstone Hold, Whitevale), objective 8025 "Disarm
  Sunderstone Proximity Mines" (8 of TargetGroup 5274 = Creature2 23151). The mines never went off. The mines are
  the captured ones of world 51; each is disarmed with its activate spell 34512.

  A mine now arms when a player comes within 5 m (Proximity Mine Arming 72840, 2 s) and then goes off (Sunderstone
  Mine Explosion 29856, 30% of the maximum health before armor), unless it was disarmed in time (`Zone.Hazards`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{EntityId, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 120_000

  @mine 23_151
  @arming 72_840
  @blast 29_856
  @health 1_000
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

    {:ok, id: id, zone: zone, conn: conn, guid: guid}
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

  test "a mine arms when a player comes within 5 m, and its blast takes about a third, not from who stands farther off",
       ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)

    far =
      enter(ctx.zone, connection(),
        id: ctx.id + 1_000_000,
        position: beside(at, 9.0),
        character: [faction_id: 166, level: 23],
        health: @health,
        luck: false
      )

    assert far == EntityId.player(ctx.id + 1_000_000)
    walk_to(ctx.zone, ctx.guid, at, 5.5)
    assert casts(mine, 1_500) == [], "it is set off from more than 5 m"

    walk_to(ctx.zone, ctx.guid, at, 4.9)
    await_spell_start(@arming)
    assert health(ctx.zone, ctx.guid) == @health, "the warning hurts"

    await_spell_start(@blast, 4_000)

    assert eventually(fn -> health(ctx.zone, ctx.guid) < @health end, 2_000),
           "the blast hurt nobody"

    # (30% of the maximum before armor)
    left = health(ctx.zone, ctx.guid)
    assert left in div(@health * 65, 100)..div(@health * 95, 100), "#{@health} -> #{left}"
    assert health(ctx.zone, far) == @health
    assert script_errors(ctx.zone) == []
  end

  test "a player who leaves while the mine arms is not hurt", ctx do
    at = hd(@mines)
    _ = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 4.0)
    await_spell_start(@arming)
    walk_to(ctx.zone, ctx.guid, at, 9.0)
    await_spell_start(@blast, 4_000)
    _ = collect_packets_for(1_000)
    assert health(ctx.zone, ctx.guid) == @health
  end

  test "a mine that is disarmed while it arms does not go off", ctx do
    at = hd(@mines)
    mine = mine_at(ctx.zone, ctx.conn, at)
    walk_to(ctx.zone, ctx.guid, at, 2.5)
    await_spell_start(@arming)
    Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, 1)
    assert eventually(fn -> counted(ctx.id) == 1 end, 1_500), "not disarmed"

    assert @blast not in casts(mine, 4_000)
    assert health(ctx.zone, ctx.guid) == @health
  end

  test "disarming eight mines counts each and completes the objective", ctx do
    for {at, n} <- Enum.with_index(@mines, 1) do
      mine = mine_at(ctx.zone, ctx.conn, at)
      walk_to(ctx.zone, ctx.guid, at, 1.5)
      _ = collect_packets_for(300)
      Instance.activate_unit(ctx.zone, ctx.guid, mine, :cast, n)
      assert eventually(fn -> counted(ctx.id) == n end, 6_000), "mine #{n}: #{counted(ctx.id)}/8"
    end

    assert health(ctx.zone, ctx.guid) > 0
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
