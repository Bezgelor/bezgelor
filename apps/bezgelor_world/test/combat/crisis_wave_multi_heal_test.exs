defmodule BezgelorWorld.Combat.CrisisWaveMultiHealTest do
  @moduledoc """
  GitHub #2588, #2911: Crisis Wave's Tier 4, "Landing a Multi-Hit restores 1 Actuator" (text 515302, which
  prints row 220599 of Spell4 83461). The listener is "Crisis Wave - T4" (41385): one Proc row, 97524, on a
  Multi-Heal (trigger 253) of spell group 497, for 2 s. Only a deprecated proxy (79430) casts it, so no
  press put it on, and row 97524 was not allowed to listen.

  Played in a real zone: the Medic saves an action set with Crisis Wave at a tier, presses it, and the
  refund shows as a cast of 83461 (ServerSpellStart) and as an Actuator. A Spell4's tier index is one more
  than the displayed tier: 5 is Tier 4.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Caster, DesignedLinks, HitTiming}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000
  @moduletag :capture_log

  @id 7_723
  @pos {1000.0, 10.0, 1000.0}
  @crisis_wave 25_579
  @listener 41_385
  @listener_row 97_524
  @refund 83_461
  @group 497
  @triage 16_336
  @barrier_bonus 87_437
  @multi_heal 253
  @actuators 6
  @focus 15

  setup do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, _world_id} = start_zone()
    medic = enter_player(zone, @id, class: 4, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, medic: medic}
  end

  test "Tier 4: a Multi-Heal of the wave restores 1 Actuator", ctx do
    equip(ctx, 5)
    multi_heal(ctx, 1.0)
    started = press(ctx, 4, 1_800)
    assert count(started, @listener) == 1
    assert count(started, @refund) == 1, "no refund: #{inspect(started)}"
    assert actuators(ctx) == 3
  end

  test "no refund without a Multi-Heal, nor below Tier 4 with one", ctx do
    equip(ctx, 5)
    multi_heal(ctx, 0.0)
    started = press(ctx, 4, 1_800)
    assert healed?(ctx)
    assert count(started, @listener) == 1
    assert count(started, @refund) == 0
    assert actuators(ctx) == 2

    equip(ctx, 4)
    multi_heal(ctx, 1.0)
    started = press(ctx, 4, 1_800)
    assert healed?(ctx)
    assert count(started, @listener) == 0
    assert count(started, @refund) == 0
    assert actuators(ctx) == 2
  end

  test "a Multi-Heal of another heal during the cast restores none and leaves the wave its refund",
       ctx do
    equip(ctx, 5)
    multi_heal(ctx, 1.0)
    {:ok, %{id: triage}} = Store.get_spell4_for_tier(@triage, 1)
    refute @group in Store.get_spell4_groups(triage)

    started = press(ctx, 4, 200)
    assert count(started, @listener) == 1
    assert %{fired: 0} = listener(ctx)

    Instance.cast_spell(ctx.zone, ctx.medic, %{
      spell4_id: triage,
      target_id: ctx.medic,
      user_initiated: false
    })

    eventually(fn -> healed?(ctx) end, 700)
    assert %{fired: 0} = listener(ctx)
    assert actuators(ctx) == 4, "Triage's Multi-Heal gave an Actuator, or the wave went off first"

    started = started(1_500)
    assert count(started, @refund) == 1, inspect(started)
    assert actuators(ctx) == 3
  end

  test "one wave that Multi-Heals several allies restores 1 Actuator", ctx do
    allies =
      for n <- 1..2 do
        ally =
          enter_player(ctx.zone, @id + n,
            class: 4,
            level: 50,
            position: ahead(@pos, 0.0, 2.0 * n),
            health: 1_000_000
          )

        set_player_health(ctx.zone, ally, 1_000)
        ally
      end

    equip(ctx, 5)
    multi_heal(ctx, 1.0)
    started = press(ctx, 4, 1_800)
    for ally <- allies, do: assert(player(ctx.zone, ally).health > 1_000)
    assert count(started, @refund) == 1
    assert actuators(ctx) == 3
  end

  test "Barrier's instant wave finds the listener already on", ctx do
    equip(ctx, 5)
    multi_heal(ctx, 1.0)

    Instance.cast_spell(ctx.zone, ctx.medic, %{
      spell4_id: @barrier_bonus,
      target_id: ctx.medic,
      user_initiated: false
    })

    eventually(fn -> aura(ctx, @barrier_bonus) end)

    started = press(ctx, 0, 600)
    assert healed?(ctx), "the wave was not instant: #{inspect(started)}"

    assert count(started, @refund) == 1,
           "the heal landed before the listener: #{inspect(started)}"

    assert actuators(ctx) == 1
  end

  test "the client data: the listener's one row, its spell group and the tiers that put it on" do
    assert [row] = for(%{effectType: 14} = row <- Store.get_spell4_effects(@listener), do: row)

    assert %{id: @listener_row, dataBits00: @multi_heal, dataBits01: @refund, durationTime: 2_000} =
             row

    assert {row.dataBits07, row.dataBits08} == {2, @group}

    for tier <- 1..9 do
      {:ok, wave} = Store.get_spell4_for_tier(@crisis_wave, tier)

      assert Enum.member?(Store.get_spell4_groups(wave.id), @group) == tier >= 5,
             "group at tier index #{tier}"

      assert DesignedLinks.on_start(wave) == if(tier >= 5, do: [@listener], else: []),
             "link at tier index #{tier}"
    end
  end

  # The listener's cast has no delay; the wave's heal settles at its animation's hit event, so an instant
  # wave's comes after the listener too, and a full cast's before the listener's 2 s are over.
  test "for every Medic the heal settles after the listener goes on and before it ends" do
    looks =
      for(
        %{classId: 4} = row <- Store.get_all_character_creations(),
        uniq: true,
        do: {row.raceId, row.sex}
      )

    assert looks != []

    for tier <- 5..9, {race, sex} <- looks do
      {:ok, wave} = Store.get_spell4_for_tier(@crisis_wave, tier)
      [heal] = for(%{effectType: 10} = row <- Store.get_spell4_effects(wave.id), do: row)
      medic = %{guid: 1, type: :player, class: 4, race: race, sex: sex, position: @pos}
      timing = HitTiming.timing(heal, wave, medic)

      assert %{missile: nil, animation_ms: ms} = timing,
             "race #{race}, sex #{sex}, tier index #{tier}"

      assert ms > 0 and wave.cast_time + ms < 2_000
    end
  end

  # -- the Medic -------------------------------------------------------------------------------

  defp equip(ctx, tier) do
    packet = %ClientRequestActionSetChanges{
      actions: [@crisis_wave],
      action_set_index: 0,
      action_tiers: [{@crisis_wave, tier}],
      amps: []
    }

    Instance.spec_request(ctx.zone, ctx.medic, {:changes, packet})

    eventually(fn ->
      set = info(ctx).spec.sets[0]
      set.slots[0] == @crisis_wave and Map.get(set.tiers, @crisis_wave, 1) == tier
    end)
  end

  # The chance of a Multi-Heal (property 154).
  defp multi_heal(ctx, chance) do
    :ok =
      Instance.update_entity(
        ctx.zone,
        ctx.medic,
        &Map.put(&1, :properties, %{29 => 0.0, 154 => chance})
      )
  end

  # Press Crisis Wave, hurt, with `actuators` and no cooldown left; the Spell4 ids started within `ms`.
  defp press(ctx, actuators, ms) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[ctx.medic], fn info ->
        info
        |> Map.put(:caster, Caster.new())
        |> Map.update!(:vitals, &Map.merge(&1, %{@actuators => actuators, @focus => 1_000}))
        |> Map.update!(:properties, &Map.merge(&1, %{107 => 0.0, 108 => 0.0}))
      end)
    end)

    set_player_health(ctx.zone, ctx.medic, 1_000)
    flush_sent()
    cast(ctx.zone, ctx.medic, @crisis_wave, ctx.medic, System.unique_integer([:positive]))
    started(ms)
  end

  defp started(ms) do
    for {:server_spell_start, data} <- collect(ms, @id),
        do: SpellPacketDecode.start(data).spell4_id
  end

  defp count(started, spell4_id), do: Enum.count(started, &(&1 == spell4_id))
  # (more than the health regeneration gives)
  defp healed?(ctx), do: player(ctx.zone, ctx.medic).health > 2_000
  # Whole Actuators: out of combat one comes back every 1.5 s, a third at a time, so less than one
  # between the wave's execution and the end of a test's wait.
  defp actuators(ctx), do: trunc(info(ctx).vitals[@actuators])
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.medic]

  defp listener(ctx), do: Map.get(aura(ctx, @listener) || %{}, :proc)

  defp aura(ctx, spell4_id),
    do: Enum.find(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == spell4_id))
end
