defmodule BezgelorWorld.Spell.SelfProxyTest do
  @moduledoc """
  GitHub #2911: a player's Proxy row aimed at the caster (targetFlags 1) whose spell buffs, heals or arms its
  primary target (targetFlags 2) lands on the caster. The client's tooltips read those rows as the caster's:
  Decimate "gain a Defense for $(eff=113225.durationMS)s", Stim Drone "Restore $(eff=86849.input0pct) health
  and grant a Boost to yourself", its Tier 8 "Increases your Armor by $(eff=142978.data02pctAdd)". The proxied
  cast had no target, so the rows landed on no one. `combat/self_proxy_zone_test.exs` runs it in a zone.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @me 0x2000_0001
  @foe 0x4000_0001
  @here {100.0, 0.0, 100.0}

  defp player(class, extra \\ %{}) do
    Map.merge(
      %{
        guid: @me,
        type: :player,
        entity_type: 20,
        position: @here,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: 50,
        health: 5_000,
        max_health: 100_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 50),
        alive?: true,
        class: class,
        vitals: Map.new(1..30, &{&1, 1_000.0}),
        abilities: [],
        action_set: [],
        auras: [],
        amps: []
      },
      extra
    )
  end

  # A hostile creature (faction 171) three metres ahead.
  defp foe do
    %{
      guid: @foe,
      type: :creature,
      entity_type: 0,
      position: BezgelorCore.Telegraph.point_for_telegraph(@here, :math.pi() / 2, 3.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 1_000_000,
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      auras: []
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Cast `spell4_id` at the foe and run it with every spell it proxies; all the actions.
  defp run(spell4_id, unit) do
    request = %{spell4_id: spell4_id, target_id: @foe, user_initiated: true}
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    settle(caster, actions, unit, world([unit, foe()]), 0, [])
  end

  defp settle(_caster, [], _unit, _world, _now, done), do: Enum.reverse(done)

  defp settle(caster, [{:schedule, delay, id} | rest], unit, world, now, done) do
    {caster, more} = Caster.execute(caster, id, unit, now + delay, world)
    settle(caster, rest ++ more, unit, world, now + delay, done)
  end

  defp settle(caster, [{:delayed_cast, delay, request} | rest], unit, world, now, done) do
    {caster, more} = Caster.cast(caster, request, unit, now + delay)
    settle(caster, rest ++ more, unit, world, now + delay, done)
  end

  defp settle(caster, [action | rest], unit, world, now, done),
    do: settle(caster, rest, unit, world, now, [action | done])

  # `[{unit, property, percentage, duration}]` of the modifiers `spell4_id` put on anyone.
  defp modifiers(actions, spell4_id) do
    Enum.sort(
      for {:apply_aura, guid, %{spell4_id: ^spell4_id, modifier: m} = aura} <- actions,
          do: {guid, m.property, Float.round(m.percentage, 3), aura.duration}
    )
  end

  # `[{spell4, primary target}]` of the spells the cast started.
  defp starts(actions) do
    for {_to, :server_spell_start, bin} <- actions,
        start = Decode.start(bin),
        do: {start.spell4_id, start.primary_target_id}
  end

  # The units each cast of `spell4_id` took, one list for each cast.
  defp targets(actions, spell4_id) do
    casts =
      for {_to, :server_spell_start, bin} <- actions,
          start = Decode.start(bin),
          start.spell4_id == spell4_id,
          uniq: true,
          do: start.server_unique_id

    for {_to, :server_spell_go, bin} <- actions,
        go = Decode.go(bin),
        go.server_unique_id in casts,
        do: go.target_ids
  end

  defp healed(actions) do
    Enum.sum(
      for action <- actions do
        case action do
          {:heal, @me, amount} -> amount
          {:resolve_health_heal, @me, %{roll: roll}} -> roll.adjusted_damage
          _ -> 0
        end
      end
    )
  end

  defp damage_taken(factor, ms),
    do: for(property <- [159, 160, 161], do: {@me, property, factor, ms})

  describe "a buff, heal or interrupt armor proxied at the caster lands on the caster" do
    test "Decimate's Defense (48113), 10 s" do
      assert modifiers(run(48_033, player(5)), 48_113) == damage_taken(0.9, 10_000)
    end

    test "Decimate Tier 8's Defense and Support Power (59679), 10 s" do
      assert [{@me, 36, support, 10_000} | defense] = modifiers(run(59_671, player(5)), 59_679)
      assert_in_delta support, 1.1, 0.001
      assert defense == damage_taken(0.88, 10_000)
    end

    test "Stim Drone's heal and Boost (39566), more healing at Tier 4 and Armor only at Tier 8" do
      tier_0 = run(39_565, player(5))
      tier_4 = run(59_605, player(5))
      tier_8 = run(59_609, player(5))

      assert [{@me, 7, _, 10_000}] = modifiers(tier_0, 39_566)
      assert healed(tier_0) > 0
      assert healed(tier_4) > healed(tier_0)
      assert [{@me, 7, _, 10_000}] = modifiers(tier_4, 59_613)
      assert [{@me, 7, _, 10_000}, {@me, 42, 1.12, 10_000}] = modifiers(tier_8, 59_617)
    end

    test "Ricochet Tier 8's Defense (78138), 5 s" do
      assert modifiers(run(54_836, player(2)), 78_138) == damage_taken(0.9, 5_000)
    end

    test "Shock Absorber's 2 Interrupt Armor (79875), 8 s, from either stance and only with the AMP" do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(157)

      for stance <- [46_867, 32_596] do
        armor = fn unit ->
          for {:apply_aura, guid, %{spell4_id: 79_875} = aura} <- run(stance, unit),
              do: {guid, aura.interrupt_armor, aura.duration}
        end

        assert armor.(player(1, %{amps: [augment]})) == [{@me, 2, 8_000}]
        assert armor.(player(1)) == []
      end
    end
  end

  describe "what the rule leaves alone" do
    test "a proxy aimed at another unit keeps that unit as its target" do
      # Ricochet's bounce row 130644 (targetFlags 4) casts 54848 at the foe it hit; the same press casts the
      # Defense at the Engineer.
      actions = run(54_836, player(2))
      assert {54_848, @foe} in starts(actions)
      refute {54_848, @me} in starts(actions)
      assert for({:apply_aura, @foe, aura} <- actions, do: aura.spell4_id) == []
    end

    test "a caster-aimed proxy of a spell that does more than support keeps no target" do
      # Whirlwind's row 191733 (targetFlags 1) casts the Tier 8 pull 53596, whose one row is a forced move
      # of its primary target.
      assert targets(run(74_529, player(1)), 53_596) == [[]]
    end

    test "a creature's caster-aimed proxy keeps no target" do
      creature = Map.merge(foe(), %{guid: @me, position: @here})
      assert modifiers(run(48_033, creature), 48_113) == []
    end
  end
end
