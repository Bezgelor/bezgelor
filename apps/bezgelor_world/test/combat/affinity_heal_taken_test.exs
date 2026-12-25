defmodule BezgelorWorld.Combat.AffinityHealTakenTest do
  @moduledoc """
  Affinity (Spell4Base 23414) in a real zone instance: "When one affected ally receives a direct heal,
  restore health to the other ally, and reduce their active cooldowns by 0.5s. Remove a stack from
  yourself and the ally with each heal" (text 316675). The ally's carrier (79079) and the
  Spellslinger's (79078) hold Proc rows on trigger 21, a heal taken by the holder. Most heals here
  come from a third player, so the healer is never mistaken for the healed unit; the Spellslinger's
  own Regenerative Pulse, on the ally and on itself, has its own tests.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Procs}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @healer_id 8_203

  # The cast, the stack count, the heal it restores, the cooldown cut (ms).
  @base %{spell: 39_063, stacks: 3, heal: 79_080, cut: 500}
  @tier_four %{spell: 49_742, stacks: 3, heal: 79_107, cut: 1_000}
  @tier_eight %{spell: 49_746, stacks: 4, heal: 79_111, cut: 1_000}

  @stack_group 599
  @direct_heal_group 248
  @triage 16_336
  # The Spellslinger's own direct heal.
  @pulse 23_959
  # A heal outside the direct-heal group.
  @potion_heal 34_985
  # The Engineer AMP Boosted Armor, another listener on trigger 21, and its Defense buff.
  @boosted_armor 57_332
  @boosted_armor_buff 57_333
  # Wild Barrage, a spell of group 8, whose cooldowns Affinity shortens.
  @wild_barrage 48_905

  setup do
    packet_log()
    {zone, _world} = start_zone()
    # Affinity and Triage land in telegraphs ahead of their casters: the ally is ahead of the
    # Spellslinger, and the healer stays away until it heals (`heal/4`).
    healer = fighter(zone, @healer_id, 4, ahead(@pos, :math.pi() / 2, 40.0))
    ally = fighter(zone, 8_202, 4, ahead(@pos, 0.0, 4.0))
    slinger = fighter(zone, 8_201, 7, ahead(@pos, :math.pi(), 4.0))
    {:ok, %{id: triage}} = Store.get_spell4_for_tier(@triage, 1)
    assert @direct_heal_group in Store.get_spell4_groups(triage)
    refute @direct_heal_group in Store.get_spell4_groups(@potion_heal)
    {:ok, zone: zone, slinger: slinger, ally: ally, healer: healer, triage: triage}
  end

  for {name, tier} <- [base: @base, tier_four: @tier_four, tier_eight: @tier_eight] do
    @tier tier

    test "#{name}: a direct heal on the ally restores the Spellslinger and takes a stack off both",
         ctx do
      affinity(ctx, @tier)
      ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])

      logs = heal(ctx, ctx.triage, ctx.ally)

      assert restored(logs, @tier.heal) == [{ctx.slinger, ctx.slinger}]
      assert cooldown(ctx, ctx.slinger) == ready_at - @tier.cut
      assert cooldown(ctx, ctx.ally) == ready_at
      assert stacks(ctx, ctx.slinger) == @tier.stacks - 1
      assert stacks(ctx, ctx.ally) == @tier.stacks - 1
    end

    test "#{name}: a direct heal on the Spellslinger restores the ally and takes a stack off both",
         ctx do
      affinity(ctx, @tier)
      ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])

      logs = heal(ctx, ctx.triage, ctx.slinger)

      assert restored(logs, @tier.heal) == [{ctx.slinger, ctx.ally}]
      assert cooldown(ctx, ctx.ally) == ready_at - @tier.cut
      assert cooldown(ctx, ctx.slinger) == ready_at
      assert stacks(ctx, ctx.slinger) == @tier.stacks - 1
      assert stacks(ctx, ctx.ally) == @tier.stacks - 1
    end

    test "#{name}: the Spellslinger's own Regenerative Pulse on the ally restores the Spellslinger",
         ctx do
      affinity(ctx, @tier)
      ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])

      logs = pulse(ctx, ctx.ally)

      assert restored(logs, @tier.heal) == [{ctx.slinger, ctx.slinger}]
      assert cooldown(ctx, ctx.slinger) == ready_at - @tier.cut
      assert cooldown(ctx, ctx.ally) == ready_at
      assert stacks(ctx, ctx.slinger) == @tier.stacks - 1
      assert stacks(ctx, ctx.ally) == @tier.stacks - 1
    end

    test "#{name}: the Spellslinger's own Regenerative Pulse on itself restores the ally", ctx do
      affinity(ctx, @tier)
      ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])

      logs = pulse(ctx, ctx.slinger)

      assert restored(logs, @tier.heal) == [{ctx.slinger, ctx.ally}]
      assert cooldown(ctx, ctx.ally) == ready_at - @tier.cut
      assert cooldown(ctx, ctx.slinger) == ready_at
      assert stacks(ctx, ctx.slinger) == @tier.stacks - 1
      assert stacks(ctx, ctx.ally) == @tier.stacks - 1
    end
  end

  for health <- [299_999, 300_001] do
    @health health

    test "Pulse at #{health} health restores the partner and spends one stack each", ctx do
      affinity(ctx, @base)
      ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])
      logs = pulse(Map.put(ctx, :target_health, @health), ctx.ally)

      assert restored(logs, @base.heal) == [{ctx.slinger, ctx.slinger}]
      assert cooldown(ctx, ctx.slinger) == ready_at - @base.cut
      assert cooldown(ctx, ctx.ally) == ready_at
      assert stacks(ctx, ctx.slinger) == @base.stacks - 1
      assert stacks(ctx, ctx.ally) == @base.stacks - 1
    end
  end

  test "every stack is used once, and a heal without stacks restores no one", ctx do
    affinity(ctx, @base)

    for left <- [2, 1, 0] do
      logs = heal(ctx, ctx.triage, ctx.ally)
      assert restored(logs, @base.heal) == [{ctx.slinger, ctx.slinger}]
      assert {stacks(ctx, ctx.slinger), stacks(ctx, ctx.ally)} == {left, left}
    end

    # The carriers have no end of their own: neither direction acts once the stacks are gone. The
    # firing window of the ally's carrier is cleared, so only the missing stacks can hold it back.
    reopen_windows(ctx, [ctx.slinger, ctx.ally])
    ready_at = cool_down(ctx, [ctx.slinger, ctx.ally])

    for target <- [ctx.ally, ctx.slinger] do
      assert restored(heal(ctx, ctx.triage, target), @base.heal) == []
    end

    assert cooldown(ctx, ctx.slinger) == ready_at
    assert cooldown(ctx, ctx.ally) == ready_at
  end

  test "a heal outside the direct-heal group uses no stack", ctx do
    affinity(ctx, @base)
    # (it heals whoever drinks it)
    assert restored(heal(ctx, @potion_heal, ctx.ally, ctx.ally), @base.heal) == []
    assert {stacks(ctx, ctx.slinger), stacks(ctx, ctx.ally)} == {3, 3}
  end

  test "a heal the ally casts on a player without Affinity uses no stack", ctx do
    affinity(ctx, @base)
    assert restored(heal(ctx, ctx.triage, ctx.healer, ctx.ally), @base.heal) == []
    assert {stacks(ctx, ctx.slinger), stacks(ctx, ctx.ally)} == {3, 3}
  end

  test "each carrier names the paired player, whatever unit healed" do
    # The ally (20) holds the Spellslinger's (10) carrier; the Spellslinger holds the ally's.
    for {spell, caster, holder, paired} <- [{79_079, 10, 20, 10}, {79_078, 20, 10, 20}] do
      {_, _, casts} =
        Procs.fire(carrier(spell, caster), :took_heal, holder, 30, 0, source: direct_heal())

      # The Spellslinger casts both: its own power sets the heal.
      assert Enum.all?(casts, &match?({10, _}, &1))

      assert Enum.sort(for {_, request} <- casts, do: request.target_id) ==
               Enum.sort([paired, holder])
    end
  end

  test "Affinity's target codes keep their ordinary reading on another spell" do
    for trigger <- [21, 76], target <- [9, 17] do
      aura = %{
        spell4_id: @boosted_armor,
        caster_guid: 10,
        proc: %{trigger: trigger, target: target}
      }

      assert Procs.proc_target(aura, 20, 30) == 20
      assert Procs.proc_target(%{aura | spell4_id: 79_079}, 20, 30) == 10
    end
  end

  test "a direct heal sets off Boosted Armor on a player without Affinity", ctx do
    boosted_armor(ctx, ctx.ally)
    assert restored(heal(ctx, ctx.triage, ctx.ally), @base.heal) == []
    assert boosted(ctx, ctx.ally) == {1, 1}
    assert boosted(ctx, ctx.healer) == {0, 0}
  end

  test "a heal on a player with Affinity and Boosted Armor sets off each once", ctx do
    boosted_armor(ctx, ctx.ally)
    affinity(ctx, @base)

    logs = heal(ctx, ctx.triage, ctx.ally)

    # Boosted Armor's window (one a second) would hide a second firing; Affinity's (three in ten
    # seconds) would not: it would take two stacks.
    assert restored(logs, @base.heal) == [{ctx.slinger, ctx.slinger}]
    assert {stacks(ctx, ctx.slinger), stacks(ctx, ctx.ally)} == {2, 2}
    assert boosted(ctx, ctx.ally) == {1, 1}
  end

  test "with a second ally linked, a heal still takes one stack off the Spellslinger", ctx do
    affinity(ctx, @base)
    # The first ally leaves the telegraph with its stacks, and the second takes its place.
    second = fighter(ctx.zone, 8_204, 4, ahead(@pos, 0.0, 4.0))
    move(ctx.zone, ctx.ally, ahead(@pos, :math.pi() / 2, 20.0))
    clear_cooldowns(ctx, ctx.slinger)
    affinity(%{ctx | ally: second}, @base)
    assert stacks(ctx, ctx.ally) == 3

    logs = heal(ctx, ctx.triage, ctx.slinger)

    # The ally linked last is "the other ally"; the first keeps its stacks.
    assert restored(logs, @base.heal) == [{ctx.slinger, second}]

    assert {stacks(ctx, ctx.slinger), stacks(ctx, second), stacks(ctx, ctx.ally)} == {2, 2, 3}

    # The first ally's own link still answers a heal on it.
    move(ctx.zone, ctx.ally, ahead(@pos, 0.0, 4.0))
    # (Triage heals the most injured player)
    set_player_health(ctx.zone, second, 600_000)
    logs = heal(ctx, ctx.triage, ctx.ally)
    assert restored(logs, @base.heal) == [{ctx.slinger, ctx.slinger}]

    assert {stacks(ctx, ctx.slinger), stacks(ctx, second), stacks(ctx, ctx.ally)} == {1, 2, 2}
  end

  test "two Spellslingers linked to one ally spend only their own stacks", ctx do
    affinity(ctx, @base)
    move(ctx.zone, ctx.slinger, ahead(@pos, :math.pi() / 2, 20.0))
    second = fighter(ctx.zone, 8_204, 7, ahead(@pos, :math.pi(), 4.0))
    affinity(%{ctx | slinger: second}, @base)
    move(ctx.zone, second, ahead(@pos, :math.pi() / 2, 20.0))
    move(ctx.zone, ctx.slinger, ahead(@pos, :math.pi(), 4.0))

    logs = heal(ctx, ctx.triage, ctx.slinger)

    assert restored(logs, @base.heal) == [{ctx.slinger, ctx.ally}]
    assert stacks(ctx, ctx.slinger) == 2
    assert stacks(ctx, ctx.ally, ctx.slinger) == 2
    assert stacks(ctx, second) == 3
    assert stacks(ctx, ctx.ally, second) == 3
  end

  test "the Spellslinger's older link acts once the newer ally's stacks are gone" do
    auras = carrier(79_078, 21, carrier(79_078, 20), 1)

    for {without, ally} <- [{nil, 21}, {21, 20}] do
      {_, _, casts} =
        Procs.fire(auras, :took_heal, 10, 30, 2,
          source: direct_heal(),
          met?: fn _prerequisite, unit, _other -> unit != without end
        )

      assert Enum.sort(for {10, request} <- casts, do: request.target_id) == [10, ally]
    end
  end

  test "trigger 21 stays off for spells whose reading is not checked" do
    assert {:ok, %{dataBits00: 21}} = Store.get(:spell4_effects, 198_221)
    auras = carrier(76_452, 10)
    assert {^auras, [], []} = Procs.fire(auras, :took_heal, 20, 30, 0, source: direct_heal())
  end

  defp fighter(zone, id, class, position) do
    guid = enter_player(zone, id, class: class, level: 50, position: position)
    # Loading the spec sets the player's maximum health, so the test's own comes after it.
    eventually(fn -> zone_state(zone).player_info[guid][:spec] end)
    # Assault and Support Power, and no Multi-Heal or critical heal: one heal, one event.
    properties = %{35 => 2_000.0, 36 => 2_000.0, 29 => 0.0, 34 => 0.0, 154 => 0.0}

    :ok =
      Instance.update_entity(
        zone,
        guid,
        &(%{&1 | max_health: 1_000_000} |> Map.put(:properties, properties))
      )

    guid
  end

  defp affinity(ctx, tier) do
    cast(ctx.zone, ctx.slinger, {:spell4, tier.spell}, ctx.ally)

    eventually(
      fn ->
        stacks(ctx, ctx.slinger) == tier.stacks and stacks(ctx, ctx.ally, ctx.slinger) == tier.stacks
      end,
      5_000,
      "Affinity did not land"
    )
  end

  # The Engineer AMP's aura, whose row 136804 casts its Defense buff on a direct heal taken.
  defp boosted_armor(ctx, guid) do
    Instance.cast_spell(ctx.zone, guid, %{
      spell4_id: @boosted_armor,
      target_id: guid,
      user_initiated: false
    })

    eventually(fn ->
      Enum.any?(auras(ctx, guid), fn {_, a} -> a.spell4_id == @boosted_armor end)
    end)
  end

  # How often Boosted Armor fired, and the Defense buffs the player holds.
  defp boosted(ctx, guid) do
    auras = Map.values(auras(ctx, guid))

    {Enum.sum(
       for %{spell4_id: @boosted_armor, proc: proc} <- auras, do: Map.get(proc, :fired, 0)
     ), Enum.count(auras, &(&1.spell4_id == @boosted_armor_buff))}
  end

  defp clear_cooldowns(ctx, guid),
    do: replace(ctx, &put_in(&1.player_info[guid].caster.cooldowns, %{}))

  # A heal that lands on an injured player, and every heal sent while its procs run.
  defp heal(ctx, spell4_id, target, caster \\ nil, request \\ %{user_initiated: false}) do
    # Triage and Regenerative Pulse heal the most injured player they reach, their own caster included.
    health = Map.get(ctx, :target_health, 300_000)

    for guid <- [ctx.slinger, ctx.ally, ctx.healer],
        do: set_player_health(ctx.zone, guid, if(guid == target, do: health, else: 600_000))

    caster = caster || ctx.healer

    # The healer heals from between the two, facing one; a heal it takes finds it behind the ally.
    {position, yaw} =
      cond do
        target == ctx.healer -> {ahead(@pos, 0.0, 8.0), 0.0}
        target == ctx.ally -> {@pos, 0.0}
        target == ctx.slinger -> {@pos, :math.pi()}
      end

    move(ctx.zone, ctx.healer, position, yaw)
    flush_sent()

    request = Map.merge(request, %{spell4_id: spell4_id, target_id: target})
    Instance.cast_spell(ctx.zone, caster, request)

    logs = heals(collect(1_300, @healer_id))

    assert Enum.any?(logs, &match?({^spell4_id, _, ^target}, &1)),
           "no heal landed on #{target}: #{inspect(logs)}"

    logs
  end

  # Pulse has complementary Heal rows above and at or below 30% health. Only one
  # direct heal can land, so only one Affinity restore and cooldown cut can follow.
  defp pulse(ctx, target) do
    {:ok, %{id: pulse}} = Store.get_spell4_for_tier(@pulse, 1)
    assert @direct_heal_group in Store.get_spell4_groups(pulse)

    logs = heal(ctx, pulse, target, ctx.slinger, %{client_cast_id: 2})
    assert Enum.filter(logs, fn {id, _, _} -> id == pulse end) == [{pulse, ctx.slinger, target}]
    logs
  end

  defp restored(logs, heal), do: for({^heal, caster, target} <- logs, do: {caster, target})

  # The heals that restored health, `{spell, caster, target}`: ServerSpellGo reports one that lands with
  # its cast, ServerSpellEffectResultAnnounce one that lands later (Triage).
  defp heals(packets) do
    at_once =
      for {caster, target, spell, amount} when amount > 0 <- SpellPacketDecode.go_hits(packets),
          do: {spell, caster, target}

    casts =
      for {:server_spell_start, bin} <- packets,
          start = SpellPacketDecode.start(bin),
          into: %{},
          do: {start.server_unique_id, start}

    later =
      for {:server_spell_effect_result_announce, bin} <- packets,
          announce = SpellPacketDecode.effect_result_announce(bin),
          %{caster_id: caster, spell4_id: spell} <- [casts[announce.server_unique_id]],
          %{adjusted_damage: amount} when amount > 0 <- announce.results,
          do: {spell, caster, announce.target_id}

    at_once ++ later
  end

  defp stacks(ctx, guid, caster \\ nil) do
    ctx
    |> auras(guid)
    |> Map.filter(fn {_, aura} -> is_nil(caster) or aura.caster_guid == caster end)
    |> Auras.stack_counts()
    |> Enum.filter(fn {spell, _count} -> @stack_group in Store.get_spell4_groups(spell) end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.sum()
  end

  defp auras(ctx, guid), do: Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{}

  defp cool_down(ctx, guids) do
    ready_at = System.monotonic_time(:millisecond) + 60_000

    replace(ctx, fn state ->
      Enum.reduce(
        guids,
        state,
        &put_in(&2.player_info[&1].caster.cooldowns[@wild_barrage], ready_at)
      )
    end)

    ready_at
  end

  defp cooldown(ctx, guid),
    do: zone_state(ctx.zone).player_info[guid].caster.cooldowns[@wild_barrage]

  defp reopen_windows(ctx, guids) do
    replace(ctx, fn state ->
      Enum.reduce(guids, state, fn guid, state ->
        update_in(state.player_info[guid].auras, fn auras ->
          Map.new(auras, fn
            {id, %{proc: proc} = aura} -> {id, %{aura | proc: %{proc | window_at: nil, fired: 0}}}
            other -> other
          end)
        end)
      end)
    end)
  end

  defp replace(%{zone: {world, instance}}, fun),
    do: :sys.replace_state(Instance.via_tuple(world, instance), fun)

  defp direct_heal, do: %{spell4_id: 1, root_spell4_id: triage_id()}

  defp triage_id do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(@triage, 1)
    id
  end

  # The Proc auras of `spell` cast by `caster`, as Spell.AuraEffects builds them.
  defp carrier(spell, caster, held \\ Auras.new(), at \\ 0) do
    for {effect, index} <- Enum.with_index(Store.get_spell4_effects(spell), map_size(held) + 1),
        effect.effectType == 14,
        reduce: held do
      auras ->
        aura = %{
          effect_unique_id: index,
          effect_id: effect.id,
          spell4_id: spell,
          caster_guid: caster,
          duration: 0,
          proc: %{
            trigger: effect.dataBits00,
            spell4_id: effect.dataBits01,
            chance: 1.0,
            target: effect.dataBits03,
            cooldown_ms: effect.dataBits04,
            times: effect.dataBits05,
            filter: {effect.dataBits07, effect.dataBits08}
          }
        }

        {auras, _events} = Auras.add(auras, aura, at)
        auras
    end
  end
end
