defmodule BezgelorWorld.Combat.CheapShotTest do
  @moduledoc """
  The Warrior's Cheap Shot AMP (augment 59054) in a real zone instance. Its tooltip (text 526986): a direct
  hit on a foe under a control impairing effect deals damage and raises the damage dealt to that foe for 6 s,
  and "can only occur once per 6s per target". The proc's own window allows 60 firings in 2 s; the limit is
  the target prerequisite of the spell it casts (60887: 37296, not under Spell4Effects row 209687).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @augment 59_054
  @cheap_shot 60_887
  @mark 209_687
  @kick_base 38_017
  @direct_hits 333
  @knockdown 8
  @hit 1_000
  @health 50_000_000

  setup do
    packet_log()
    {zone, world} = start_zone()

    kick =
      Enum.find(
        Store.spell4_ids_for_base(@kick_base),
        &(@direct_hits in Store.get_spell4_groups(&1))
      )

    assert kick, "no rank of Kick is in the direct hit group"
    {:ok, zone: zone, world: world, source: %{spell4_id: kick, root_spell4_id: 0}}
  end

  test "goes off once per foe in six seconds, and again when the six seconds are over", ctx do
    warrior = warrior(ctx, 60_601)
    first = foe(ctx, 3.0)
    second = foe(ctx, 5.0)

    assert hit(ctx, warrior, first) == [@cheap_shot]
    assert %{duration: 6_000, expires_at: deadline} = mark(ctx, first, warrior)

    # The limit belongs to the foe: the other one has its own.
    assert hit(ctx, warrior, second) == [@cheap_shot]
    assert mark(ctx, second, warrior)

    for _ <- 1..3 do
      assert hit(ctx, warrior, first) == [], "Cheap Shot went off again within six seconds"
      assert hit(ctx, warrior, second) == [], "Cheap Shot went off again within six seconds"
    end

    # The hits it did not answer left the bonus as it was.
    assert %{expires_at: ^deadline} = mark(ctx, first, warrior)

    Process.sleep(max(deadline - now(), 0))

    assert hit(ctx, warrior, first) == [@cheap_shot],
           "Cheap Shot did not go off after six seconds"

    assert %{expires_at: next} = mark(ctx, first, warrior)
    assert next >= deadline + 6_000
  end

  test "a held back Cheap Shot adds no damage and tells the player nothing", ctx do
    warrior = warrior(ctx, 60_602)
    foe = foe(ctx, 3.0)

    before = health(ctx, foe)
    assert hit(ctx, warrior, foe) == [@cheap_shot]
    assert before - health(ctx, foe) > @hit

    before = health(ctx, foe)
    flush_sent()
    strike(ctx, warrior, foe)
    # The proc's own damage lands a moment after the hit: wait before reading the health.
    opcodes = for {opcode, _} <- collect(300, 60_602), do: opcode
    assert before - health(ctx, foe) == @hit
    refute :server_spell_cast_result in opcodes
  end

  test "a second landed hit sees the instant proc's mark on the controlled foe", ctx do
    warrior = warrior(ctx, 60_607)
    foe = foe(ctx, 3.0)

    # Each impact runs through cast_hit_proc. The first mark is already present
    # when the second impact looks up the foe in the zone.
    flush_sent()
    strike(ctx, warrior, foe)
    assert %{effect_unique_id: id} = mark(ctx, foe, warrior)
    after_first = health(ctx, foe)
    strike(ctx, warrior, foe)

    assert started(60_607, warrior) == [@cheap_shot]
    assert %{effect_unique_id: ^id} = mark(ctx, foe, warrior)
    assert after_first - health(ctx, foe) == @hit
  end

  test "two hits that land together set it off once", ctx do
    warrior = warrior(ctx, 60_603)
    foe = foe(ctx, 3.0)

    flush_sent()
    damage = {:damage, foe, @hit, ctx.source}
    settle(ctx, warrior, foe, [damage, damage])

    # More hits while the first proc's cast goes off and its mark lands.
    for _ <- 1..15 do
      strike(ctx, warrior, foe)
      Process.sleep(10)
    end

    assert started(60_603, warrior) == [@cheap_shot]
    assert mark(ctx, foe, warrior)
  end

  test "each Warrior has its own six seconds on a foe", ctx do
    one = warrior(ctx, 60_604)
    other = warrior(ctx, 60_605)
    foe = foe(ctx, 3.0)

    assert hit(ctx, one, foe) == [@cheap_shot]
    assert hit(ctx, other, foe) == [@cheap_shot]
    assert hit(ctx, one, foe) == []
    assert hit(ctx, other, foe) == []
    assert mark(ctx, foe, one)
    assert mark(ctx, foe, other)
  end

  test "a foe that is not controlled does not set it off or start the six seconds", ctx do
    warrior = warrior(ctx, 60_606)
    foe = foe(ctx, 3.0, false)

    assert hit(ctx, warrior, foe) == []
    refute mark(ctx, foe, warrior)

    control(ctx, foe)
    assert hit(ctx, warrior, foe) == [@cheap_shot]
  end

  # A level 50 Warrior with the AMP's augment spell on, as `Zone.SpecHooks` puts it.
  defp warrior(ctx, id) do
    warrior =
      enter_player(ctx.zone, id, class: 1, level: 50, position: @position, health: 1_000_000)

    send(GenServer.whereis(via(ctx.zone)), {:spec_auras, warrior, [], [@augment]})

    eventually(fn ->
      auras = zone_state(ctx.zone).player_info[warrior][:auras] || %{}
      Enum.any?(Map.values(auras), &(&1.spell4_id == @augment and is_map(&1[:proc])))
    end)

    warrior
  end

  defp foe(ctx, distance, controlled? \\ true) do
    foe = spawn_creature(ctx.world, ahead(@position, 0.0, distance), health: @health, level: 50)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    if controlled?, do: control(ctx, foe)
    foe
  end

  # Knocked down for the whole test by something else than the Warrior.
  defp control(ctx, foe) do
    aura = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 1,
      spell4_id: 1,
      type: 0,
      cc_state: @knockdown,
      caster_guid: foe,
      duration: 60_000,
      persistence: []
    }

    :ok =
      Instance.update_creature(ctx.zone, foe, fn creature ->
        {auras, _events} =
          BezgelorWorld.Spell.Auras.add(Map.get(creature, :auras, %{}), aura, now())

        Map.put(creature, :auras, auras)
      end)
  end

  # A direct hit that landed: the proc spells the Warrior started casting for it.
  defp hit(ctx, warrior, foe) do
    id = zone_state(ctx.zone).player_info[warrior].character.id
    flush_sent()
    strike(ctx, warrior, foe)
    started(id, warrior)
  end

  defp strike(ctx, warrior, foe),
    do: settle(ctx, warrior, foe, [{:damage, foe, @hit, ctx.source}])

  # Feed in the settled result of a cast; the procs and their casts run through the zone's normal paths.
  defp settle(ctx, warrior, foe, landed) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} =
        Instance.handle_info({:spell_impact, warrior, foe, landed, nil}, state)

      settled
    end)
  end

  defp started(id, warrior) do
    for {:server_spell_start, data} <- collect(150, id),
        {@cheap_shot, ^warrior} <- [start_of(data)],
        do: @cheap_shot
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  defp mark(ctx, foe, warrior) do
    creature(ctx.zone, foe)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1.effect_id == @mark and &1.caster_guid == warrior))
  end

  defp health(ctx, foe), do: creature(ctx.zone, foe).entity.health
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
  defp now, do: System.monotonic_time(:millisecond)
end
