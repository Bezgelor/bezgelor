defmodule BezgelorWorld.Spell.ProxyChanceTest do
  @moduledoc """
  GitHub #236: a Proxy row's `dataBits03` is the chance that it casts its spell. The tooltips print it: Reaver's
  eighth tier (59789), "There is a 30% chance that the cooldown of all Support Abilities are reduced", names row
  143767's `data03pct`. The server cast every such spell each time. A creature's cast rolls every such chance; a
  player's only where the spell modifies a cooldown (`ProxyCooldownChanceTest` has those), the others cast each time.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  # Reaver at its eighth tier: row 143767 casts "Support Ability Cooldown" (59799) with a chance of 0.3.
  @reaver_t8 59_789
  @support_cooldown 59_799

  # "Freezing Waters 3" (41884): row 94364 casts 41887 every 12 s with a chance of 0.75.
  @freezing_waters 41_884
  @freezing_waters_tick 94_364

  # Flame Burst's surge (46741): row 148750 casts Deadly Chain 56635 with a chance of 0.3; it modifies no cooldown.
  @flame_burst_surge 46_741
  @deadly_chain_row 148_750

  # Personal Defense Unit: its Proxy row has 1.0.
  @personal_defense_unit 44_471
  @mitigation 44_521

  defp player(class) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # `roll` is what a chance roll (0 to 9,999) gives; other rolls give their lowest number.
  defp world(unit, roll) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn
        0, 10_000 -> roll
        low, _high -> low
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # The Spell4 ids a cast of `spell4_id` proxied, at once or after a delay.
  defp proxied(spell4_id, unit, roll) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, unit, 0)

    [{delay, id}] = for {:schedule, delay, id} <- actions, do: {delay, id}
    {c, actions} = Caster.execute(c, id, unit, delay, world(unit, roll))

    later = for {:delayed_cast, _delay, %{spell4_id: child}} <- actions, do: child
    later ++ for(%{spell4: %{id: child}} <- Map.values(c.pending), child != spell4_id, do: child)
  end

  test "a roll within the chance casts the spell, one above it does not" do
    unit = player(5)
    assert @support_cooldown in proxied(@reaver_t8, unit, 0)
    assert @support_cooldown in proxied(@reaver_t8, unit, 2_999)
    refute @support_cooldown in proxied(@reaver_t8, unit, 3_000)
    refute @support_cooldown in proxied(@reaver_t8, unit, 9_999)
  end

  test "a row with a chance of 1 always casts its spell" do
    assert @mitigation in proxied(@personal_defense_unit, player(2), 9_999)
  end

  test "a tick of a periodic Proxy rolls its chance each time" do
    row = Enum.find(Store.get_spell4_effects(@freezing_waters), &(&1.id == @freezing_waters_tick))

    aura = %{
      caster_guid: 1,
      effect_id: row.id,
      spell4_id: @freezing_waters,
      periodic: %{kind: :proxy, spell4_id: row.dataBits01, effect: row}
    }

    holder = %{guid: 1, type: :creature, alive?: true, health: 100, auras: []}
    victim = %{guid: 2, type: :player, alive?: true, health: 100, auras: []}

    tick = fn holder, roll, opts ->
      Caster.periodic_tick(aura, holder, [random: fn 0, 10_000 -> roll end] ++ opts)
    end

    # on the creature itself, and on a player it put the aura on
    for {on, opts} <- [{holder, []}, {victim, [caster_unit: holder]}] do
      assert [{:proxy_tick, 1, %{spell4_id: 41_887}}] = tick.(on, 7_499, opts)
      assert tick.(on, 7_500, opts) == []
    end

    # a player's own aura casts each time, and so does one whose caster is gone
    assert [{:proxy_tick, 1, _}] = tick.(%{holder | type: :player}, 9_999, [])
    assert [{:proxy_tick, 1, _}] = tick.(victim, 9_999, caster_unit: nil)
  end

  test "a creature's cast rolls the chance of a spell that modifies no cooldown, a player's casts it each time" do
    {:ok, spell4} = Store.get(:spells, @flame_burst_surge)
    row = Enum.find(Store.get_spell4_effects(@flame_burst_surge), &(&1.id == @deadly_chain_row))
    row = Map.delete(row, :prerequisiteIdCasterApply)

    casts = fn unit, roll ->
      targets = [%{flags: 0xF, unit: unit, effects: []}]
      {_, _, proxies} = Caster.run_effect(row, spell4, unit, {targets, [], []}, world(unit, roll))
      length(proxies)
    end

    creature = %{player(7) | type: :creature, guid: 0x4000_0001}
    assert casts.(creature, 2_999) == 1
    assert casts.(creature, 3_000) == 0
    assert casts.(player(7), 9_999) == 1
  end

  test "100.0, 1000.0 and 0 mean always" do
    for bits <- [0, 0x42C8_0000, 0x447A_0000] do
      row = %{id: 1, effectType: 26, tickTime: 1_000, dataBits01: 41_887, dataBits03: bits}

      aura = %{
        caster_guid: 1,
        effect_id: 1,
        spell4_id: @freezing_waters,
        periodic: %{kind: :proxy, spell4_id: 41_887, effect: row}
      }

      holder = %{guid: 1, type: :creature, alive?: true, health: 100, auras: []}

      assert [{:proxy_tick, 1, _}] =
               Caster.periodic_tick(aura, holder, random: fn 0, 10_000 -> 9_999 end)
    end
  end
end
