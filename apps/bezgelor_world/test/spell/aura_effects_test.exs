defmodule BezgelorWorld.Spell.AuraEffectsTest do
  @moduledoc """
  The aura effects of the class kits in the Caster, with the client's tables:
  HoTs (Mending Probes), periodic proxies (Volatile Injection), periodic
  vitals (Energize), Spell Surge's toggle (Proxy / SpellForceRemove group
  615), stealth and its procs, absorbs as buffs, interrupt armor blocking
  crowd control, dispels and pets. Every packet is checked by the client's
  parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  defp player(class, opts \\ []) do
    %{
      guid: Keyword.get(opts, :guid, 0x2000_0001),
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 6,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: class,
      vitals: Keyword.get(opts, :vitals, %{15 => 1000.0, 9 => 100.0, 8 => 100.0}),
      abilities: [],
      action_set: [],
      auras: Keyword.get(opts, :auras, []),
      stealthed?: Keyword.get(opts, :stealthed?, false)
    }
  end

  defp creature(n, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: BezgelorCore.Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 3.0),
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 3,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{},
        interrupt_armor: 0
      },
      attrs
    )
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        low, _high -> low
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast and run every execution (proxied casts too); every packet checked.
  defp run(request, unit, units \\ []) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    drain(caster, unit, actions, [], world([unit | units]))
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [action | rest], done, world) do
    check(action)

    case action do
      {:schedule, delay, id} ->
        {caster, more} = Caster.execute(caster, id, unit, delay, world)
        drain(caster, unit, rest ++ more, [action | done], world)

      {:delayed_cast, delay, request} ->
        {caster, more} = Caster.cast(caster, request, unit, delay)
        drain(caster, unit, rest ++ more, [action | done], world)

      _ ->
        drain(caster, unit, rest, [action | done], world)
    end
  end

  # The client oracle checks the bytes only where it is set up (BezgelorProtocol.ClientOracle).
  defp check({_, opcode, payload}) when is_binary(payload) do
    if ClientOracle.available?(),
      do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})
  end

  defp check(_action), do: :ok

  defp auras(actions), do: for({:apply_aura, guid, aura} <- actions, do: {guid, aura})

  defp go_effects(actions) do
    for {:to_all, :server_spell_go, _bin} <- actions, do: :go
  end

  test "Mending Probes: its HoT row lands as a periodic heal on the target, and ticks heal" do
    medic = player(4, vitals: %{15 => 1000.0, 6 => 4.0})
    # 41334 is the HoT the base spell proxies; cast it directly at the medic.
    actions = run(%{spell4_id: 41334}, medic)
    assert [{guid, %{periodic: %{kind: :heal, tick_ms: 2_000}, duration: 12_000} = aura}] = auras(actions)
    assert guid == medic.guid

    hurt = %{medic | health: 100}
    # The tick also gives the healer's procs on a heal their turn (Spell.Procs trigger 20). No crit (`crit: false`): a
    # player's 5% base crit chance would add a {:dealt_crit, ...} before {:dealt_heal, ...} in one run of twenty.
    [
      {:to_all, :server_combat_log, log},
      {:heal, ^guid, amount},
      {:heal_threat, ^guid, ^guid, threat},
      {:dealt_heal, ^guid, ^guid, %{spell4_id: 41334}}
    ] = Caster.periodic_tick(aura, hurt, crit: false)

    assert amount > 0
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_combat_log, log))
    # Heal threat (issue #111, audit #37): the effective health restored times the multipliers.
    assert threat > 0 and threat <= amount * 4
  end

  test "a heal makes threat only for the health it restored, not the overheal" do
    medic = player(4, vitals: %{15 => 1000.0, 6 => 4.0})
    [{_, aura}] = auras(run(%{spell4_id: 41334}, medic))
    full = %{medic | health: medic.max_health}

    # No heal and no threat at full health; the heal still landed (Spell.Procs trigger 20). No crit (`crit: false`): the
    # medic's 5% base crit chance would add a {:dealt_crit, ...} to either tick, so the test failed in about one run of ten,
    # as the run's seed fell.
    assert [{:to_all, :server_combat_log, _}, {:dealt_heal, _, _, _}] = Caster.periodic_tick(aura, full, crit: false)

    nearly = %{medic | health: medic.max_health - 1}
    ticks = Caster.periodic_tick(aura, nearly, crit: false)
    assert [{:heal, _, 1}, {:heal_threat, _, _, threat}, {:dealt_heal, _, _, _}] = Enum.drop(ticks, 1)
    assert threat <= 4
  end

  test "an absorb makes half the threat of a heal of the same size" do
    esper = player(3)
    actions = run(%{spell4_id: 32823}, esper)
    assert [{guid, amount}] = for({g, %{absorb: n}} <- auras(actions), do: {g, n})
    assert [{:heal_threat, ^guid, ^guid, threat}] = Enum.filter(actions, &match?({:heal_threat, _, _, _}, &1))

    effect = %{threatMultiplier: 1.0}
    assert BezgelorWorld.Zone.HealThreat.amount(esper, effect, amount, :absorb) * 2 in (amount - 1)..(amount + 1)
    assert threat <= amount
  end

  test "creatures do not make heal threat" do
    boss = Map.put(creature(1), :type, :creature)
    assert BezgelorWorld.Zone.HealThreat.action(boss, creature(2), %{}, 500, :heal) == []
  end

  test "Volatile Injection's Volatility gain ticks a proxy of +5 Volatility (dataBits01)" do
    engineer = player(2)
    actions = run(%{spell4_id: 78061}, engineer)
    assert [{_, %{periodic: %{kind: :proxy, spell4_id: 42145, tick_ms: 1_000}} = aura}] = auras(actions)
    assert [{:proxy_tick, 0x2000_0001, %{spell4_id: 42145, user_initiated: false}}] = Caster.periodic_tick(aura, engineer)
  end

  test "Energize: a VitalModifier with a tickTime adds an Actuator per tick" do
    # The periodic row needs Power Cadence (58999, prerequisite 43812).
    medic = player(4, vitals: %{15 => 1000.0, 6 => 0.0}, auras: [58999])
    actions = run(%{spell4_id: 69450}, medic)
    periodic = for {_, %{periodic: %{kind: :vital}} = a} <- auras(actions), do: a
    assert [aura] = periodic
    assert [{:modify_vital, _, 6, 1}] = Caster.periodic_tick(aura, medic)
  end

  # The client makes a unit's buff from the times of the cast's ServerSpellGo entries for it, and none
  # when they are all 0 (WildStar64.exe 0x140717990). In these spells the ticking VitalModifier is the
  # only row that lasts, and each has its own icon text for its holder ("Generating 3 Suit Power every
  # 1s."): not listed, the buff ticked and was never shown (report #2533, the Stalker's Follow Up).
  for {spell4, class, row, time, name} <- [
        {60_868, 5, 147_617, 6_000, "Follow Up"},
        {60_756, 4, 147_080, 10_000, "Attrition"},
        {61_167, 7, 148_808, 8_000, "Desperation"}
      ] do
    test "#{name} (#{spell4}): the ticking VitalModifier is in the Go with its time, as the aura's" do
      holder = player(unquote(class))
      guid = holder.guid
      actions = run(%{spell4_id: unquote(spell4), target_id: guid, user_initiated: false}, holder)

      assert [{^guid, aura}] = auras(actions)
      assert %{duration: unquote(time), periodic: %{kind: :vital}} = aura

      assert [go] =
               for({:to_all, :server_spell_go, bytes} <- actions, do: SpellPacketDecode.go(bytes))

      assert [%{unit_id: ^guid, effects: [entry]}] = go.targets
      assert entry.spell4_effect_id == unquote(row)
      assert entry.effect_unique_id == aura.effect_unique_id
      assert entry.time_remaining == unquote(time)
    end
  end

  test "Spell Surge toggles: on adds the buff (proxy), on again removes spell group 615" do
    slinger = player(7)
    on = run(%{spell4_id: 47273}, slinger)
    assert Enum.any?(auras(on), fn {_, a} -> a.spell4_id == 47439 and is_nil(a[:expires_at]) and a.duration == 0 end)
    refute Enum.any?(on, &match?({:remove_auras, _, {:spell_group, 615}, _, _}, &1))

    off = run(%{spell4_id: 47273}, %{slinger | auras: [47439]})
    assert Enum.any?(off, &match?({:remove_auras, _, {:spell_group, 615}, :removed, []}, &1))
    refute Enum.any?(auras(off), fn {_, a} -> a.spell4_id == 47439 end)
  end

  test "Spell Surge's buff persists only while Spell Power is above 25 (prerequisite 36425)" do
    [{_, buff} | _] = auras(run(%{spell4_id: 47439}, player(7)))
    assert 36425 in buff.persistence
    assert BezgelorWorld.Spell.Prerequisite.met?(36425, player(7, vitals: %{9 => 100.0}))
    refute BezgelorWorld.Spell.Prerequisite.met?(36425, player(7, vitals: %{9 => 20.0}))
  end

  # The Assassin AMP 59389 ("Stalker - Utility - C7 - T3") swaps the stealth row damage breaks
  # (83834, dataBits02 0) for one it does not (95774, 1), and adds the 3 s damage-cancel proc.
  test "Stealth On: a stealth aura until removed, which damage breaks without the Assassin AMP" do
    landed = for {_, a} <- auras(run(%{spell4_id: 38784}, player(5))), do: a

    assert [%{effect_id: 83_834, duration: 0, breaks_on_damage: true}] =
             Enum.filter(landed, & &1[:stealth])

    refute Enum.any?(landed, &match?(%{proc: %{trigger: 16}}, &1))

    with_amp = for {_, a} <- auras(run(%{spell4_id: 38784}, player(5, auras: [59_389]))), do: a

    assert [%{effect_id: 95_774, duration: 0, breaks_on_damage: false}] =
             Enum.filter(with_amp, & &1[:stealth])

    assert Enum.any?(with_amp, &match?(%{proc: %{trigger: 16}, duration: 3_000}, &1))
  end

  # AggroImmune (77): the holoring speed boost (82414, 8.8 s, targetFlags 1) keeps creatures
  # off its holder while it lasts; an until-removed row (the Globellum bubble 58718, targetFlags
  # 1) is listed for the client but does nothing, as nothing the server runs would end it.
  test "AggroImmune: a timed row makes its holder aggro immune, an endless one does not" do
    alias BezgelorWorld.Spell.{AuraEffects, Auras}

    boost = for {_, a} <- auras(run(%{spell4_id: 82_414}, player(1))), a.type == 77, do: a
    assert [%{aggro_immune: true, duration: 8_800}] = boost
    assert Auras.aggro_immune?(%{1 => hd(boost)})

    endless = for {_, a} <- auras(run(%{spell4_id: 58_718}, player(1))), a.type == 77, do: a
    assert [%{aggro_immune: false, duration: 0}] = endless
    refute Auras.aggro_immune?(%{1 => hd(endless)})

    assert AuraEffects.aggro_immune_row?(%{durationTime: 10_000})
    refute AuraEffects.aggro_immune_row?(%{durationTime: 0, flags: 2})
    refute AuraEffects.aggro_immune_row?(%{durationTime: 0xFFFF_FFFF, flags: 2})
  end

  test "a stealthed caster's cast reports itself (stealth may break)" do
    {_c, actions} = Caster.cast(Caster.new(), %{spell4_id: 38791}, player(5, stealthed?: true), 0)
    assert Enum.any?(actions, &match?({:cast_started, 0x2000_0001, 38791, true}, &1))
  end

  test "Phantasmal Armor: the absorb is a buff (TimeRemaining in SpellGo, an absorb aura)" do
    esper = player(3)
    actions = run(%{spell4_id: 32823}, esper)

    assert Enum.any?(auras(actions), fn
             {_, %{absorb: amount, duration: 10_000}} -> amount > 0
             _ -> false
           end)

    # Its proxy 76766 gives a point of interrupt armor for 5 s.
    assert Enum.any?(auras(actions), fn {_, a} -> a[:interrupt_armor] == 1 and a.duration == 5_000 end)
    assert go_effects(actions) != []
  end

  test "interrupt armor blocks Kick's knockdown; without armor it lands" do
    warrior = player(1, vitals: %{6 => 1000.0})
    armored = creature(1, %{interrupt_armor: 1})
    blocked = run(%{spell4_base_id: 38017}, warrior, [armored])
    assert Enum.any?(blocked, &match?({:interrupt_armor_hit, 0x4000_0001, _, _, 8, _}, &1))
    refute Enum.any?(auras(blocked), fn {_, a} -> a.cc_state == 8 end)

    plain = run(%{spell4_base_id: 38017}, warrior, [creature(1)])
    assert Enum.any?(auras(plain), fn {_, a} -> a.cc_state == 8 end)
  end

  test "Zap's Stun aura and SpellGo share the per-target scaled duration" do
    engineer = player(2)

    for {modifier, expected_ms} <- [{1.1, 2_750}, {0.6, 1_500}] do
      mob = creature(1, %{properties: %{165 => modifier}})
      guid = mob.guid
      actions = run(%{spell4_id: 41_438}, engineer, [mob])

      assert [{^guid, %{cc_state: 0, duration: ^expected_ms, effect_unique_id: effect_id}}] =
               auras(actions)

      assert [go] =
               for({:to_all, :server_spell_go, bytes} <- actions, do: SpellPacketDecode.go(bytes))

      assert %{effects: effects} = Enum.find(go.targets, &(&1.unit_id == guid))

      assert %{effect_unique_id: ^effect_id, time_remaining: ^expected_ms} =
               Enum.find(effects, &(&1.spell4_effect_id == 125_183))
    end
  end

  test "Arcane Shock dispels a dispellable buff (spellClass 36) from its target" do
    actions = run(%{spell4_id: 46160}, player(7), [creature(1)])
    assert Enum.any?(actions, &match?({:remove_auras, 0x4000_0001, {:spell_class, 36}, :dispelled, [limit: 1]}, &1))
  end

  # The event Dematerialize's Tier 4 proc listens for (GitHub #2911). Arcane Shock dispels whatever its
  # target is under, so it shows the check that there was a buff to take. 4 is of spellClass 36, 110 is not.
  test "a player's purge lands only when the target is under a dispellable buff" do
    for {under, landed} <- [{[4], 1}, {[4, 110], 1}, {[110], 0}, {[], 0}] do
      actions = run(%{spell4_id: 46160}, player(7), [creature(1, %{auras: under})])

      assert Enum.count(
               actions,
               &match?(
                 {:purge_landed, 0x2000_0001, 0x4000_0001, %{spell4_id: 46160, root_spell4_id: 46160}},
                 &1
               )
             ) == landed,
             "under #{inspect(under, charlists: :as_lists)}"
    end
  end

  test "Quantum Cascade's tier 8 removal stops the target's casts of its base (SpellForceRemoveChanneled)" do
    mob = creature(1)
    actions = run(%{spell4_id: 81_649, target_id: mob.guid, user_initiated: false}, player(5), [mob])
    assert Enum.any?(actions, &match?({:stop_casts, _, {:spell4_base, 26_061}, 81_649}, &1)), inspect(actions, limit: 20)
  end

  # 31322 (Settler "Physical Resistance" station buff) puts its aura on (row 58036, level 9 and below)
  # and then has a SpellForceRemove of Spell4Base 17703, its own base (row 85279). Replayed in order on
  # the holder, the buff this cast put on stays: only older casts of the base go.
  test "a buff that force-removes its own base keeps what this cast put on (Settler 31322)" do
    settler = player(1)
    actions = run(%{spell4_id: 31_322}, settler) |> landed()

    assert [{guid, aura} | _] = for({:apply_aura, g, %{spell4_id: 31_322} = a} <- actions, do: {g, a})
    assert guid == settler.guid

    assert [opts] = for({:remove_auras, ^guid, {:spell4_base, 17_703}, :removed, opts} <- actions, do: opts)
    assert aura.effect_unique_id in opts[:keep]

    held =
      Enum.reduce(actions, %{}, fn
        {:apply_aura, ^guid, a}, held -> held |> Auras.add(a, 0) |> elem(0)
        {:remove_auras, ^guid, selector, reason, opts}, held -> held |> Auras.remove(selector, reason, opts) |> elem(0)
        _, held -> held
      end)

    assert Enum.any?(Map.values(held), &(&1.spell4_id == 31_322))
  end

  test "Artillerybot summons its pet (the Exile model, by faction prerequisite)" do
    actions = run(%{spell4_id: 42814}, player(2))
    assert [{0x2000_0001, %{effect: %{dataBits00: 59846}, spell4_id: 42814}}] =
             for({:summon_pet, owner, spec} <- actions, do: {owner, spec})
  end

  test "under Spell Surge a pressed ability casts its surged version (25 Spell Power)" do
    slinger = player(7, auras: [47439], vitals: %{15 => 1000.0, 9 => 100.0})
    {_c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: 27638}, slinger, 0)
    assert [start] = for({:to_all, :server_spell_start, bin} <- actions, do: bin)
    assert <<_cast::little-32, 76002::little-32, _::binary>> = start

    {_c, plain} = Caster.cast(Caster.new(), %{spell4_base_id: 27638}, %{slinger | auras: []}, 0)
    assert [<<_::little-32, 43468::little-32, _::binary>>] = for({:to_all, :server_spell_start, bin} <- plain, do: bin)
  end

  test "a surged press is confirmed to the caster, as the press it made an object for" do
    slinger = player(7, auras: [47439], vitals: %{15 => 1000.0, 9 => 100.0})

    {_c, actions} =
      Caster.cast(Caster.new(), %{spell4_base_id: 27638, client_cast_id: 7, confirm_cast: true}, slinger, 0)

    # The client's object is the one it made when the player pressed (client id 7),
    # although the cast is the surged 76002: ConfirmCast binds that object instead of
    # leaving it pending in a ServerSpellStart's shadow.
    assert [{:to_caster, :server_spell_confirm_cast, confirm}] =
             for({:to_caster, :server_spell_confirm_cast, _} = action <- actions, do: action)

    assert <<7::little-32, _server_id::little-32, _::binary>> = confirm
    refute Enum.any?(actions, &match?({:to_all, :server_spell_start, _}, &1))
  end

  test "Volatile Injection casts its Volatility gain (designed link from its tooltip)" do
    actions = run(%{spell4_base_id: 25951}, player(2))
    assert Enum.any?(auras(actions), fn {_, a} -> a.spell4_id == 78061 and a.periodic.kind == :proxy end)
  end

  test "ForcedMove: a knockback pushes a hostile creature away; the caster blinks forward" do
    me = player(1)
    mob = creature(1)
    effect = %{id: 1, effectType: 3, dataBits00: 4, dataBits01: 1_090_519_040}
    t = %{flags: 4, unit: mob, effects: []}
    {_, [{:forced_move, guid, {x, _y, z}}], _} =
      BezgelorWorld.Spell.SupportEffects.apply(3, effect, 1, t, 0, %{id: 1}, me, [], {[t], [], []})

    assert guid == mob.guid
    {mx, _, mz} = mob.position
    {px, _, pz} = me.position
    assert :math.sqrt((x - px) ** 2 + (z - pz) ** 2) > :math.sqrt((mx - px) ** 2 + (mz - pz) ** 2) + 7.5

    # Players aren't pushed (no PvP).
    friend = %{mob | type: :player, guid: 0x2000_0005}
    t = %{flags: 4, unit: friend, effects: []}
    assert {_, [], _} = BezgelorWorld.Spell.SupportEffects.apply(3, effect, 1, t, 0, %{id: 1}, me, [], {[t], [], []})
  end

  # The hits a player's early Go holds for the spell's effect delay (`{:impact, ms, unit, landed,
  # blocked}`, Spell.Caster `go_shift`), taken where they land.
  defp landed(actions) do
    Enum.flat_map(actions, fn
      {:impact, _ms, _unit, landed, _blocked} -> landed
      action -> [action]
    end)
  end

  test "threat: a damage effect's threatMultiplier and the caster's ThreatMultiplier property" do
    # Juggernaut's ThreatMultiplier (property 132) x2.75: extra threat on top of the damage.
    warrior = %{player(1, vitals: %{6 => 1000.0}) | properties: Map.put(player(1).properties, 132, 2.75)}
    actions = run(%{spell4_base_id: 38017}, warrior, [creature(1)]) |> landed()
    [{:damage, _, dealt, _}] = for {:damage, _, _, _} = d <- actions, do: d
    assert [{:threat, 0x4000_0001, _, {:add, extra}}] = for({:threat, _, _, _} = t <- actions, do: t)
    assert extra == round(dealt * 2.75) - dealt
  end

  # Found by the level 15 e2e run: the field's periodic proxy is flagged
  # "until removed" but the field (castMethod Aura) lasts its spellDuration;
  # read as forever, every field kept damaging forever.
  test "an until-removed effect of a spell with a duration lasts the spell's duration (Nullifier's field)" do
    actions = run(%{spell4_id: 58868}, player(4), [creature(1)])
    periodic = for {_, %{periodic: %{kind: :proxy}} = a} <- auras(actions), do: a
    assert periodic != []
    assert Enum.all?(periodic, &(&1.duration == 6_000))
  end

  test "Spectral Swarm (tier 2) summons three Phantoms, each named with the cast they came from" do
    actions = run(%{spell4_id: 55666}, player(3))
    pets = for {:summon_pet, _, spec} <- actions, do: spec

    assert [55674, 55674, 55674] = Enum.map(pets, & &1.spell4_id)
    assert [52772, 52772, 52772] = Enum.map(pets, & &1.effect.dataBits00)
    assert [root] = pets |> Enum.map(& &1.cast_root) |> Enum.uniq()
    assert is_integer(root)

    # Cast again: another cast.
    again = for {:summon_pet, _, spec} <- run(%{spell4_id: 55666}, player(3)), do: spec.cast_root
    refute root in again
  end

  test "the Geist lasts its 15 s" do
    actions = run(%{spell4_id: 36155}, player(3))
    assert [%{effect: %{dataBits00: 32944, durationTime: 15_000}}] = for({:summon_pet, _, spec} <- actions, do: spec)
  end

  # A pad's boost is cast by the rider on itself (Zone.SpeedPads): the spell's
  # modifier row aims at the primary target (targetFlags 2), so the cast has to
  # mark its own caster as the primary target.
  test "a cast that names its own caster as primary target lands a primary-target modifier on it" do
    rider = player(3)
    actions = run(%{spell4_id: 85_424, target_id: rider.guid, user_initiated: false}, rider)

    # 3000 ms: the designed duration (spell_effect_overrides.json; the client row says 1000).
    assert [{guid, %{modifier: %{property: 191, percentage: 1.5}, duration: 3_000}}] =
             for({g, %{spell4_id: 85_424} = aura} <- auras(actions), do: {g, aura})

    assert guid == rider.guid
  end

  test "the same spell without a target keeps its primary-target row off the caster" do
    # 85_424's modifier row is targetFlags 2; with no primary target there is
    # nothing for it to land on, so the rider is not boosted.
    rider = player(3)
    actions = run(%{spell4_id: 85_424, user_initiated: false}, rider)
    # Only the proxy's safe-fall (FallingDamageMultiplier, 134) lands, not the boost.
    assert [%{property: 134}] = for({_g, aura} <- auras(actions), do: aura.modifier)
  end

  # CCStates.defaultBreakProbability: Sleep (CCState 1) 1.0, every other state 0 (the tooltips, texts 14341,
  # 77509, 192082, say any damage wakes): a damage-over-time tick that takes health off a sleeper removes it.
  describe "Sleep breaks on damage" do
    # Spell4 20 "[TEST] Basic DoT instant spell": damage every 1.5 s, 10 Kinetic Energy.
    defp dot_on(mob) do
      warrior = player(1, vitals: %{6 => 100.0, 15 => 1000.0})
      actions = run(%{spell4_id: 20, target_id: mob.guid}, warrior, [mob])
      assert [{guid, %{periodic: _} = aura}] = auras(actions)
      assert guid == mob.guid
      aura
    end

    defp wakes(actions), do: for({:remove_auras, guid, selector, :removed, opts} <- actions, do: {guid, selector, opts})

    test "a tick on a sleeper removes the Sleep effect alone; an awake or stunned unit is left be" do
      mob = creature(1)
      aura = dot_on(mob)

      assert [{guid, {:cc_mask, 0b10}, [whole_application: false]}] =
               wakes(Caster.periodic_tick(aura, Map.put(mob, :cc_states, [0, 1])))

      assert guid == mob.guid
      assert wakes(Caster.periodic_tick(aura, Map.put(mob, :cc_states, []))) == []
      assert wakes(Caster.periodic_tick(aura, Map.put(mob, :cc_states, [0]))) == []
    end

    test "a sleeping player wakes the same way" do
      mob = creature(1)
      aura = dot_on(mob)
      sleeper = player(2, guid: 0x2000_0009) |> Map.put(:cc_states, [1]) |> Map.put(:faction, 171)

      # (a player deflects about one hit in twenty, and a deflected tick wakes nobody)
      assert [{0x2000_0009, {:cc_mask, 0b10}, _}] = wakes(Caster.periodic_tick(aura, sleeper, no_deflect: true))
    end

    test "a tick an absorb takes whole wakes no one (designed)" do
      mob = creature(1)
      aura = dot_on(mob)
      shielded = mob |> Map.put(:cc_states, [1]) |> Map.put(:absorb, 1_000_000)

      actions = Caster.periodic_tick(aura, shielded)
      assert [{:damage, _, 0, _}] = for({:damage, _, _, _} = d <- actions, do: d)
      assert wakes(actions) == []
    end
  end

  # A Snare on the primary target of a spell for "yourself or an ally" lands on its caster when it lasts until removed (a
  # quest's 37625), and, of the timed ones, only from the Webbed Wood's entrails (45479, 46021).
  test "a timed Snare for yourself or an ally slows its caster from the Webbed Wood's entrails alone" do
    unit = player(1)
    snares = fn id -> for {guid, %{snare: share}} <- auras(run(%{spell4_id: id}, unit)), do: {guid, share} end

    for id <- [45_479, 46_021, 37_625] do
      assert [{guid, share}] = snares.(id)
      assert guid == unit.guid and share > 0.0, "#{id}"
    end

    # Raid Key, Short-Term Fortune, Holding a Spirit Bomb and the Cupcake Disguises.
    for id <- [69_898, 55_245, 80_449, 88_661, 88_662, 88_663, 88_664],
        do: assert(snares.(id) == [], "#{id}")
  end

  test "the Stuck unstuck (SupportStuck) kills its caster: 52577 free, 53455 costing durability" do
    unit = player(1)

    assert Enum.any?(
             run(%{spell4_id: 52_577}, unit),
             &match?({:support_stuck, 0x2000_0001, true}, &1)
           )

    assert Enum.any?(
             run(%{spell4_id: 53_455}, unit),
             &match?({:support_stuck, 0x2000_0001, false}, &1)
           )
  end
end
