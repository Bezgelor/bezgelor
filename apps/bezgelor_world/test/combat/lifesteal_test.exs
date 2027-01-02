defmodule BezgelorWorld.Combat.LifestealTest do
  @moduledoc """
  Lifesteal (RatingLifesteal 25 over BaseLifesteal 137, GameFormula 1233): a player's hits
  heal it for its lifesteal share of what they take off the victim's health and shield.
  Before, the value was computed (the character sheet's) and never healed anyone.

  The hits go through `Caster.periodic_tick/3` (a damage-over-time tick), which runs the
  same hit code as a direct cast (`damage_target`), with every roll at the top of its range:
  no deflect, crit or glance.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCombatLog
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}

  @player 1
  @creature 2

  defp float_bits(f), do: <<f::float-32>> |> :binary.decode_unsigned(:big)

  defp attacker(type, rating) do
    %{
      guid: @player,
      type: type,
      level: 20,
      health: 1_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      alive?: true,
      properties: if(rating, do: %{25 => rating}, else: %{})
    }
  end

  defp victim(opts \\ []) do
    %{
      guid: @creature,
      type: :creature,
      level: 20,
      health: Keyword.get(opts, :health, 1_000_000),
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      absorb: Keyword.get(opts, :absorb, 0),
      alive?: true,
      properties: %{42 => 0.0}
    }
  end

  # A physical damage-over-time row: 500 damage a tick.
  defp dot(caster) do
    effect = %{
      id: 1,
      effectType: 8,
      damageType: 1,
      dataBits00: float_bits(1.0),
      dataBits01: 500,
      tickTime: 1_000,
      durationTime: 5_000
    }

    %{
      effect_unique_id: 7,
      caster_guid: caster.guid,
      spell4_id: 100,
      periodic: %{effect: effect, spell4: %{id: 100}, caster: caster, tick_ms: 1_000}
    }
  end

  defp tick(caster, victim),
    do: Caster.periodic_tick(dot(caster), victim, random: fn _low, high -> high - 1 end)

  defp dealt(actions), do: Enum.sum(for {:damage, @creature, n, _source} <- actions, do: n)
  defp heals(actions), do: for({:heal, @player, n} <- actions, do: n)

  test "a player's hit heals it for its lifesteal share of the damage" do
    caster = attacker(:player, 5_000.0)
    share = DamageCalculator.lifesteal(caster)
    assert share > 0.0, "a lifesteal rating of 5000 gives no lifesteal"

    actions = tick(caster, victim())
    assert dealt(actions) > 0
    assert heals(actions) == [round(dealt(actions) * share)]
  end

  property "more lifesteal rating never heals less" do
    check all(
            a <- StreamData.float(min: 0.0, max: 20_000.0),
            b <- StreamData.float(min: 0.0, max: 20_000.0)
          ) do
      {low, high} = {min(a, b), max(a, b)}

      assert DamageCalculator.lifesteal(attacker(:player, low)) <=
               DamageCalculator.lifesteal(attacker(:player, high))
    end
  end

  test "nothing heals when nothing reached health or shield (an absorb took it all)" do
    actions = tick(attacker(:player, 5_000.0), victim(absorb: 10_000_000))
    assert dealt(actions) == 0
    assert heals(actions) == []
  end

  test "a critical tick emits a separate crit action alongside the damage" do
    caster = %{attacker(:player, nil) | properties: %{34 => 50_000.0}}
    target = %{victim() | properties: %{33 => 0.0, 101 => 0.0}}
    actions = Caster.periodic_tick(dot(caster), target, random: fn low, _high -> low end)

    assert dealt(actions) > 0
    assert {:dealt_crit, @player, @creature, %{spell4_id: 100, root_spell4_id: 0}} in actions
  end

  test "a deflected tick emits an avoidance action without damage or absorb spend" do
    caster = attacker(:player, nil)
    target = %{victim(absorb: 1_000) | properties: %{33 => 50_000.0, 101 => 1.0}}
    actions = Caster.periodic_tick(dot(caster), target, random: fn low, _high -> low end)

    assert {:avoided, @creature, @player, %{spell4_id: 100, root_spell4_id: 0}} in actions
    refute Enum.any?(actions, &match?({:damage, _, _, _}, &1))
    refute Enum.any?(actions, &match?({:consume_absorb, _, _}, &1))
  end

  test "overkill does not count" do
    caster = attacker(:player, 5_000.0)
    actions = tick(caster, victim(health: 10))
    assert dealt(actions) == 10

    assert heals(actions) ==
             [round(10 * DamageCalculator.lifesteal(caster))] |> Enum.reject(&(&1 == 0))
  end

  test "a creature's lifesteal is not applied" do
    assert heals(tick(attacker(:creature, 5_000.0), victim())) == []
  end

  # Lifesteal's entry: the client's CombatLogLifeSteal (type 9), the player and the health it stole.
  defp life_steal_log(amount) do
    {:ok, w} =
      ServerCombatLog.write(%ServerCombatLog{entry: {:life_steal, %{unit_id: @player, amount: amount}}}, PacketWriter.new())

    PacketWriter.to_binary(w)
  end

  defp logs(actions), do: for({:to_all, :server_combat_log, bin} <- actions, do: bin)

  test "a lifesteal heal is logged as the client's LifeSteal entry, at full health too" do
    caster = attacker(:player, 5_000.0)
    actions = tick(caster, victim())
    [healed] = heals(actions)
    assert life_steal_log(healed) in logs(actions)
    # One entry for the hit, one for the lifesteal: no second heal line in the combat log.
    assert length(logs(actions)) == 2

    # At full health: the entry still goes out with the whole share (retail logged one after every
    # player hit); the zone caps the heal itself.
    full = %{caster | health: caster.max_health}
    actions = tick(full, victim())
    assert life_steal_log(healed) in logs(actions)
    assert heals(actions) == [healed]
  end

  # Nano Virus's damage over time (Spell4 70744): a Transference, dataBits05 the share it heals.
  defp transference_tick(target, caster \\ attacker(:player, nil)) do
    drain = %{
      effect_unique_id: 8,
      caster_guid: caster.guid,
      spell4_id: 70744,
      periodic: %{
        effect: %{
          id: 2,
          effectType: 5,
          damageType: 2,
          dataBits02: float_bits(1.0),
          dataBits03: 500,
          dataBits05: float_bits(1.0),
          tickTime: 1_000,
          durationTime: 5_000
        },
        spell4: %{id: 70744},
        caster: caster,
        tick_ms: 1_000
      }
    }

    Caster.periodic_tick(drain, target, random: fn _low, high -> high - 1 end)
  end

  test "a Transference tick heals its caster with a heal number (Nano Virus)" do
    actions = transference_tick(victim())
    assert dealt(actions) > 0
    assert heals(actions) == [dealt(actions)]
    # One entry, the client's Transference (type 15), with the damage and the heal: a Damage and a Heal entry
    # (types 3 and 12) showed no number.
    assert [entry] = logs(actions)
    assert {dealt(actions), 0, 0, [{@player, dealt(actions)}]} == transference_amounts(entry)
  end

  # What the target's shield and absorb took heals too: on WildStar Logs a Transference that a shield or an absorb took,
  # in part or whole, healed as much as one that took health.
  test "Transference ticks spend shield and absorb, and heal for what each took" do
    total = dealt(transference_tick(victim()))
    pool = div(total, 4)
    assert pool > 0

    for absorb <- [pool, total] do
      target = victim(absorb: absorb)

      target = %{
        target
        | shield: pool,
          max_shield: pool,
          properties: Map.put(target.properties, 175, 1.0)
      }

      absorbed = min(absorb, total - pool)
      health_damage = total - pool - absorbed

      actions = transference_tick(target)
      assert {:consume_shield, @creature, pool} in actions
      assert {:consume_absorb, @creature, absorbed} in actions
      assert dealt(actions) == health_damage

      assert heals(actions) == [total]
      assert [entry] = logs(actions)
      assert transference_amounts(entry) == {health_damage, pool, absorbed, [{@player, total}]}
    end
  end

  test "a Transference tick does not heal for overkill" do
    actions = transference_tick(victim(health: 10))
    assert dealt(actions) == 10
    assert heals(actions) == [10]
  end

  # Elyona the Mad (52295): in the live game's combat log each tick of her Afflicted Soil heals her for all it took, shield
  # and absorb included (GitHub #3673). No other creature is on the list yet.
  test "a creature's Transference heals it only when it is on the list, for shield and absorb too" do
    caster = fn id -> Map.put(attacker(:creature, nil), :creature_id, id) end
    total = dealt(transference_tick(victim(), caster.(52_295)))
    pool = div(total, 4)
    assert pool > 0

    target = %{victim(absorb: pool) | shield: pool, max_shield: pool}
    target = %{target | properties: Map.put(target.properties, 175, 1.0)}

    elyona = caster.(52_295)
    actions = transference_tick(target, elyona)
    assert dealt(actions) == total - 2 * pool
    assert heals(actions) == [total]
    assert [entry] = logs(actions)
    assert {_health, ^pool, ^pool, [{guid, ^total}]} = transference_amounts(entry)
    assert guid == elyona.guid

    # Darkwitch Gurka (33049) has the same spell; nor does a creature without an id of its own.
    for other <- [caster.(33_049), attacker(:creature, nil)] do
      actions = transference_tick(target, other)
      assert dealt(actions) == total - 2 * pool
      refute Enum.any?(actions, &(elem(&1, 0) in [:heal, :heal_shield]))
      assert [entry] = logs(actions)
      assert {_health, ^pool, ^pool, []} = transference_amounts(entry)
    end
  end

  # CombatLogTransference (type 15): the damage to health, to the shield and to the absorb (no overkill and no glance
  # here), and each heal, of health (vital 1).
  defp transference_amounts(bin) do
    {:ok, 15, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
    {:ok, health, r} = PacketReader.read_uint32(r)
    {:ok, _damage_type, r} = PacketReader.read_bits(r, 3)
    {:ok, shield, r} = PacketReader.read_uint32(r)
    {:ok, absorb, r} = PacketReader.read_uint32(r)
    {:ok, 0, r} = PacketReader.read_uint32(r)
    {:ok, 0, r} = PacketReader.read_uint32(r)
    {:ok, _vulnerable, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {heals, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, amount, r} = PacketReader.read_uint32(r)
        {:ok, 1, r} = PacketReader.read_bits(r, 5)
        {:ok, _overheal, r} = PacketReader.read_uint32(r)
        {:ok, _absorption, r} = PacketReader.read_uint32(r)
        {{unit, amount}, r}
      end)

    {health, shield, absorb, heals}
  end
end
