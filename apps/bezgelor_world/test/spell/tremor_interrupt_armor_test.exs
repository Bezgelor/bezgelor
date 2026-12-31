defmodule BezgelorWorld.Spell.TremorInterruptArmorTest do
  @moduledoc """
  Tremor (Warrior, Spell4 36227) and interrupt armor. Its eruption (38998) puts a Pushback (CC state 17, row 84635) on
  the foes it hits, and that row's dataBits03, the armor a crowd control destroys, is 0. In the retail combat logs
  1,043 of 1,049 Tremors on a unit with armor were followed by no loss of it, and none of the Pushbacks on a unit without
  armor interrupted a cast. Kick (58591), whose row holds 1, is the control: it takes a point, and without armor it
  interrupts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{AuraEffects, Caster, InterruptArmor}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @tremor 36_227
  @eruption 38_998
  @kick 58_591
  @pushback 17
  @knockdown 8
  # "Dagun (Packleader) - Gnashing Teeth": a channel of 3.6 s.
  @gnashing_teeth 34_564
  @kinetic_energy 6
  @player_id 1

  setup do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, @player_id,
        class: 1,
        level: 50,
        position: @pos,
        health: 1_000_000,
        luck: false
      )

    Instance.change_vital(zone, player, @kinetic_energy, 1_000)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  test "it takes no interrupt armor, and the armor keeps the foe where it stands", ctx do
    foe = foe(ctx, interrupt_armor: 2)
    at = creature(ctx.zone, foe).entity.position

    packets = strike(ctx, foe, @tremor)
    assert armor(ctx, foe) == 2
    assert creature(ctx.zone, foe).entity.position == at

    # Target_InterruptArmorBlocked: blocked, with no point taken.
    assert [%{state: @pushback, spell4: @eruption, armor: 0, result: 6}] = cc_log(packets, foe)
  end

  test "Kick takes the point its row holds", ctx do
    foe = foe(ctx, interrupt_armor: 2)
    packets = strike(ctx, foe, @kick)
    assert armor(ctx, foe) == 1
    assert [%{state: @knockdown, armor: 1, result: 5}] = cc_log(packets, foe)
  end

  test "Kick that destroys two armor lands through one and reports its two with a single successful Knockdown",
       ctx do
    foe = foe(ctx, interrupt_armor: 1)
    packets = strike(ctx, foe, 58_597)
    assert [%{state: @knockdown, armor: 2, result: 0}] = cc_log(packets, foe)
  end

  test "Stagger T4 lists its stun and spends the last point before the stun lands" do
    caster = %{
      guid: 1,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      alive?: true,
      health: 100
    }

    foe = %{caster | guid: 2, type: :creature, entity_type: 0, faction: 171}
    row = Enum.find(Store.get_spell4_effects(59_486), &(&1.effectType == 4))
    assert InterruptArmor.points(row) == 2

    hit = fn armor ->
      target = %{unit: Map.put(foe, :interrupt_armor, armor), flags: 4, effects: []}
      AuraEffects.apply(row, 7, target, 0, %{id: 59_486}, caster, {[target], [], []})
    end

    assert {[%{effects: [%{time_remaining: 2_900}]}],
            [{:spend_interrupt_armor, 2, 2}, {:apply_aura, 2, %{cc_state: 0, armor_spent: 2}}],
            []} = hit.(1)

    for armor <- [2, 3, -1] do
      assert {[%{effects: []}], [{:interrupt_armor_hit, 2, 1, 59_486, 0, 2}], []} = hit.(armor)
    end
  end

  test "a foe without armor goes on casting through Tremor, not through Kick", ctx do
    foe = foe(ctx)

    channel(ctx, foe)
    strike(ctx, foe, @tremor)
    assert channelling?(ctx, foe), "Tremor stopped the foe's cast"

    channel(ctx, foe)
    strike(ctx, foe, @kick)
    refute channelling?(ctx, foe), "Kick did not stop the foe's cast"
  end

  test "every Tremor tier holds 0, and so does every other Pushback a player's ability brings" do
    for {spell, _name} <- [
          {38_998, "Tremor, tier 1"},
          {49_938, "tier 2"},
          {49_939, "tier 3"},
          {49_940, "tier 4"},
          {49_941, "tier 5"},
          {49_942, "tier 6"},
          {49_947, "tier 7"},
          {49_948, "tier 8"},
          {49_949, "tier 9"},
          {53_597, "Whirlwind's Tier 8 pull"}
        ] do
      assert [row] =
               for(
                 %{effectType: 4, dataBits00: @pushback} = row <- Store.get_spell4_effects(spell),
                 do: row
               )

      assert InterruptArmor.points(row) == 0
    end
  end

  test "a row with 0 takes none whatever its state, and is blocked where armor blocks the state" do
    caster = %{
      guid: 1,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      alive?: true,
      health: 100
    }

    foe =
      %{caster | guid: 2, type: :creature, entity_type: 0, faction: 171}
      |> Map.put(:interrupt_armor, 1)

    for cc <- InterruptArmor.interrupts(), held <- [0, 1, 3] do
      foe = %{foe | interrupt_armor: max(1, held)}

      row = %{
        effectType: 4,
        dataBits00: cc,
        dataBits03: held,
        durationTime: 1_000,
        targetFlags: 2
      }

      target = %{unit: foe, flags: 2, effects: []}
      spell = %{id: @eruption}

      assert {[%{effects: []}], [{:interrupt_armor_hit, 2, 1, @eruption, ^cc, ^held}], []} =
               AuraEffects.apply(row, 7, target, 0, spell, caster, {[target], [], []})
    end
  end

  # (Wrathbone: a script's `cc_immune`. A state that stops casts still interrupts it, and nothing lands.)
  test "a foe immune to crowd control is interrupted by a Knockdown, not by a Pushback" do
    caster = %{
      guid: 1,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      alive?: true,
      health: 100
    }

    foe =
      %{caster | guid: 2, type: :creature, entity_type: 0, faction: 171}
      |> Map.put(:cc_immune?, true)

    land = fn cc ->
      row = %{effectType: 4, dataBits00: cc, dataBits03: 0, durationTime: 0, targetFlags: 2}
      target = %{unit: foe, flags: 2, effects: []}

      {_, actions, _} =
        AuraEffects.apply(row, 7, target, 0, %{id: @eruption}, caster, {[target], [], []})

      actions
    end

    assert land.(@knockdown) == [{:interrupt_cast, 2}]
    assert land.(@pushback) == [], "a Pushback stopped the cast of a foe immune to crowd control"
  end

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(
        ctx.world_id,
        ahead(@pos, 0.0, 3.0),
        [level: 50, health: 50_000_000, luck: false] ++ opts
      )

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    view(guid, zone_state(ctx.zone).player_info[ctx.player].connection)
    guid
  end

  # One cast that hits the foe; the packets of the cast and a little after it.
  defp strike(ctx, foe, spell4) do
    eventually(fn ->
      until = Caster.global_cooldown_until(zone_state(ctx.zone).player_info[ctx.player].caster)
      until == nil or until <= now()
    end)

    before = creature(ctx.zone, foe).entity.health
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, spell4}, foe)

    eventually(
      fn -> creature(ctx.zone, foe).entity.health < before end,
      10_000,
      "#{spell4} did not hit the foe"
    )

    collect(500, @player_id)
  end

  defp channel(ctx, foe) do
    :sys.replace_state(pid(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: @gnashing_teeth, target_id: ctx.player, user_initiated: false}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, now())
      put_in(state.creature_casters[foe], caster)
    end)

    assert channelling?(ctx, foe), "the foe's channel did not start"
  end

  defp channelling?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])

  defp armor(ctx, foe),
    do:
      ctx.zone
      |> zone_state()
      |> then(&elem(Creatures.interrupt_armor(&1.zone_creatures, foe), 0))

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp now, do: System.monotonic_time(:millisecond)

  # CombatLogCCState (entry type 1) on `target`.
  defp cc_log(packets, target) do
    for {:server_combat_log, data} <- packets,
        {:ok, 1, r} <- [PacketReader.read_bits(PacketReader.new(data), 6)],
        {:ok, state, r} = PacketReader.read_bits(r, 5),
        {:ok, 0, r} <- [PacketReader.read_bits(r, 1)],
        {:ok, armor, r} = PacketReader.read_uint32(r),
        {:ok, result, r} = PacketReader.read_bits(r, 4),
        {:ok, _, r} = PacketReader.read_bits(r, 14),
        {:ok, _caster, r} = PacketReader.read_uint32(r),
        {:ok, ^target, r} <- [PacketReader.read_uint32(r)],
        {:ok, spell4, _} = PacketReader.read_bits(r, 18),
        do: %{state: state, armor: armor, result: result, spell4: spell4}
  end
end
