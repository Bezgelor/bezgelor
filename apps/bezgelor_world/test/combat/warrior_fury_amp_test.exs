defmodule BezgelorWorld.Combat.WarriorFuryAmpTest do
  @moduledoc """
  The Warrior's Fury (AMP 118, augment 59087) grants up to five Empower stacks from incoming
  damage, one per second (text 532091). Its Proc row (141744) has the spell-group selector
  with no group (dataBits07 2, dataBits08 0). Only this row accepts any hit taken.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Procs}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @fury_amp 118
  @fury 59_087
  @fury_row 141_744
  @empower 60_960
  # Indomitable, Fury's Defense twin: the same Proc row and tooltip, with neither word set.
  @indomitable 59_142
  @indomitable_row 141_806
  # Trigger Fingers: group 558 (Rapid Fire's and Quick Draw's damage).
  @trigger_fingers 61_162
  @trigger_fingers_row 148_654
  @rapid_fire_damage 35_360
  @flame_burst 46_690
  # A creature's auto-attack (the Boulderback's).
  @creature_attack 5_413

  @me 7
  @mob 9

  # The aura the client row `row` of `spell_id` puts on a player, in a container.
  defp held(spell_id, row) do
    {:ok, spell} = Store.get(:spells, spell_id)
    {:ok, effect} = Store.get(:spell4_effects, row)
    unit = %{guid: @me, type: :player, class: 1}
    target = %{unit: unit, flags: 1, effects: []}

    {_, [{:apply_aura, @me, aura}], []} =
      AuraEffects.apply(effect, row, target, 0, spell, unit, {[target], [], []})

    {auras, _} = Auras.add(%{}, Map.put(aura, :cast_id, row), 0)
    {auras, aura.proc}
  end

  defp hit(spell4_id), do: [source: %{spell4_id: spell4_id, root_spell4_id: spell4_id}]

  describe "a Proc row's spell-group selector" do
    test "with no group names no spells: Fury takes any hit, as Indomitable's row does" do
      assert {:ok, %{dataBits07: 2} = row} = Store.get(:spell4_effects, @fury_row)
      assert Map.get(row, :dataBits08, 0) == 0
      refute 0 in Store.get_spell4_groups(@creature_attack)

      {_, twin} = held(@indomitable, @indomitable_row)
      {auras, proc} = held(@fury, @fury_row)
      assert twin.filter == nil

      assert proc.filter == nil,
             "Fury's row names no group, but its filter is #{inspect(proc.filter)}"

      assert {_, [], [{@me, %{spell4_id: @empower, target_id: @me}}]} =
               Procs.fire(auras, :took_damage, @me, @mob, 0, hit(@creature_attack))

      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@creature_attack))
    end

    test "the five item rows with no group stay filtered even when their conditions pass" do
      for {spell, row, event} <- [
            {46_347, 108_540, :dealt_damage},
            {46_687, 109_317, :dealt_damage},
            {76_950, 199_788, :took_damage},
            {76_951, 199_794, :took_damage},
            {76_952, 199_798, :took_damage}
          ] do
        {auras, proc} = held(spell, row)
        assert proc.filter == {2, 0}
        assert {_, [], []} = Procs.fire(auras, event, @me, @mob, 0, hit(@creature_attack))
        assert {_, [], []} = Procs.fire(auras, event, @me, @mob, 0)
      end
    end

    test "with a group still takes only that group's spells" do
      {auras, proc} = held(@trigger_fingers, @trigger_fingers_row)
      assert proc.filter == {2, 558}

      assert {_, [], [_]} =
               Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@rapid_fire_damage))

      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0, hit(@flame_burst))
      assert {_, [], []} = Procs.fire(auras, :dealt_damage, @me, @mob, 0)
    end

    test "Fury fires once in a second, and again when the second is over" do
      {auras, _} = held(@fury, @fury_row)
      fire = &Procs.fire(&1, :took_damage, @me, @mob, &2, hit(@creature_attack))

      assert {auras, [], [_]} = fire.(auras, 0)
      assert {_, [], []} = fire.(auras, 1)
      assert {_, [], []} = fire.(auras, 999)
      assert {_, [], [_]} = fire.(auras, 1_000)
    end
  end

  describe "in a zone" do
    setup do
      packet_log()
      {zone, world_id} = start_zone()
      warrior = enter_player(zone, 118, class: 1, level: 50, health: 1_000_000)
      # Out of its own reach, so the only hits are the ones the test lands.
      foe = spawn_creature(world_id, {1100.0, 10.0, 1000.0}, level: 50, health: 1_000_000)
      {:ok, zone: zone, warrior: warrior, foe: foe}
    end

    defp put_on_fury(ctx) do
      {:ok, %{spell4IdAugment: @fury}} = Amps.get(@fury_amp)
      send(server(ctx), {:spec_auras, ctx.warrior, [], [@fury]})
      eventually(fn -> listener(ctx) end, 5_000, "Fury's proc never came on the player")
    end

    defp server(%{zone: {world_id, instance}}),
      do: GenServer.whereis(Instance.via_tuple(world_id, instance))

    defp auras(ctx), do: Map.get(zone_state(ctx.zone).player_info[ctx.warrior], :auras) || %{}

    defp listener(ctx),
      do: Enum.find(auras(ctx), fn {_id, aura} -> aura.effect_id == @fury_row end)

    # The stacks of each of the Empower's rows on the player.
    defp empower(ctx),
      do: for({_id, %{spell4_id: @empower} = aura} <- auras(ctx), do: aura.stacks)

    # The foe's attack lands on the player, through the zone's own impact path.
    defp take_hit(ctx) do
      before = player(ctx.zone, ctx.warrior).health
      source = %{spell4_id: @creature_attack, root_spell4_id: @creature_attack}

      send(
        server(ctx),
        {:creature_spell_impact, ctx.foe, ctx.warrior, [{:damage, ctx.warrior, 10, source}], nil}
      )

      assert player(ctx.zone, ctx.warrior).health < before, "the hit did not land"
    end

    # Fury's window opened `ms` earlier than it did.
    defp age_window(ctx, ms) do
      {id, _} = listener(ctx)

      :sys.replace_state(server(ctx), fn state ->
        update_in(state, [:player_info, ctx.warrior, :auras, id, :proc, :window_at], &(&1 - ms))
      end)
    end

    test "hits taken build the Empower once a second, to five stacks", ctx do
      put_on_fury(ctx)
      assert empower(ctx) == []

      take_hit(ctx)

      eventually(
        fn -> empower(ctx) == [1, 1, 1] end,
        2_000,
        "a creature's hit gave no Empower: Fury did not fire"
      )

      # A second hit inside the second leaves the window and the stack as they were.
      {id, %{proc: %{window_at: opened, fired: 1}}} = listener(ctx)
      take_hit(ctx)
      assert {^id, %{proc: %{window_at: ^opened, fired: 1}}} = listener(ctx)
      assert empower(ctx) == [1, 1, 1]

      for n <- 2..7 do
        age_window(ctx, 1_000)
        {_, %{proc: %{window_at: aged}}} = listener(ctx)
        take_hit(ctx)
        {_, %{proc: %{window_at: reopened}}} = listener(ctx)
        assert reopened > aged, "hit #{n}, a second later, did not set Fury off"

        stacks = min(n, 5)

        eventually(
          fn -> empower(ctx) == [stacks, stacks, stacks] end,
          2_000,
          "hit #{n}: expected #{stacks} stacks of the Empower"
        )
      end

      assert_consistent(ctx.zone, lenient_combat: true)
    end

    test "without the AMP a hit gives no Empower", ctx do
      take_hit(ctx)
      # The proc's cast would run within this.
      Process.sleep(300)
      assert empower(ctx) == []
    end
  end
end
