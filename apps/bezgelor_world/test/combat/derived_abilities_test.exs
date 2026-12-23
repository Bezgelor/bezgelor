defmodule BezgelorWorld.Combat.DerivedAbilitiesTest do
  @moduledoc """
  The abilities a rule gives the group bosses no source lists (`creature_abilities.json`, source `derived`,
  `tools/ground_truth/creature_abilities.py`), and those of Warlord Vogor and Darkwitch Hevika. The tool holds back what
  takes too much of a player's health by its own port of the damage formula; here the server's own modules check it,
  the ticks of a lasting row counted from the aura it puts on the player (`Spell.Caster`, `Spell.Auras`):
  for every boss, level and class in quest gear no hit takes more than 40 % of the health and no whole cast more than
  80 %, and one of more than 40 % leaves a player a second to step out of its telegraph. What the tool says a spell takes
  (`held_back`) is what the server deals, magic damage included. In a real zone a boss of each kind hits the player in
  front of it, who survives, and nobody far away.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.EncounterSim.Kit

  alias BezgelorWorld.Spell.{
    Auras,
    CastMethod,
    Caster,
    DamageCalculator,
    InterruptArmor,
    PlayerProperties
  }

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance}

  @vogor 22_356
  @hevika 22_355
  @classes [1, 2, 3, 4, 5, 7]

  # Spell4Effects types: Transference, Damage, DistanceDependentDamage, DistributedDamage; Proxy.
  @damages [0x05, 0x08, 0x0C, 0x21]
  @proxy 0x1A
  @hits_others 0x6

  # The tool's limits; the highest roll of a hit is 102 % of its value.
  @most_per_hit 0.40 * 1.02
  @most_per_cast 0.80 * 1.02
  # Rounding: the server rounds every hit to a whole number.
  @rounding 0.005
  # A whole cast over 40 % leaves this long from its first telegraph to its first hit: 1 s, and 0.2 s to see it.
  @most_unhurried 0.40
  @least_time_ms 1_200

  @tool Path.expand("../../../../tools/ground_truth/creature_damage.py", __DIR__)
  @data Path.expand("../../../bezgelor_data/priv/data/creature_abilities.json", __DIR__)

  @pos {1000.0, 10.0, 1000.0}

  setup do
    CreatureAbilities.reload()
    :ok
  end

  defp bosses do
    derived = for {id, {:derived, spells}} <- CreatureAbilities.index(), do: {id, spells}
    for(id <- [@vogor, @hevika], do: {id, CreatureAbilities.spell_ids(id)}) ++ Enum.sort(derived)
  end

  defp levels(creature_id) do
    {:ok, %{minLevel: low, maxLevel: high}} = Store.get_creature_full(creature_id)
    low..max(low, high)
  end

  # The rows of a cast that hit others, as `{ms after the first cast starts, row, how often it strikes}`: each
  # execution's, and those of the spells its Proxy rows cast.
  defp rows(spell4_id, start \\ 0) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    effects = Store.get_spell4_effects(spell4_id)
    delay = effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)

    for step <- CastMethod.schedule(spell, (spell.cast_time || 0) + delay).steps,
        effect <- effects,
        CastMethod.in_phase?(effect, step.phase),
        row <- row(effect, spell, start + step.at),
        do: row
  end

  defp row(%{effectType: @proxy} = effect, _spell, at) do
    # Neither is among these spells: a Proxy that repeats, or one that names a Spell4Base.
    assert (Map.get(effect, :tickTime) || 0) == 0 and Map.get(effect, :dataBits08) != 1

    case Store.get(:spells, Map.get(effect, :dataBits00) || 0) do
      {:ok, child} -> rows(child.id, at)
      _ -> []
    end
  end

  defp row(effect, spell, at) do
    if effect.effectType in @damages and
         Bitwise.band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0,
       do: [{at, effect, ticks(effect, spell)}],
       else: []
  end

  # When a cast's telegraphs appear, those of the spells its Proxy rows cast included.
  defp drawn(spell4_id, start \\ 0) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    effects = Store.get_spell4_effects(spell4_id)
    delay = effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)

    own =
      for row <- Store.get_spell4_telegraphs(spell4_id),
          do: start + (Map.get(row, :telegraphTimeStartMs) || 0)

    proxied =
      for step <- CastMethod.schedule(spell, (spell.cast_time || 0) + delay).steps,
          %{effectType: @proxy, dataBits00: id} = effect <- effects,
          CastMethod.in_phase?(effect, step.phase),
          match?({:ok, _}, Store.get(:spells, id)),
          at <- drawn(id, start + step.at),
          do: at

    own ++ proxied
  end

  # How often a damage row strikes the unit it lands on: once, or at every tick of the aura the server puts on it.
  defp ticks(effect, spell) do
    unit = %{
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      level: 50,
      health: 1_000_000,
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }

    # The faction pair of `Spell.PrimaryTargetReachTest`: at war.
    caster =
      Map.merge(unit, %{
        guid: 0x4000_0001,
        type: :creature,
        entity_type: 0,
        creature_id: 73_465,
        faction: 1442
      })

    victim = Map.merge(unit, %{guid: 0x2000_0001, type: :player, entity_type: 20, faction: 166})
    target = %{unit: victim, flags: 0x7, effects: []}
    world = %{effect_id: fn -> 1 end, random: fn low, _high -> low end}

    {_targets, actions, _proxies} =
      effect
      |> Caster.bound_periodic_damage(spell)
      |> Caster.run_effect(spell, caster, {[target], [], []}, world)

    case for({:apply_aura, _guid, aura} <- actions, do: aura) do
      [] ->
        1

      [aura] ->
        {auras, _events} = Auras.add(Auras.new(), aura, 0)

        # Past its end no more come due.
        {_auras, struck} =
          Enum.reduce(0..(aura.duration + 1_000)//50, {auras, 0}, fn now, {auras, struck} ->
            {auras, due} = Auras.advance_ticks(auras, now)
            {auras, struck + length(due)}
          end)

        struck
    end
  end

  defp boss(creature_id, level) do
    health = CreatureProperties.max_health(creature_id, level)

    %{
      type: :creature,
      entity_type: 0,
      creature_id: creature_id,
      level: level,
      health: health,
      max_health: health,
      shield: 0,
      max_shield: 0,
      properties: CreatureProperties.properties(creature_id, level)
    }
  end

  defp victim(class, level) do
    gear = Kit.gear(class, level, :quest)

    properties =
      PlayerProperties.for_character(%{class: class, level: level, equipped: gear}, gear)

    health = PlayerProperties.max_health(properties)

    # No shield, and no luck: no deflect and no glance.
    %{
      type: :player,
      entity_type: 20,
      level: level,
      health: health,
      max_health: health,
      shield: 0,
      max_shield: 0,
      properties: Map.merge(properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})
    }
  end

  # The highest spread, and every chance missed.
  defp worst_roll(95, high), do: high - 1
  defp worst_roll(_low, high), do: high

  # The value itself, as the tool counts it, and every chance missed.
  defp plain_roll(95, _high), do: 100
  defp plain_roll(_low, high), do: high

  # `{the most that lands at one moment, the whole cast}` as shares of the victim's health.
  defp shares(boss, victim, rows, roll \\ &worst_roll/2) do
    hits =
      for {at, effect, ticks} <- rows do
        {:hit, hit} = DamageCalculator.calculate(boss, victim, effect, random: roll)
        {at, hit.adjusted_damage / victim.max_health, ticks}
      end

    moments = Enum.group_by(hits, &elem(&1, 0), &elem(&1, 1))

    {moments |> Map.values() |> Enum.map(&Enum.sum/1) |> Enum.max(fn -> 0.0 end),
     Enum.sum(for {_at, share, ticks} <- hits, do: share * ticks)}
  end

  test "every ability on the lists is one the server casts: none is held back for want of a warning" do
    for {id, spells} <- bosses() do
      swings = CreatureCombat.auto_attacks(id)

      cast =
        for %{spell4_id: spell} <- CreatureAbilityRotation.for_creature(id, swings), do: spell

      assert Enum.sort(cast) == Enum.sort(spells), "creature #{id}"
      assert CreatureAbilityRotation.held_back(id, swings) == [], "creature #{id}"
    end
  end

  test "no hit takes more than 40 % of the health of a player of the boss's level, no whole cast more than 80 %" do
    rows = for {_id, spells} <- bosses(), spell <- spells, into: %{}, do: {spell, rows(spell)}

    victims =
      for level <- Enum.uniq(Enum.flat_map(bosses(), fn {id, _} -> Enum.to_list(levels(id)) end)),
          into: %{},
          do: {level, for(class <- @classes, do: {class, victim(class, level)})}

    too_much =
      for {id, spells} <- bosses(),
          level <- levels(id),
          boss = boss(id, level),
          spell <- spells,
          {class, victim} <- victims[level],
          {hit, whole} = shares(boss, victim, rows[spell]),
          hit > @most_per_hit + @rounding or whole > @most_per_cast + @rounding,
          do: {id, spell, level, class, Float.round(hit, 3), Float.round(whole, 3)}

    assert too_much == []
    # Every ability deals damage: a list of spells that do nothing would pass the limits.
    for {spell, rows} <- rows, do: assert(rows != [], "spell #{spell} has no damage row")
  end

  test "a cast that takes more than 40 % leaves a player a second to get out of its telegraph" do
    hurried =
      for {id, {:derived, spells}} <- CreatureAbilities.index(),
          spell <- spells,
          rows = rows(spell),
          [_ | _] = drawn <- [drawn(spell)],
          left = (rows |> Enum.map(&elem(&1, 0)) |> Enum.min()) - Enum.min(drawn),
          left < @least_time_ms,
          level <- levels(id),
          boss = boss(id, level),
          class <- @classes,
          {_hit, whole} = shares(boss, victim(class, level), rows, &plain_roll/2),
          whole > @most_unhurried + @rounding,
          uniq: true,
          do: {id, spell, left}

    assert hurried == []
  end

  test "the tool reads the resists and mitigation offsets the server reads" do
    [table] = Regex.run(~r/^SCHOOLS = \{(.+)\}$/m, File.read!(@tool), capture: :all_but_first)

    schools =
      for [_, type, resist, offset] <- Regex.scan(~r/(\d+): \((\d+), (\d+)\)/, table),
          do: {String.to_integer(type), String.to_integer(resist), String.to_integer(offset)}

    assert Enum.map(schools, &elem(&1, 0)) == [1, 2, 3]

    against = fn type, properties ->
      DamageCalculator.mitigation(%{level: 50, properties: properties}, type)
    end

    for {type, resist, offset} <- schools do
      assert against.(type, %{}) == 0.0
      assert_in_delta against.(type, %{offset => 0.1}), 0.1, 1.0e-6
      assert against.(type, %{resist => 1_000.0}) > 0.0
      # Each is the school's own: the other two do not count it.
      for {other, _, _} <- schools, other != type do
        assert against.(other, %{offset => 0.1, resist => 1_000.0}) == 0.0
      end
    end
  end

  test "the states the tool counts as lost control are the server's" do
    [table] = Regex.run(~r/^HARD_CC = \{(.+)\}$/m, File.read!(@tool), capture: :all_but_first)
    hard = for [_, state] <- Regex.scan(~r/(\d+): '/, table), do: String.to_integer(state)

    # These interrupt a cast too, and the player keeps moving or is only moved: Silence, Disorient, Blind,
    # Knockback, Pushback, Pull, PositionSwitch, Interrupt.
    others = [4, 11, 15, 16, 17, 18, 19, 22]
    assert Enum.filter(0..63, &InterruptArmor.interrupt?/1) -- others == Enum.sort(hard)
  end

  test "what the tool says a held back spell takes is what the server deals" do
    held = @data |> File.read!() |> Jason.decode!() |> Map.fetch!("held_back")

    said =
      for {creature, spells} <- held,
          {spell, reason} <- spells,
          [_, kind, percent, level] <- [
            Regex.run(
              ~r/^(one hit|a whole cast) takes (\d+) % of the health at level (\d+)/,
              reason
            )
          ],
          do:
            {String.to_integer(creature), String.to_integer(spell), kind,
             String.to_integer(percent), String.to_integer(level)}

    plain = &plain_roll/2

    apart =
      for {id, spell, kind, percent, level} <- said,
          rows = rows(spell),
          # Every strike is rounded to a whole number, three times on its way.
          strikes = Enum.sum(for {_at, _row, ticks} <- rows, do: ticks),
          boss = boss(id, level),
          victims = for(class <- @classes, do: victim(class, level)),
          {hit, whole} =
            victims
            |> Enum.map(&shares(boss, &1, rows, plain))
            |> Enum.unzip()
            |> then(fn {hits, wholes} -> {Enum.max(hits), Enum.max(wholes)} end),
          server = 100 * if(kind == "one hit", do: hit, else: whole),
          least = victims |> Enum.map(& &1.max_health) |> Enum.min(),
          abs(server - percent) > 1 + 300 * strikes / least,
          do: {id, spell, kind, percent, Float.round(server, 1)}

    assert apart == []

    # All three schools are among them.
    types =
      for {_, spell, _, _, _} <- said, {_, row, _} <- rows(spell), uniq: true, do: Map.get(row, :damageType)

    assert Enum.all?([1, 2, 3], &(&1 in types))
  end

  test "a row that lasts its spell counts with every tick: Plasma Slam is held back" do
    # The Calcified Augmented Gronyx's Plasma Slam (70632) casts 70633: a tick every 0.5 s, no durationTime, flag 0x2,
    # in a spell of 5 s. The tenth part of it passes the limits, the whole takes more than a player has.
    assert [{_at, _row, 10}] = rows(70_632)

    # Shock Ring: 11.5 s, a tick every 0.5 s. The bleed of Double Strike has a time of its own, 6 s, a tick every 2 s.
    # The ring stays on whoever it catches, so the Arid Vortex does not cast it (LEFT_OUT in the tool).
    assert [{_, _, 23}] = rows(65_456)
    refute 65_456 in CreatureAbilities.spell_ids(62_042)
    assert [{_, _, 3}] = rows(43_759)

    level = Enum.max(levels(62_113))
    boss = boss(62_113, level)

    worst =
      @classes |> Enum.map(&elem(shares(boss, victim(&1, level), rows(70_632)), 1)) |> Enum.max()

    assert worst > 1.0
    refute 70_632 in CreatureAbilities.spell_ids(62_113)
  end

  describe "in a real zone" do
    setup do
      # The test's connection is no viewer of the creature, so it sees the whole zone (range 0).
      previous_view = Application.get_env(:bezgelor_world, :player_view)
      Application.put_env(:bezgelor_world, :player_view, range: 0.0)
      packet_log(false)
      {zone, world_id} = start_zone()

      on_exit(fn ->
        if previous_view,
          do: Application.put_env(:bezgelor_world, :player_view, previous_view),
          else: Application.delete_env(:bezgelor_world, :player_view)
      end)

      {:ok, zone: zone, world_id: world_id}
    end

    defp spells_of(spell4_id) do
      proxied =
        for %{effectType: @proxy, dataBits00: id} <- Store.get_spell4_effects(spell4_id), do: id

      [spell4_id | proxied]
    end

    # An Esper (light armor) in quest gear 4 m in front of the boss, another 80 m away, and `spell` the first of the
    # boss's abilities to come up.
    defp stand_in(ctx, creature_id, spell) do
      level = Enum.max(levels(creature_id))
      gear = Kit.gear(3, level, :quest)
      dressed = [class: 3, level: level, equipped: gear]
      near = enter_player(ctx.zone, 1, [position: @pos] ++ dressed)
      far = enter_player(ctx.zone, 2, [position: ahead(@pos, 0.0, -80.0)] ++ dressed)
      full = player(ctx.zone, near).health
      assert full == player(ctx.zone, near).max_health and full > 200 * level

      boss =
        spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0),
          creature_id: creature_id,
          health: 1_000_000,
          level: level
        )

      view(boss, zone_state(ctx.zone).player_info[near].connection)
      flush_sent()

      now = System.monotonic_time(:millisecond)

      ready =
        creature_id
        |> CreatureAbilities.spell_ids()
        |> Map.new(&{&1, now + 60_000})
        |> Map.put(spell, now - 1)

      :ok = Instance.update_creature(ctx.zone, boss, &Map.put(&1, :ability_ready, ready))
      Instance.creature_enter_combat(ctx.zone, boss, near)

      {:ok, row} = Store.get(:spells, spell)
      last = CastMethod.schedule(row, row.cast_time || 0).steps |> List.last()
      packets = collect(last.at + 2_500, 1)
      own = spells_of(spell)

      hits =
        for {^boss, target, id, amount} <-
              SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets),
            id in own,
            do: {target, amount}

      assert Enum.any?(hits, &match?({^near, amount} when amount > 0, &1)),
             "#{creature_id}'s #{spell} never hit the player in front of it"

      assert Enum.all?(hits, fn {target, _} -> target == near end), "somebody else was hit"
      assert Enum.sum(for {^near, amount} <- hits, do: amount) < full

      assert player(ctx.zone, near).health > 0, "a player at full health died of one cast"
      assert player(ctx.zone, far).health == player(ctx.zone, far).max_health
    end

    # A swordsman, a mammodin, a Triton guard (magic damage), a stemdragon, a spider's web, a pumera; and Hevika.
    for {creature, name, spells} <- [
          {17_908, "Crimson Trabant", [49_792, 51_383]},
          {58_278, "Ultraform Charger", [55_154]},
          {58_258, "Ultraform Triton", [71_966]},
          {58_259, "Ultraform Lasher", [57_624]},
          {62_106, "Skittering Slayer", [52_756]},
          {61_503, "Whitepaw Predator", [33_810, 33_969]},
          {@hevika, "Darkwitch Hevika", [55_848]}
        ],
        spell <- spells do
      test "#{name}'s #{spell} hits the player in front of it, who survives, and nobody 80 m away",
           ctx do
        assert unquote(spell) in CreatureAbilities.spell_ids(unquote(creature))
        stand_in(ctx, unquote(creature), unquote(spell))
      end
    end

    # Public event 532 (Hidden Protostar Warehouse) places six Darkspur Enforcers that attack at once: two each for a
    # group of three. The rule gives them Double Strike as well, and the two would take a player down in about 15 s.
    test "a player with two Darkspur Enforcers on them stands in all they do for 16 s and lives",
         ctx do
      enforcer = 61_751
      assert CreatureAbilities.spell_ids(enforcer) == [34_131]
      level = Enum.max(levels(enforcer))
      gear = Kit.gear(3, level, :quest)

      near =
        enter_player(ctx.zone, 1, position: @pos, class: 3, level: level, equipped: gear)

      full = player(ctx.zone, near).health

      for yaw <- [0.0, :math.pi()] do
        boss =
          spawn_creature(ctx.world_id, ahead(@pos, yaw, 3.0),
            creature_id: enforcer,
            health: 1_000_000,
            level: level
          )

        view(boss, zone_state(ctx.zone).player_info[near].connection)
        Instance.creature_enter_combat(ctx.zone, boss, near)
      end

      collect(16_000, 1)
      left = player(ctx.zone, near).health
      assert left < full, "nobody hit the player"
      assert left > 0
    end
  end
end
