defmodule BezgelorWorld.Spell.DirectHitLogTest do
  @moduledoc """
  What a client is told of a direct hit or heal: its result rides in the ServerSpellGo target entry, from
  which the client makes both its floating number and its combat log line, after the delay it computes
  (the missile's flight, the caster's swing; WildStar64.exe 0x1405d77a0 sets the delay, 0x1405d79f0 and
  0x1405d8350 pass it to 0x140563a00 for the log line and to 0x140563930 for the number). A
  ServerCombatLog entry for the same hit would be a second event with no spell, so the server sends none
  for a result the client logs itself.

  The client makes a result object only for Damage (8), DistanceDependentDamage (12), DistributedDamage
  (33), DamageShields (138) and Heal (10), HealShields (118) rows (factory 0x140718120); any other effect
  type gets a base object that shows nothing. The server's direct hit for such a row (Transference, type 5:
  the Stalker's Nano Dart and Nano Virus) has no result the client can log, so its ServerCombatLog entry
  stays.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.BossWire
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode

  @pistol_shot 435
  # Nano Dart (Stalker, Spell4Base 23908): a Transference row with a missile flag, and nothing else.
  @nano_dart 39_581
  # Nano Virus (Stalker, base 23694): the Transference row at 300 ms and a Proxy row.
  @nano_virus 39_361
  # Emission (Medic, Spell4Base 38210): its Heal lands with the Go.
  @emission 58_841

  # The target's properties: what share of a hit its shield takes, its chance to glance and how much a glance takes off.
  @shield_mitigation_max 175
  @base_glance_chance 164
  @base_glance_amount 195

  @pos {100.0, 0.0, 100.0}

  defp player(class, attrs \\ %{}) do
    vitals = Map.new(0..30, &{&1, 1_000.0})

    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: @pos,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 167,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        race: 1,
        sex: 0,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  # A Dominion creature, hostile to Exile players (167), `distance` m from the caster.
  defp creature(distance) do
    {x, y, z} = @pos

    Unit.from_creature(%{
      entity: %Entity{
        guid: 0x4000_0001,
        type: :creature,
        creature_id: 70_967,
        position: {x, y, z - distance},
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 5_000,
        max_health: 5_000
      },
      spawn_def: %{faction1: 166, faction2: 166, entity_type: 0},
      ai: AI.new({x, y, z - distance})
    })
  end

  # Cast and execute `request` from `caster` among `units`: the actions of both steps.
  defp run(request, caster, units) do
    world = %{
      world_id: nil,
      units_near: fn _position, _radius -> [caster | units] end,
      unit: fn guid -> Enum.find([caster | units], &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }

    {c, started} = Caster.cast(Caster.new(), Map.put(request, :client_cast_id, 7), caster, 1_000)
    [{delay, id}] = for {:schedule, delay, id} <- started, do: {delay, id}
    {_c, executed} = Caster.execute(c, id, caster, 1_000 + delay, world)
    started ++ executed
  end

  # What the client is sent, as `{name, binary}`; each timed hit's own actions included (they run at the impact).
  defp packets(actions) do
    impacts = for {:impact, _ms, _guid, landed, _blocked} <- actions, l <- landed, do: l

    for {kind, op, bin} <- actions ++ impacts,
        kind in [:to_all, :to_others, :to_caster],
        is_binary(bin),
        do: {op, bin}
  end

  defp go_hits(actions), do: actions |> packets() |> SpellPacketDecode.go_hits()
  defp logged_hits(actions), do: actions |> packets() |> BossWire.logged_hits()

  test "a Damage hit is in the ServerSpellGo and has no ServerCombatLog entry" do
    shooter = player(7)
    foe = creature(5.0)
    actions = run(%{spell4_id: @pistol_shot, target_id: foe.guid}, shooter, [foe])

    assert [{_, target, @pistol_shot, amount}] = go_hits(actions)
    assert target == foe.guid and amount > 0

    assert logged_hits(actions) == [],
           "a second event for the same hit: #{inspect(logged_hits(actions))}"
  end

  test "an instant Heal is in the ServerSpellGo and has no ServerCombatLog entry" do
    medic = player(4, %{health: 400})
    actions = run(%{spell4_id: @emission, target_id: medic.guid}, medic, [])

    assert [{_, _, @emission, amount}] = go_hits(actions)
    assert amount > 0

    refute Enum.any?(packets(actions), &match?({:server_combat_log, _}, &1)),
           "a second event for the same heal"
  end

  # Atomic Surge (Warrior, Spell4 32351): 5 closest foes in a 12 m circle.
  @atomic_surge 32_351

  test "an area hit lists each foe's number once in the Go, and each impact lands on its own foe" do
    warrior = player(1)

    foes =
      for n <- 1..5 do
        base = creature(1.0 + n)
        %{base | guid: 0x4000_0000 + n}
      end

    actions = run(%{spell4_id: @atomic_surge, target_id: warrior.guid}, warrior, foes)

    shown = for {_, target, @atomic_surge, amount} <- go_hits(actions), do: {target, amount}

    assert Enum.sort(Enum.map(shown, &elem(&1, 0))) == Enum.map(foes, & &1.guid),
           "the Go lists #{inspect(shown)}"

    assert Enum.all?(shown, fn {_, amount} -> amount > 0 end)
    assert logged_hits(actions) == []

    # What lands: at the impact when the hit is timed, else with the cast; each hit on the unit it was for.
    timed = for {:impact, _ms, target, landed, _blocked} <- actions, do: {target, landed}
    direct = for {:damage, guid, _, _} = d <- actions, do: {guid, [d]}

    landed =
      for {target, actions} <- timed ++ direct, {:damage, guid, dealt, _source} <- actions do
        assert guid == target, "an impact for #{target} damages #{guid}"
        {guid, dealt}
      end

    assert Enum.sort(Enum.map(landed, &elem(&1, 0))) == Enum.map(foes, & &1.guid),
           "each foe takes one hit"

    # The number shown is the damage taken (no absorb or shield here).
    for {guid, dealt} <- landed, do: assert({guid, dealt} in shown)
  end

  # The client makes no result object for a Transference row (factory 0x140718120: the base class), so the
  # server's log entry is the only line the player gets for the hit. Retail sends it as the Transference
  # entry (type 15, the client's CombatLogTransference event, which logs the damage line and one heal line
  # per unit healed, each with the spell). A plain damage entry (type 3) plus a heal entry (type 12) made
  # the Stalker's Nano Dart line read "uses Unknown".
  # {name, spell, the share of its damage the caster heals (dataBits05: Dart 0.5, Virus 1.0)}
  for {name, spell4, share} <- [{"Nano Dart", @nano_dart, 0.5}, {"Nano Virus", @nano_virus, 1.0}] do
    test "#{name}'s Transference hit is one Transference ServerCombatLog entry with its heal" do
      stalker = player(5, %{health: 500})
      foe = creature(5.0)
      actions = run(%{spell4_id: unquote(spell4), target_id: foe.guid}, stalker, [foe])
      logs = for {:server_combat_log, bin} <- packets(actions), do: {entry_type(bin), bin}

      assert [{15, bin}] = Enum.filter(logs, fn {type, _} -> type in [3, 12, 15] end),
             "the hit's log entries: #{inspect(Enum.map(logs, &elem(&1, 0)))}"

      entry = decode_transference(bin)
      assert entry.spell4_id == unquote(spell4)
      assert entry.caster_id == stalker.guid and entry.target_id == foe.guid
      assert entry.damage > 0
      assert entry.damage_type == 2

      # No shield, no absorb, no kill, no glance: the client adds what it reads as shield damage to the number.
      assert %{shield: 0, absorption: 0, overkill: 0, glance: 0} = entry

      # The vital is Health (1 in the client's Vital table; 0 is "Invalid", the name its combat log would show).
      assert [%{unit: unit, amount: heal, vital: 1, overheal: 0}] = entry.heals
      assert unit == stalker.guid

      # The caster heals a share of the damage dealt (the Transference row's dataBits05), rounded down.
      assert heal == trunc(entry.damage * unquote(share))
    end
  end

  # As the retail servers logged it: amount 0 and all of it overheal.
  test "a Transference hit by a caster at full health lists its heal as overheal" do
    assert [%{amount: 0, overheal: overheal}] = transference_heals(player(5))
    assert overheal > 0
  end

  test "a Transference's heal is capped at the health its caster misses, and the rest is overheal" do
    assert [%{amount: 0, overheal: whole}] = transference_heals(player(5))
    assert whole > 3
    assert [%{amount: 3, overheal: rest}] = transference_heals(player(5, %{health: 997}))
    assert rest == whole - 3
  end

  defp transference_heals(stalker) do
    foe = creature(5.0)
    actions = run(%{spell4_id: @nano_dart, target_id: foe.guid}, stalker, [foe])
    [bin] = for {:server_combat_log, bin} <- packets(actions), entry_type(bin) == 15, do: bin
    decode_transference(bin).heals
  end

  # A player's Transference row later than its spell's earliest row lands at its own delayTime, its damage,
  # log entry and heal together (GitHub #2911). {name, spell, class, ms after the execution, heal share}
  for {name, spell4, class, ms, share} <- [
        # The self-aimed Proxy (Focus Add) at 0, the strike at 200.
        {"Psychic Frenzy, tier 4", 55_377, 3, 200, 0.25},
        # A self-aimed Proxy (79002) at 0, the strike and its damage over time at 300.
        {"Nano Virus, tier 8", 60_357, 5, 300, 1.0}
      ] do
    test "#{name}'s Transference lands #{ms} ms after the spell's first row" do
      caster = player(unquote(class), %{health: 500})
      foe = creature(5.0)
      actions = run(%{spell4_id: unquote(spell4), target_id: foe.guid}, caster, [foe])

      assert [] == for({:damage, _, _, _} = hit <- actions, do: hit),
             "the strike landed with the first row"

      assert [{unquote(ms), target, landed}] =
               for({:impact, at, guid, l, _} <- actions, do: {at, guid, l})

      assert target == foe.guid

      # A Stalker's hit is rolled at the cast and settled against the foe as it lands.
      landed =
        Enum.flat_map(landed, fn
          {:resolve_hit, _guid, hit} -> Caster.resolve_hit(foe, hit)
          action -> [action]
        end)

      assert [dealt] = for({:damage, guid, n, _} when guid == foe.guid <- landed, do: n)
      assert dealt > 0

      assert [trunc(dealt * unquote(share))] ==
               for({:heal, guid, n} when guid == caster.guid <- landed, do: n)

      assert [15] == for({:to_all, :server_combat_log, bin} <- landed, do: entry_type(bin))
    end
  end

  test "a Transference at its spell's earliest delay lands with the execution, which waited for it" do
    stalker = player(5, %{health: 500})
    foe = creature(5.0)
    actions = run(%{spell4_id: @nano_virus, target_id: foe.guid}, stalker, [foe])

    assert [] == for({:impact, _, _, _, _} = i <- actions, do: i)
    assert [_] = for({:damage, guid, _, _} when guid == foe.guid <- actions, do: guid)
  end

  # Each target takes the same roll; what its defenses do with it is told in the entry's own fields, and nowhere else.
  test "a Transference hit tells its shield, absorb, overkill and glance amounts" do
    foe = creature(5.0)
    plain = nano_virus_entry(foe)
    total = plain.damage
    assert total > 8

    shielded =
      Map.merge(foe, %{shield: 5_000, max_shield: 5_000, properties: Map.put(foe.properties, @shield_mitigation_max, 0.25)})

    taken = trunc(total * 0.25)

    assert %{shield: ^taken, absorption: 0, overkill: 0, glance: 0} = entry = nano_virus_entry(shielded)
    assert entry.damage == total - taken

    assert %{shield: 0, absorption: 3, overkill: 0, glance: 0} = entry = nano_virus_entry(absorbing(foe, 3))
    assert entry.damage == total - 3

    # As in a plain damage entry, the damage includes what the kill did not need.
    left = total - 2

    assert %{shield: 0, absorption: 0, overkill: 2, glance: 0} = entry = nano_virus_entry(%{foe | health: left})
    assert entry.damage == total

    # GlanceChance 100%, BaseGlanceAmount 30%.
    glancing = %{foe | properties: Map.merge(foe.properties, %{@base_glance_chance => 1.0, @base_glance_amount => 0.3})}

    assert %{shield: 0, absorption: 0, overkill: 0, glance: glance} = entry = nano_virus_entry(glancing)
    assert glance > 0
    assert entry.damage + glance == total
  end

  # Elyona the Mad (52295) is on the list of creatures a Transference of their own heals: for all it took, shield and
  # absorb included (GitHub #3673). Another creature is healed by none.
  for {name, id, heals?} <- [{"Elyona the Mad", 52_295, true}, {"a creature that is not on the list", 33_049, false}] do
    test "a direct Transference of #{name}: what it heals, in its one entry" do
      # (the spell costs 10 Suit Power, which a creature has none of)
      vitals = Map.new(0..30, &{&1, 1_000.0})
      # (and it looks at its foe, as a creature that fights does: the spell hits what stands before it)
      caster = Map.merge(creature(5.0), %{creature_id: unquote(id), health: 500, vitals: vitals, rotation: {:math.pi(), 0.0, 0.0}})
      foe = player(1, %{shield: 5_000, max_shield: 5_000, health: 100_000, max_health: 100_000})
      foe = absorbing(%{foe | properties: Map.put(foe.properties, @shield_mitigation_max, 0.25)}, 3)
      actions = run(%{spell4_id: @nano_dart, target_id: foe.guid, user_initiated: false}, caster, [foe])
      [bin] = for {:server_combat_log, bin} <- packets(actions), entry_type(bin) == 15, do: bin
      entry = decode_transference(bin)
      assert entry.damage > 0 and entry.shield > 0 and entry.absorption == 3

      landed = actions ++ for {:impact, _, _, l, _} <- actions, a <- l, do: a
      healed = for {:heal, guid, n} when guid == caster.guid <- landed, do: n

      if unquote(heals?) do
        heal = trunc((entry.damage + entry.shield + 3) * 0.5)
        assert [%{amount: ^heal, vital: 1}] = entry.heals
        assert healed == [heal]
      else
        assert entry.heals == []
        assert healed == []
      end
    end
  end

  defp absorbing(foe, amount), do: Map.merge(foe, %{absorb: amount, absorb_pools: [amount]})

  defp nano_virus_entry(foe) do
    stalker = player(5, %{health: 500})
    actions = run(%{spell4_id: @nano_virus, target_id: foe.guid}, stalker, [foe])
    [bin] = for {:server_combat_log, bin} <- packets(actions), entry_type(bin) == 15, do: bin
    decode_transference(bin)
  end

  # What a Transference heals, by what took its hit (WildStar Logs, single hits and heals of players): a shield 167 of
  # 167, an absorb 154 of 155, overkill left out. {name, spell, class, the share it heals}
  for {name, spell4, class, share} <- [
        {"Nano Virus", @nano_virus, 5, 1.0},
        {"Nano Dart", @nano_dart, 5, 0.5},
        {"Psychic Frenzy", 55_377, 3, 0.25}
      ] do
    test "#{name} heals for what a shield or an absorb took, and not for overkill" do
      hit = fn foe -> drain(player(unquote(class), %{health: 500}), unquote(spell4), foe) end
      foe = creature(5.0)
      %{entry: %{damage: total}} = plain = hit.(foe)
      whole = trunc(total * unquote(share))
      assert whole > 5
      assert plain.healed == whole

      shielded =
        Map.merge(foe, %{
          shield: 5_000,
          max_shield: 5_000,
          properties: Map.put(foe.properties, @shield_mitigation_max, 0.25)
        })

      assert %{entry: %{shield: taken} = entry, healed: ^whole} = hit.(shielded)
      assert taken > 0
      assert [%{amount: ^whole}] = entry.heals

      # An absorb that takes the whole hit: no damage, and the whole heal.
      assert %{entry: %{damage: 0, absorption: ^total} = entry, healed: ^whole} =
               hit.(absorbing(foe, 1_000_000))

      assert [%{amount: ^whole}] = entry.heals

      killed = trunc(20 * unquote(share))
      assert %{entry: %{overkill: overkill} = entry, healed: ^killed} = hit.(%{foe | health: 20})
      assert overkill == total - 20
      assert [%{amount: ^killed}] = entry.heals
    end

    # The client's CombatLogMultiHeal (type 13), after the Transference (15) and the Multi-Hit (6): 1,593 of 1,595
    # Multi-Hit moments with a heal on WildStar Logs have the event, all 1,371 with one of each heal in this order.
    test "the Multi-Hit of #{name} heals in an entry of its own" do
      caster = player(unquote(class), %{health: 500})

      multi = %{
        caster
        | properties:
            Map.merge(caster.properties, %{154 => 1.0, 112 => 0.3, 29 => 0.0, 60 => 0.0})
      }

      foe = creature(5.0)

      assert %{entry: %{damage: main} = entry, types: [15, 6, 13]} =
               hit = drain(multi, unquote(spell4), foe)

      extra = hit.multi_damage
      assert extra > 0
      own = trunc(main * unquote(share))
      more = trunc(extra * unquote(share))

      assert [%{amount: ^own, overheal: 0}] = entry.heals

      assert %{amount: ^more, overheal: 0, effect_type: 0x0A, spell4_id: unquote(spell4)} =
               hit.multi_heal

      assert {hit.multi_heal.caster_id, hit.multi_heal.target_id} == {caster.guid, caster.guid}
      assert hit.healed == own + more

      # The Multi-Hit's heal gets the health the main hit's has left.
      nearly = %{multi | health: multi.max_health - own - 1}
      assert %{amount: 1, overheal: rest} = drain(nearly, unquote(spell4), foe).multi_heal
      assert rest == more - 1

      # The Multi-Hit's overkill does not heal: the foe has half of its damage left.
      left = div(extra, 2)
      dying = drain(multi, unquote(spell4), %{foe | health: main + left})
      assert dying.multi_damage == extra
      assert %{amount: healed, overheal: 0} = dying.multi_heal
      assert healed == trunc(left * unquote(share))
      assert dying.healed == own + healed

      # An absorb's part of the Multi-Hit heals too.
      assert %{multi_damage: 0, multi_heal: %{amount: ^more}} =
               drain(multi, unquote(spell4), absorbing(foe, 1_000_000))

      # So does a creature's shield's part, which takes its share of the Multi-Hit as of the hit.
      shielded =
        Map.merge(foe, %{
          shield: 5_000,
          max_shield: 5_000,
          properties: Map.put(foe.properties, @shield_mitigation_max, 0.25)
        })

      hit = drain(multi, unquote(spell4), shielded)
      assert hit.multi_damage == extra - trunc(extra * 0.25)
      assert %{amount: ^more, overheal: 0} = hit.multi_heal
      assert hit.healed == own + more
    end
  end

  # Energy Siphon (the shield rune's proc): dataBits01 2, "heal your shields for the same amount" (text 702703). On
  # WildStar Logs its heal is overheal when the shield is full (385 heals with health missing) and none at full health
  # with shield missing (276).
  @energy_siphon 82_335
  test "Energy Siphon restores its caster's shield, not health, up to the shield's maximum" do
    foe = creature(5.0)
    hurt = player(5, %{health: 500, shield: 100, max_shield: 5_000})

    assert %{entry: %{damage: total, heals: [heal]}, healed: 0, shielded: total} = drain(hurt, @energy_siphon, foe)
    assert total > 3
    # The Vital ShieldCapacity (3 in the client's CodeEnumVital; 2 is Breath).
    assert heal == %{unit: hurt.guid, amount: total, vital: 3, overheal: 0, absorption: 0}

    # A broken shield too, as any shield heal.
    assert %{shielded: ^total, healed: 0} = drain(%{hurt | shield: 0}, @energy_siphon, foe)

    assert %{entry: %{heals: [%{amount: 3, vital: 3, overheal: rest}]}} =
             drain(%{hurt | shield: 4_997}, @energy_siphon, foe)

    assert rest == total - 3

    assert %{entry: %{heals: [%{amount: 0, vital: 3, overheal: ^total}]}, healed: 0} =
             drain(%{hurt | shield: 5_000}, @energy_siphon, foe)
  end

  test "Energy Siphon's Multi-Hit restores the shield too, from what the hit's part leaves" do
    foe = creature(5.0)
    caster = player(5, %{health: 500, shield: 100, max_shield: 5_000})
    multi = %{caster | properties: Map.merge(caster.properties, %{154 => 1.0, 112 => 0.3, 29 => 0.0, 60 => 0.0})}

    assert %{entry: %{damage: main}, types: [15, 6, 13], healed: 0} = hit = drain(multi, @energy_siphon, foe)
    extra = hit.multi_damage
    assert extra > 1
    assert hit.shielded == main + extra
    # (not HealShields: the logs' 105 such heals with an amount came from an entry of another type)
    assert %{amount: ^extra, overheal: 0, effect_type: 0x0A} = hit.multi_heal

    nearly = %{multi | shield: multi.max_shield - main - 1}
    assert %{amount: 1, overheal: rest} = drain(nearly, @energy_siphon, foe).multi_heal
    assert rest == extra - 1
  end

  # Designed: only players drain. (On WildStar Logs creatures' Transferences healed them too.)
  test "a creature's Transference deals its damage and heals nothing" do
    foe = creature(5.0)
    actions = run(%{spell4_id: 60_357, target_id: foe.guid}, player(5, %{health: 500}), [foe])
    # The Stalker's hit as it lands, then the same one struck by a creature.
    [hit] = for {:impact, _, _, landed, _} <- actions, {:resolve_hit, _, hit} <- landed, do: hit

    [healed, bare] =
      for type <- [:player, :creature] do
        landed = Caster.resolve_hit(foe, put_in(hit.caster.type, type))
        [entry] = for {:to_all, :server_combat_log, bin} <- landed, entry_type(bin) == 15, do: decode_transference(bin)
        {entry.damage, length(entry.heals), Enum.count(landed, &(elem(&1, 0) in [:heal, :heal_shield]))}
      end

    assert {damage, 1, 1} = healed
    assert damage > 0
    assert bare == {damage, 0, 0}
  end

  # Each foe's line is capped at the health the foes before it left missing.
  test "the heals of a Transference on several foes add up to the health its caster gains" do
    foes = for n <- 0..1, do: %{creature(3.0 + n) | guid: creature(5.0).guid + n}
    caster = player(3, %{health: 500})
    lines = &drain_lines(&1, 55_377, foes)

    assert [%{amount: first, overheal: 0}, %{amount: second, overheal: 0}] = lines.(caster)
    assert first > 1 and second > 2

    nearly = %{caster | health: caster.max_health - first - 1}
    assert [%{amount: ^first, overheal: 0}, %{amount: 1, overheal: rest}] = lines.(nearly)
    assert rest == second - 1
  end

  defp drain_lines(caster, spell4, [foe | _] = foes) do
    actions = run(%{spell4_id: spell4, target_id: foe.guid}, caster, foes)

    for {:server_combat_log, bin} <- packets(actions), entry_type(bin) == 15, heal <- decode_transference(bin).heals, do: heal
  end

  # One Transference hit of `spell4` on `foe`, landed: its log entries, their types in order, and the health it gives.
  defp drain(caster, spell4, foe) do
    actions = %{spell4_id: spell4, target_id: foe.guid} |> run(caster, [foe]) |> landed(foe)

    logs =
      for {:to_all, :server_combat_log, bin} <- actions,
          entry_type(bin) in [3, 6, 12, 13, 15],
          do: bin

    find = fn type -> Enum.find(logs, &(entry_type(&1) == type)) end

    %{
      types: Enum.map(logs, &entry_type/1),
      entry: decode_transference(find.(15)),
      multi_damage: if(bin = find.(6), do: first_amount(bin)),
      multi_heal: if(bin = find.(13), do: decode_heal(bin)),
      healed: Enum.sum(for {:heal, guid, n} when guid == caster.guid <- actions, do: n),
      shielded: Enum.sum(for {:heal_shield, guid, n} when guid == caster.guid <- actions, do: n)
    }
  end

  # The actions with each timed hit's own, settled against `victim`.
  defp landed(actions, victim) do
    actions
    |> Enum.flat_map(fn
      {:impact, _ms, _guid, landed, _blocked} -> landed
      action -> [action]
    end)
    |> Enum.flat_map(fn
      {:resolve_hit, _guid, hit} -> Caster.resolve_hit(victim, hit)
      action -> [action]
    end)
  end

  defp first_amount(bin) do
    {:ok, _type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
    {:ok, amount, _r} = PacketReader.read_uint32(r)
    amount
  end

  # CombatLogHeal and CombatLogMultiHeal (the client's unpack 0x14009f580).
  defp decode_heal(bin) do
    layout = [
      type: 6,
      amount: 32,
      overheal: 32,
      absorption: 32,
      effect_type: 8,
      caster_id: 32,
      target_id: 32,
      spell4_id: 18,
      combat_result: 4
    ]

    {fields, _r} =
      Enum.map_reduce(layout, PacketReader.new(bin), fn {name, bits}, r ->
        {:ok, value, r} = PacketReader.read_bits(r, bits)
        {{name, value}, r}
      end)

    Map.new(fields)
  end

  defp entry_type(bin) do
    {:ok, type, _} = PacketReader.read_bits(PacketReader.new(bin), 6)
    type
  end

  # CombatLogTransference (type 15, the client's unpack 0x14009f6b0): the damage after mitigation
  # (uint32), the damage type (3 bits), the shield, absorption, overkill and glance amounts (uint32 each), the
  # vulnerable bit, the number of heals (uint32), each heal (unit healed, amount, vital 5 bits, overheal,
  # absorption) and the cast data.
  defp decode_transference(bin) do
    r = PacketReader.new(bin)
    {:ok, 15, r} = PacketReader.read_bits(r, 6)
    {:ok, damage, r} = PacketReader.read_uint32(r)
    {:ok, damage_type, r} = PacketReader.read_bits(r, 3)
    {:ok, shield, r} = PacketReader.read_uint32(r)
    {:ok, absorption, r} = PacketReader.read_uint32(r)
    {:ok, overkill, r} = PacketReader.read_uint32(r)
    {:ok, glance, r} = PacketReader.read_uint32(r)
    {:ok, _vulnerable, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {heals, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, amount, r} = PacketReader.read_uint32(r)
        {:ok, vital, r} = PacketReader.read_bits(r, 5)
        {:ok, overheal, r} = PacketReader.read_uint32(r)
        {:ok, absorption, r} = PacketReader.read_uint32(r)

        heal = %{unit: unit, amount: amount, vital: vital, overheal: overheal, absorption: absorption}

        {heal, r}
      end)

    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, target, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _result, _r} = PacketReader.read_bits(r, 4)

    %{
      damage: damage,
      damage_type: damage_type,
      shield: shield,
      absorption: absorption,
      overkill: overkill,
      glance: glance,
      heals: heals,
      caster_id: caster,
      target_id: target,
      spell4_id: spell4
    }
  end
end
