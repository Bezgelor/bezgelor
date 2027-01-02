defmodule BezgelorWorld.Combat.DerivedAbilitiesTest do
  @moduledoc """
  The abilities a rule gives the group bosses no source lists (`creature_abilities.json`, source `derived`,
  `tools/ground_truth/creature_abilities.py`), and those of Warlord Vogor and Darkwitch Hevika. The tool holds back
  what takes too much of a player's health by its own port of the damage formula; here the server's own modules check
  it, the ticks of a lasting row counted from the aura it puts on the player (`Spell.Caster`, `Spell.Auras`): for
  every boss, level and class in quest gear no hit takes more than 40 % of the health and no whole cast more than
  80 %, and one of more than 40 % leaves a player a second to step out of its telegraph. A cast is counted at the place
  where it takes the most (`Telegraph.inside?/3`): phases that hit different places do not add up. A player who runs
  straight away at the first hit, and with a wave that moves outward, loses no more than 80 % either. What the tool
  says a spell takes (`held_back`) is what the server deals, magic damage included. In a real zone a boss of each kind
  hits the player in front of it, who survives, and nobody far away.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.EncounterSim.Kit

  alias BezgelorWorld.Spell.{
    Auras,
    CastMethod,
    Caster,
    DamageCalculator,
    InterruptArmor,
    PlayerProperties,
    TelegraphRows,
    Unit
  }

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, Instance}

  @vogor 22_356
  @hevika 22_355
  @classes [1, 2, 3, 4, 5, 7]

  # Spell4Effects types: Transference, Damage, DistanceDependentDamage, DistributedDamage; Proxy.
  @damages [0x05, 0x08, 0x0C, 0x21]
  @proxy 0x1A
  @forced_move 0x03
  @cc_state_set 0x04
  # Spell4Effects targetFlags: the primary target; it or the units in a telegraph. TelegraphDamage targetTypeFlags: placed
  # at the target.
  @primary 0x2
  @hits_others 0x6
  @at_target 0x2
  # CCState: Knockback, Pushback, Pull, PositionSwitch.
  @moved_by [16, 17, 18, 19]

  # The tool's limits; the highest roll of a hit is 102 % of its value.
  @most_per_hit 0.40 * 1.02
  @most_per_cast 0.80 * 1.02
  # Rounding: the server rounds every hit to a whole number.
  @rounding 0.005
  # A whole cast over 40 % leaves this long from its first telegraph to its first hit: 1 s, and 0.2 s to see it.
  @most_unhurried 0.40
  @least_time_ms 1_200
  # Hits closer together than this are one, and the metres between the places tried, as in the tool.
  @one_blow_ms 200
  @step 0.25
  # A runner, as in the tool: metres a second (`EncounterSim.Bot`), metres between the places they start from, directions.
  @run_speed 7.0
  @run_step 0.5
  @run_ways 24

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

  # The rows of a cast that hit others, as `{ms after the first cast starts, row, how often it strikes, where}`: each
  # execution's, and those of the spells its Proxy rows cast. `where`: `[{spell, phase}]`, whose telegraphs a player has
  # to stand in to be hit, or `[]` when the row lands wherever they are. A proxied spell's own telegraphs are placed when it
  # is cast, wherever the boss is by then: they count as everywhere.
  defp rows(spell4_id),
    do:
      for({_, effect, _, _} = row <- all_rows(spell4_id), effect.effectType in @damages, do: row)

  defp all_rows(spell4_id, start \\ 0, within \\ nil) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    effects = Store.get_spell4_effects(spell4_id)
    delay = effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)

    for step <- CastMethod.schedule(spell, (spell.cast_time || 0) + delay).steps,
        effect <- effects,
        CastMethod.in_phase?(effect, step.phase),
        where = within || where(spell4_id, step.phase, effect, effects),
        row <- row(effect, spell, start + step.at, where),
        do: row
  end

  defp row(%{effectType: @proxy} = effect, _spell, at, where) do
    # Neither is among these spells: a Proxy that repeats, or one that names a Spell4Base.
    assert (Map.get(effect, :tickTime) || 0) == 0 and Map.get(effect, :dataBits08) != 1

    case Store.get(:spells, Map.get(effect, :dataBits00) || 0) do
      {:ok, child} -> all_rows(child.id, at, where)
      _ -> []
    end
  end

  defp row(effect, spell, at, where) do
    cond do
      not hits_others?(effect) -> []
      effect.effectType in @damages -> [{at, effect, ticks(effect, spell), where}]
      true -> [{at, effect, 0, where}]
    end
  end

  defp hits_others?(effect),
    do: Bitwise.band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0

  # `Caster.select_targets/5` for a creature: an execution without a telegraph hits its target anywhere, and so does a row
  # for the target itself, unless every such row of the spell names the telegraph too. A Proxy at the boss itself needs
  # nobody in a telegraph.
  defp where(spell4_id, phase, effect, effects) do
    flags = Map.get(effect, :targetFlags) || 0

    follows? =
      Enum.any?(
        effects,
        &(Bitwise.band(Map.get(&1, :targetFlags) || 0, @hits_others) == @primary)
      )

    cond do
      not hits_others?(effect) -> []
      Bitwise.band(flags, @primary) != 0 and follows? -> []
      hit_areas(spell4_id, phase, 0.0) == [] -> []
      true -> [{spell4_id, phase}]
    end
  end

  # The hit areas of an execution round a boss at `{0, 0, 0}`, its target there too.
  defp hit_areas(spell4_id, phase, hit_radius) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    here = {0.0, 0.0, 0.0}

    spell
    |> Caster.telegraphs(%{position: here, rotation: here, hit_radius: hit_radius}, here)
    |> Enum.filter(&CastMethod.in_phase?(&1.telegraph_damage, phase))
    |> TelegraphRows.without_proxy_lanes(spell4_id, phase)
    |> TelegraphRows.hit_areas(phase)
  end

  # For every place that differs, the damage rows that land on a player who stays there for the whole cast. All of them
  # when the cast moves the player before its last hit, or has telegraphs both at the boss and at its target.
  defp places(spell4_id, creature_id) do
    radius = Unit.hit_radius(creature_id)

    once({:places, spell4_id, radius}, fn ->
      rows = rows(spell4_id)
      wheres = rows |> Enum.flat_map(&elem(&1, 3)) |> Enum.uniq()
      areas = Map.new(wheres, fn {id, phase} = where -> {where, hit_areas(id, phase, radius)} end)

      if length(wheres) < 2 or moved?(spell4_id) or placed_apart?(areas) do
        [rows]
      else
        for spot <- spots(areas, radius),
            do: Enum.filter(rows, fn {_, _, _, where} -> where -- spot == [] end)
      end
    end)
  end

  defp moved?(spell4_id) do
    last = spell4_id |> rows() |> Enum.map(&elem(&1, 0)) |> Enum.max()

    Enum.any?(all_rows(spell4_id), fn {at, effect, _, _} ->
      at < last and
        (effect.effectType == @forced_move or
           (effect.effectType == @cc_state_set and
              (Map.get(effect, :dataBits00) || 0) in @moved_by))
    end)
  end

  defp placed_apart?(areas) do
    kinds =
      for {_, telegraphs} <- areas,
          t <- telegraphs,
          uniq: true,
          do: Bitwise.band(Map.get(t.telegraph_damage, :targetTypeFlags) || 0, @at_target)

    length(kinds) > 1
  end

  # The sets of executions that reach a player at the same place.
  defp spots(areas, radius) do
    telegraphs = areas |> Map.values() |> List.flatten() |> Enum.uniq()
    n = ceil(farthest(telegraphs, radius) / @step)

    hit =
      for i <- -n..n, j <- -n..n, uniq: true do
        # Half a step off the middle: no place lies on the edge of a shape with whole or quarter sizes.
        at = {(i + 0.5) * @step, 0.0, (j + 0.5) * @step}
        Enum.filter(telegraphs, &Telegraph.inside?(&1, at, 1.0))
      end

    for here <- hit, uniq: true do
      for {where, telegraphs} <- areas, Enum.any?(telegraphs, &(&1 in here)), do: where
    end
  end

  defp farthest(telegraphs, radius) do
    far =
      for %{telegraph_damage: td, position: {x, _, z}} <- telegraphs do
        # A box reaches as far as its corners.
        Telegraph.reach(td) + (Map.get(td, :param00) || 0) + abs(x) + abs(z)
      end

    Enum.max(far) + radius
  end

  # As `places/2`, for a player who stands still until the first telegraph hits them and then runs straight away, from every
  # place and in every direction. `[]` for a cast that `places/2` counts whole.
  defp runs(spell4_id, creature_id) do
    radius = Unit.hit_radius(creature_id)

    once({:runs, spell4_id, radius}, fn ->
      if length(places(spell4_id, creature_id)) < 2,
        do: [],
        else: spell4_id |> rows() |> Enum.sort_by(&elem(&1, 0)) |> runs_through(radius)
    end)
  end

  defp runs_through(rows, radius) do
    areas =
      for {_, _, _, where} <- rows, {id, phase} = key <- where, into: %{} do
        {key, hit_areas(id, phase, radius)}
      end

    n = ceil(farthest(areas |> Map.values() |> List.flatten(), radius) / @run_step)

    struck? = fn {_, _, _, where}, at ->
      Enum.all?(where, fn key -> Enum.any?(areas[key], &Telegraph.inside?(&1, at, 1.0)) end)
    end

    struck =
      for i <- -n..n,
          j <- -n..n,
          {x, z} = {(i + 0.5) * @run_step, (j + 0.5) * @run_step},
          first =
            Enum.find(rows, fn {_, _, _, where} = row ->
              where != [] and struck?.(row, {x, 0.0, z})
            end),
          way <- 0..(@run_ways - 1),
          uniq: true do
        angle = 2 * :math.pi() * way / @run_ways

        for {{at, _, _, where} = row, k} <- Enum.with_index(rows),
            ran = max(at - elem(first, 0), 0) * @run_speed / 1_000,
            to = {x + :math.sin(angle) * ran, 0.0, z + :math.cos(angle) * ran},
            where == [] or (at >= elem(first, 0) and struck?.(row, to)),
            do: k
      end

    for run <- struck, do: Enum.map(run, &Enum.at(rows, &1))
  end

  # What `fun` gives, worked out once in a test.
  defp once(key, fun) do
    case Process.get(key) do
      nil -> tap(fun.(), &Process.put(key, &1))
      value -> value
    end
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

  # `%{level => [{class, victim}]}` for every level of a boss.
  defp victims do
    for level <- Enum.uniq(Enum.flat_map(bosses(), fn {id, _} -> Enum.to_list(levels(id)) end)),
        into: %{},
        do: {level, for(class <- @classes, do: {class, victim(class, level)})}
  end

  # The highest spread, and every chance missed.
  defp worst_roll(95, high), do: high - 1
  defp worst_roll(_low, high), do: high

  # The value itself, as the tool counts it, and every chance missed.
  defp plain_roll(95, _high), do: 100
  defp plain_roll(_low, high), do: high

  # `{the most that lands at once, the whole cast}` as shares of the victim's health.
  defp shares(boss, victim, rows, roll) do
    hits =
      for {at, effect, ticks, _where} <- rows do
        {:hit, hit} = DamageCalculator.calculate(boss, victim, effect, random: roll)
        {at, hit.adjusted_damage / victim.max_health, ticks}
      end

    blows =
      for {from, _, _} <- hits,
          do:
            Enum.sum(for {at, share, _} <- hits, at in from..(from + @one_blow_ms - 1), do: share)

    {Enum.max(blows, fn -> 0.0 end), Enum.sum(for {_at, share, ticks} <- hits, do: share * ticks)}
  end

  # The same where the cast takes the most.
  defp most(boss, victim, places, roll) do
    {hits, wholes} = places |> Enum.map(&shares(boss, victim, &1, roll)) |> Enum.unzip()
    {Enum.max(hits), Enum.max(wholes)}
  end

  # The same, the places worked out only for a cast that is `over?` a limit with all its hits together.
  defp at_worst(boss, victim, spell, roll, over?) do
    all = shares(boss, victim, once({:rows, spell}, fn -> rows(spell) end), roll)
    if over?.(all), do: most(boss, victim, places(spell, boss.creature_id), roll), else: all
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
    over? = fn {hit, whole} ->
      hit > @most_per_hit + @rounding or whole > @most_per_cast + @rounding
    end

    victims = victims()

    too_much =
      for {id, spells} <- bosses(),
          level <- levels(id),
          boss = boss(id, level),
          spell <- spells,
          {class, victim} <- victims[level],
          {hit, whole} = at_worst(boss, victim, spell, &worst_roll/2, over?),
          over?.({hit, whole}),
          do: {id, spell, level, class, Float.round(hit, 3), Float.round(whole, 3)}

    assert too_much == []
    # Every ability deals damage: a list of spells that do nothing would pass the limits.
    for {_id, spells} <- bosses(), spell <- spells, uniq: true do
      assert rows(spell) != [], "spell #{spell} has no damage row"
    end
  end

  test "the same limits hold for a player who runs straight away at the first hit" do
    over? = fn {hit, whole} ->
      hit > @most_per_hit + @rounding or whole > @most_per_cast + @rounding
    end

    victims = victims()

    too_much =
      for {id, spells} <- bosses(),
          spell <- spells,
          level <- levels(id),
          boss = boss(id, level),
          {class, victim} <- victims[level],
          all = once({:rows, spell}, fn -> rows(spell) end),
          over?.(shares(boss, victim, all, &worst_roll/2)),
          run <- runs(spell, id),
          {hit, whole} = shares(boss, victim, run, &worst_roll/2),
          over?.({hit, whole}),
          uniq: true,
          do: {id, spell, level, class, Float.round(hit, 3), Float.round(whole, 3)}

    assert too_much == []
  end

  test "a cast that takes more than 40 % leaves a player a second to get out of its telegraph" do
    over? = fn {_hit, whole} -> whole > @most_unhurried + @rounding end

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
          over?.(at_worst(boss, victim(class, level), spell, &plain_roll/2, over?)),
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
              ~r/^(one hit|a whole cast|a cast) takes (\d+) % of the health at level (\d+)/,
              reason
            )
          ],
          who = if(reason =~ "from a player who runs along", do: :runs, else: :stays),
          do:
            {String.to_integer(creature), String.to_integer(spell), {kind, who},
             String.to_integer(percent), String.to_integer(level)}

    plain = &plain_roll/2

    apart =
      for {id, spell, {kind, who}, percent, level} <- said,
          # Every strike is rounded to a whole number, three times on its way.
          strikes = Enum.sum(for {_at, _row, ticks, _where} <- rows(spell), do: ticks),
          boss = boss(id, level),
          victims = for(class <- @classes, do: victim(class, level)),
          {hit, whole} =
            victims
            |> Enum.map(
              &most(
                boss,
                &1,
                if(who == :runs, do: runs(spell, id), else: places(spell, id)),
                plain
              )
            )
            |> Enum.unzip()
            |> then(fn {hits, wholes} -> {Enum.max(hits), Enum.max(wholes)} end),
          server = 100 * if(kind == "one hit", do: hit, else: whole),
          least = victims |> Enum.map(& &1.max_health) |> Enum.min(),
          abs(server - percent) > 1 + 300 * strikes / least,
          do: {id, spell, kind, who, percent, Float.round(server, 1)}

    assert apart == []

    for kind <- ["one hit", "a cast"] do
      assert Enum.any?(said, &match?({_, _, {^kind, :runs}, _, _}, &1)),
             "#{kind}: nothing is held back for a runner"
    end

    # All three schools are among them.
    types =
      for {_, spell, _, _, _} <- said,
          {_, row, _, _} <- rows(spell),
          uniq: true,
          do: Map.get(row, :damageType)

    assert Enum.all?([1, 2, 3], &(&1 in types))
  end

  test "a row that lasts its spell counts with every tick: Plasma Slam is held back" do
    # The Calcified Augmented Gronyx's Plasma Slam (70632) casts 70633: a tick every 0.5 s, no durationTime, flag 0x2,
    # in a spell of 5 s. The tenth part of it passes the limits, the whole takes more than a player has.
    assert [{_at, _row, 10, _where}] = rows(70_632)

    # Shock Ring: 11.5 s, a tick every 0.5 s. The bleed of Double Strike has a time of its own, 6 s, a tick every 2 s.
    # The ring stays on whoever it catches, so the Arid Vortex does not cast it (LEFT_OUT in the tool).
    assert [{_, _, 23, _}] = rows(65_456)
    refute 65_456 in CreatureAbilities.spell_ids(62_042)
    assert [{_, _, 3, _}] = rows(43_759)

    level = Enum.max(levels(62_113))
    boss = boss(62_113, level)

    worst =
      @classes
      |> Enum.map(fn class ->
        {_hit, whole} = shares(boss, victim(class, level), rows(70_632), &worst_roll/2)
        whole
      end)
      |> Enum.max()

    assert worst > 1.0
    refute 70_632 in CreatureAbilities.spell_ids(62_113)
  end

  # Eldan protectors. Acrobatic Slam (46405): a circle of 2 m, a ring at 5 m, three arcs at 9 m and three at 13 m, then a
  # hit on its target without a telegraph. A boss's hit radius makes its arcs thicker, so those of a big one meet.
  test "phases that hit different places do not add up for a player who stays: Acrobatic Slam" do
    assert length(rows(46_405)) == 5
    strikes = fn boss -> 46_405 |> places(boss) |> Enum.map(&length/1) |> Enum.max() end

    assert strikes.(62_070) == 2

    for boss <- [57_165, 59_316, 61_973, 62_207, 62_249],
        do: assert(strikes.(boss) == 3, "#{boss}")

    # Maelstrom (51993) is one circle all along: every hit of it lands on a player who stays in it.
    assert 51_993 |> places(58_253) |> Enum.map(&length/1) |> Enum.max() ==
             length(rows(51_993))
  end

  # The wave moves outward 3.5 m to 4 m every half second, about as fast as a player runs.
  test "a player who runs with the wave takes all of Acrobatic Slam, so no boss has it" do
    for boss <- [57_165, 59_316, 61_973, 62_070, 62_207, 62_249] do
      assert 46_405 |> runs(boss) |> Enum.map(&length/1) |> Enum.max() == 5, "#{boss}"
      refute 46_405 in CreatureAbilities.spell_ids(boss), "#{boss}"
    end

    # Of Tsunami Strike (71903), a circle and three cones that turn, a runner takes three of four.
    assert 71_903 |> runs(61_635) |> Enum.map(&length/1) |> Enum.max() == 3
  end

  test "two cones that strike 0.1 s apart are one blow to a player who runs: Tsunami Strike is held back" do
    # Slenderskin Crusher, level 12. A player who stays is in one of the three cones.
    boss = boss(61_635, 12)
    victims = for class <- @classes, do: victim(class, 12)

    worst = fn ways ->
      victims
      |> Enum.map(fn victim -> boss |> most(victim, ways, &plain_roll/2) |> elem(0) end)
      |> Enum.max()
    end

    assert worst.(places(71_903, 61_635)) < 0.3
    assert worst.(runs(71_903, 61_635)) > 0.4
    refute 71_903 in CreatureAbilities.spell_ids(61_635)
  end

  test "two lanes that strike 33 ms apart are one blow where they meet: Acrobatic Dash is held back" do
    assert [{first, _, 1, _}, {second, _, 1, _}, {_, _, 1, _}] = Enum.sort(rows(39_430))
    assert second - first < @one_blow_ms

    for id <- [61_973, 62_070], level = Enum.max(levels(id)), boss = boss(id, level) do
      {hit, _} = most(boss, victim(3, level), places(39_430, id), &plain_roll/2)
      assert hit > 0.6
      refute 39_430 in CreatureAbilities.spell_ids(id)
    end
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
      {near, far, boss} = step_up(ctx, creature_id, spell)
      full = player(ctx.zone, near).max_health
      packets = collect(lasts(spell), 1)
      hits = hits(packets, boss, spell)

      assert Enum.any?(hits, &match?({^near, amount} when amount > 0, &1)),
             "#{creature_id}'s #{spell} never hit the player in front of it"

      assert Enum.all?(hits, fn {target, _} -> target == near end), "somebody else was hit"
      assert Enum.sum(for {^near, amount} <- hits, do: amount) < full

      assert player(ctx.zone, near).health > 0, "a player at full health died of one cast"
      assert player(ctx.zone, far).health == player(ctx.zone, far).max_health
      hits
    end

    defp lasts(spell) do
      {:ok, row} = Store.get(:spells, spell)
      last = CastMethod.schedule(row, row.cast_time || 0).steps |> List.last()
      last.at + 2_500
    end

    # `{target, amount}` of what `boss` hit with `spell`.
    defp hits(packets, boss, spell) do
      own = spells_of(spell)

      for {^boss, target, id, amount} <-
            SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets),
          id in own,
          do: {target, amount}
    end

    defp step_up(ctx, creature_id, spell, opts \\ []) do
      level = Enum.max(levels(creature_id))
      gear = Kit.gear(3, level, :quest)
      dressed = [class: 3, level: level, equipped: gear, luck: false]
      near = enter_player(ctx.zone, 1, [position: @pos] ++ opts ++ dressed)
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

      {near, far, boss}
    end

    # A swordsman, two mammodins, two Triton guards (magic damage), a stemdragon, a spider's web, a pumera, a skeech queen;
    # and Hevika.
    for {creature, name, spells} <- [
          {17_908, "Crimson Trabant", [49_792, 51_383]},
          {58_278, "Ultraform Charger", [55_151, 55_154]},
          {58_258, "Ultraform Triton", [71_966]},
          {58_259, "Ultraform Lasher", [57_624]},
          {62_106, "Skittering Slayer", [52_756]},
          {61_503, "Whitepaw Predator", [33_810, 33_969]},
          {61_635, "Slenderskin Crusher", [71_919]},
          {62_027, "Tanglevine Banshee", [54_621]},
          {@hevika, "Darkwitch Hevika", [55_848]}
        ],
        spell <- spells do
      test "#{name}'s #{spell} hits the player in front of it, who survives, and nobody 80 m away",
           ctx do
        assert unquote(spell) in CreatureAbilities.spell_ids(unquote(creature))
        stand_in(ctx, unquote(creature), unquote(spell))
      end
    end

    # SCS-72 Commander with Acrobatic Slam on its list.
    defp with_slam(_ctx) do
      CreatureAbilities.put_index(
        Map.put(CreatureAbilities.index(), 57_165, {:derived, [46_405]})
      )

      on_exit(&CreatureAbilities.reload/0)
    end

    # The circle under the player and the last hit, which has no telegraph; not the ring and the arcs round them.
    test "a player who stays where Acrobatic Slam lands is struck by two of its five phases",
         ctx do
      with_slam(ctx)
      hits = stand_in(ctx, 57_165, 46_405)
      assert length(hits) in 1..2, inspect(hits)
    end

    # From 2 m off the middle 3.5 m farther out at every hit: 7 m/s, away from the boss, along the middle of an arc:
    # the arcs lie round the player as the player faces, who faces the way they run.
    test "a player who runs straight out when Acrobatic Slam lands is struck by more phases than one place takes",
         ctx do
      with_slam(ctx)
      {near, _far, boss} = step_up(ctx, 57_165, 46_405, yaw: :math.pi())
      full = player(ctx.zone, near).max_health

      # Its strikethrough (104) is the 5 % deflect every player has: none of its hits is deflected.
      :ok = Instance.update_creature(ctx.zone, boss, &put_in(&1.entity.properties[104], 0.05))

      hits =
        for {^near, amount} <-
              run_out(ctx.zone, near, boss, System.monotonic_time(:millisecond) + lasts(46_405)),
            do: amount

      assert length(hits) >= 4, inspect(hits)
      assert Enum.sum(hits) > 0.8 * full
    end

    defp run_out(zone, near, boss, deadline, packets \\ [], at \\ 0.0) do
      packets = packets ++ collect(50, 1)
      hits = hits(packets, boss, 46_405)

      cast? =
        Enum.any?(packets, fn {opcode, bin} ->
          opcode == :server_spell_start and SpellPacketDecode.start(bin).spell4_id == 46_405
        end)

      to = if cast?, do: 2.0 + length(hits) * @run_speed / 2, else: 0.0
      if to != at, do: move(zone, near, ahead(@pos, 0.0, -to))

      if System.monotonic_time(:millisecond) < deadline,
        do: run_out(zone, near, boss, deadline, packets, to),
        else: hits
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
        enter_player(ctx.zone, 1,
          position: @pos,
          class: 3,
          level: level,
          equipped: gear,
          luck: false
        )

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
