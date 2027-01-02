defmodule BezgelorWorld.Spell.MissileProxyTest do
  @moduledoc """
  A player's Proxy row with flags 0x1 of a spell with a client missile casts its spell when the missile arrives
  (`Spell.HitTiming.proxy_timing/3`, `Caster.missile_delay/4`). The times are those of the official preview of the
  Engineer's abilities (https://www.youtube.com/watch?v=zNfLVkxBE84, 2014-07-06), whose target stands at one place:
  Bio Shell's number (60 m/s) comes 0.35 s after the shot (0:38.94), Mortar Strike's (30 m/s) 0.67 s after it (2:47.15).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, HitTiming}
  alias BezgelorWorld.Test.SpellPacketDecode

  @mortar_strike 41_543
  @mortar_blast 41_457
  @bio_shell 41_341
  @bio_blast 41_343
  @telekinetic_strike 32_893
  @psi_point 30_900
  @flak_cannon 41_090
  @flak_damage 70_528
  @soothe 54_263
  @soothe_heal 83_515
  @unsteady_miasma 41_484
  @miasma_field 41_491
  @goop_cannon 36_528
  @goop_shot 69_964

  @me 0x2000_0001
  @foe 0x4000_0001
  @pos {100.0, 0.0, 100.0}

  @player %{
    guid: @me,
    type: :player,
    entity_type: 20,
    position: @pos,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 30,
    health: 1_000,
    max_health: 1_000,
    properties: %{35 => 1_000.0},
    class: 2,
    # (enough of every vital for what the abilities cost)
    vitals: Map.new(0..30, &{&1, 1_000.0})
  }

  # `metres` ahead of the player: the way Rapid Fire's circle lies from a player who does not turn.
  defp ahead(metres) do
    {:ok, tap} = Store.get(:spells, 35_356)
    %{position: {x, _, z}} = tap |> Caster.telegraphs(@player) |> Enum.max_by(&distance(&1.position))
    {px, py, pz} = @pos
    d = distance({x, py, z})
    {px + (x - px) / d * metres, py, pz + (z - pz) / d * metres}
  end

  defp distance({x, _, z}) do
    {px, _, pz} = @pos
    :math.sqrt((x - px) ** 2 + (z - pz) ** 2)
  end

  defp foe(metres, fields \\ %{}) do
    Map.merge(
      %{
        guid: @foe,
        type: :creature,
        entity_type: 0,
        position: ahead(metres),
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 10,
        health: 100_000,
        max_health: 100_000,
        alive?: true,
        properties: %{}
      },
      fields
    )
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        _, max -> max
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Every action of the cast's own executions, the casts it proxies left alone.
  defp executed(spell4_id, units, request \\ %{}, unit \\ @player) do
    {caster, actions} = Caster.cast(Caster.new(), Map.put(request, :spell4_id, spell4_id), unit, 0)
    execute(caster, actions, unit, world(units), 0)
  end

  # (The cast's executions only: the first schedule is its own, and a cast it proxies has another id.)
  defp execute(caster, actions, unit, world, now, id \\ nil) do
    id = id || Enum.find_value(actions, fn a -> match?({:schedule, _, _}, a) && elem(a, 2) end)

    case Enum.find(actions, &match?({:schedule, _, ^id}, &1)) do
      {:schedule, delay, ^id} ->
        {caster, next} = Caster.execute(caster, id, unit, now + delay, world)
        next ++ execute(caster, next, unit, world, now + delay, id)

      nil ->
        []
    end
  end

  defp delays(actions, proxied),
    do: for({:delayed_cast, ms, %{spell4_id: ^proxied}} <- actions, do: ms)

  test "spaced Concentrated Blades each show the wait for their own hit on the target" do
    for {spell, row, child} <- [{44_641, 103_004, 44_642}, {52_028, 122_901, 52_037}] do
      esper = %{@player | class: 3, level: 50}
      request = %{spell4_id: spell, target_id: @foe, user_initiated: false}
      world = world([foe(10.0)])

      {_, timers} =
        Enum.reduce([0, 1_000], {Caster.new(), []}, fn now, {caster, timers} ->
          {caster, actions} = Caster.cast(caster, request, esper, now)
          {:schedule, delay, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
          {caster, actions} = Caster.execute(caster, id, esper, now + delay, world)
          assert [3_000] = delays(actions, child)

          entries =
            for {_, :server_spell_go, bytes} <- actions,
                %{server_unique_id: ^id, targets: targets} <- [SpellPacketDecode.go(bytes)],
                %{unit_id: @foe, effects: effects} <- targets,
                do: effects

          assert [[%{spell4_effect_id: ^row, time_remaining: 3_000, delay_time: 0}]] = entries
          {caster, timers ++ [id]}
        end)

      assert length(Enum.uniq(timers)) == 2
    end
  end

  test "Mortar Strike's blast comes as the shell does: 0.67 s after the shot at 20 m" do
    assert [ms] = delays(executed(@mortar_strike, [foe(20.0)]), @mortar_blast)
    assert_in_delta ms, 667, 2
  end

  test "Bio Shell, twice as fast, takes half the time: 0.35 s at 21 m" do
    assert [ms] = delays(executed(@bio_shell, [foe(21.0)]), @bio_blast)
    assert_in_delta ms, 351, 2
  end

  # Spell4 missileSpeed 120, the client missile's 30: the first number of the preview comes 0.13 s after the shot
  # (5:02.50), the missile half way.
  test "Unsteady Miasma starts by the faster of its two speeds: 0.17 s at 20 m" do
    assert [ms] = delays(executed(@unsteady_miasma, [foe(20.0)]), @miasma_field)
    assert_in_delta ms, 167, 2
  end

  test "with no foe in its lane the blast comes at the lane's end, and its unit waits there for it" do
    actions = executed(@mortar_strike, [])
    assert [{:spawn_field_unit, field}] = for({:spawn_field_unit, _} = a <- actions, do: a)
    assert [ms] = delays(actions, @mortar_blast)
    assert_in_delta ms, distance(field.position) / 30 * 1_000, 2
    refute Enum.any?(actions, &(is_tuple(&1) and elem(&1, 0) == :despawn_field_unit))
  end

  test "each pulse of the Flak Cannon hits the same flight later" do
    pulses = delays(executed(@flak_cannon, [foe(12.0)]), @flak_damage)
    assert length(pulses) > 1
    assert Enum.uniq(pulses) == [100]
  end

  # The player's queued finisher goes off with the builder's end (GitHub #1488): the point must be there.
  test "a Psi Point is not held back" do
    actions = executed(@telekinetic_strike, [foe(25.0)])
    assert delays(actions, @psi_point) == []
    assert Enum.any?(starts(actions), &(&1 == @psi_point))
  end

  # Tier 9 of Soothe (54263, 105 m/s) heals over time through 83515, for the caster and the ally: both at the throw.
  test "a row with the caster among its targets is not held back" do
    ally = foe(5.0, %{guid: 0x2000_0002, type: :player, entity_type: 20, faction: 166, health: 500, max_health: 1_000})
    actions = executed(@soothe, [ally], %{target_id: ally.guid}, %{@player | class: 3})

    assert delays(actions, @soothe_heal) == []
    assert Enum.count(starts(actions), &(&1 == @soothe_heal)) == 2
  end

  test "a creature's missile is not waited for" do
    creature = foe(0.0, %{guid: 0x4000_0009, vitals: %{6 => 1_000.0}})
    victim = Map.merge(@player, %{position: ahead(20.0), alive?: true})
    actions = executed(@mortar_strike, [victim], %{target_id: @me}, creature)

    assert delays(actions, @mortar_blast) == []
    assert @mortar_blast in starts(actions)
  end

  test "a target that died in the air takes nothing, and the blast's cast ends" do
    assert [request] =
             for(
               {:delayed_cast, _, %{spell4_id: @mortar_blast} = r} <- executed(@mortar_strike, [foe(20.0)]),
               do: r
             )

    dead = foe(20.0, %{health: 0, alive?: false})
    {caster, actions} = Caster.cast(Caster.new(), request, @player, 700)
    all = actions ++ execute(caster, actions, @player, world([dead]), 700)

    refute Enum.any?(all, &match?({:damage, _, _, _}, &1))
    refute Enum.any?(all, &match?({:resolve_hit, _, _}, &1))
    assert Enum.any?(all, &(match?({:schedule_finish, _, _}, &1) or match?({_, :server_spell_finish, _}, &1)))
  end

  test "the GOOP Cannon's shot lands with the goop, and the unit at the point stays until its circle is over" do
    # 17.5 m at 35 m/s, and the 1 s of the circle (row 2120).
    actions = executed(@goop_cannon, [], %{ground_position: ahead(17.5), client_cast_id: 7, user_initiated: true})
    assert delays(actions, @goop_shot) == [500]
    assert [{:despawn_field_unit, _, 1_500}] = for({:despawn_field_unit, _, _} = a <- actions, do: a)
  end

  test "a row that ticks and one without the flag are not timed by the missile" do
    {:ok, spell} = Store.get(:spells, @mortar_strike)
    row = Enum.find(Store.get_spell4_effects(@mortar_strike), &(&1.dataBits00 == @mortar_blast))

    assert %{missile: %{speedMps: 30}} = HitTiming.proxy_timing(row, spell, @player)
    assert HitTiming.proxy_timing(Map.put(row, :flags, 0), spell, @player) == nil
    assert HitTiming.proxy_timing(Map.put(row, :tickTime, 1_000), spell, @player) == nil
  end

  defp starts(actions) do
    for {_, :server_spell_start, bin} <- actions,
        do: BezgelorWorld.Test.SpellPacketDecode.start(bin).spell4_id
  end
end
