defmodule BezgelorWorld.Combat.DerivedAbilitiesTest do
  @moduledoc """
  The abilities a rule gives the group bosses no source lists (`creature_abilities.json`, source `derived`,
  `tools/ground_truth/creature_abilities.py`), and those of Warlord Vogor and Darkwitch Hevika. The tool holds back what
  takes too much of a player's health by its own port of the damage formula; here the server's own modules check it:
  for every boss, level and class in quest gear no hit takes more than 40 % of the health and no whole cast more than
  80 %. In a real zone a boss of each kind hits the player in front of it, who survives, and nobody far away.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Spell.{CastMethod, DamageCalculator, PlayerProperties}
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

  # The rows of a cast that hit others, as `{ms after the first cast starts, row}`: each execution's, and those of
  # the spells its Proxy rows cast.
  defp rows(spell4_id, start \\ 0) do
    {:ok, spell} = Store.get(:spells, spell4_id)
    effects = Store.get_spell4_effects(spell4_id)
    delay = effects |> Enum.map(&(Map.get(&1, :delayTime) || 0)) |> Enum.min(fn -> 0 end)

    for step <- CastMethod.schedule(spell, (spell.cast_time || 0) + delay).steps,
        effect <- effects,
        CastMethod.in_phase?(effect, step.phase),
        row <- row(effect, start + step.at),
        do: row
  end

  defp row(%{effectType: @proxy} = effect, at) do
    case Store.get(:spells, Map.get(effect, :dataBits00) || 0) do
      {:ok, child} -> rows(child.id, at + (Map.get(effect, :tickTime) || 0))
      _ -> []
    end
  end

  defp row(effect, at) do
    if effect.effectType in @damages and
         Bitwise.band(Map.get(effect, :targetFlags) || 0, @hits_others) != 0,
       do: [{at, effect}],
       else: []
  end

  defp ticks(effect) do
    tick = Map.get(effect, :tickTime) || 0
    lasts = Map.get(effect, :durationTime) || 0
    if tick > 0 and lasts > 0, do: div(lasts, tick), else: 1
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

  # `{the most that lands at one moment, the whole cast}` as shares of the victim's health.
  defp shares(boss, victim, rows) do
    hits =
      for {at, effect} <- rows do
        {:hit, hit} = DamageCalculator.calculate(boss, victim, effect, random: &worst_roll/2)
        {at, hit.adjusted_damage / victim.max_health, ticks(effect)}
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

    # A swordsman, a mammodin, an Eldan protector, a stemdragon, a spider's web, a pumera; and Hevika.
    for {creature, name, spells} <- [
          {17_908, "Crimson Trabant", [49_792, 51_383]},
          {58_278, "Ultraform Charger", [55_151, 55_154]},
          {57_165, "SCS-72 Commander", [46_006]},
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
  end
end
