defmodule BezgelorWorld.Combat.QuantumCascadeEmpowerTest do
  @moduledoc """
  Quantum Cascade's Tier 8 Empower (`Spell.DesignedLinks.while_channeling/1`). Text 514901: "The second
  tick has no Actuator cost. In addition, grants an Empower while channeling. $(spell=79268.cTooltip)".
  79268 is "Medic - Quantum Cascade - T8 Buff": three rows (+3% damage dealt) that last until removed.
  No client row casts it. A Spell4's tier index is one more than the displayed tier: 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, DesignedLinks}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @id 7_703
  @health 50_000_000

  @cascade 26_061
  @tier_7 60_092
  @tier_8 60_093
  @empower 79_268
  @gamma_rays 16_322
  @actuators 6

  describe "in a zone" do
    setup do
      packet_log()
      {zone, world_id} = start_zone()
      player = enter_player(zone, @id, class: 4, level: 50, position: @pos, health: 1_000_000)
      creature = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: @health, level: 50)
      view(creature, zone_state(zone).player_info[player].connection)
      {:ok, zone: zone, player: player, creature: creature}
    end

    test "Tier 8 holds the Empower from the first tick to the last and loses it with the channel",
         ctx do
      cast_id = press(ctx, @tier_8)
      eventually(fn -> empowered?(ctx) end)
      assert running?(ctx, cast_id)
      # On before the first tick, 500 ms in.
      assert lost(ctx) == 0

      eventually(fn -> not running?(ctx, cast_id) end)
      # The zone takes the channel's end and the buff's in one step.
      refute empowered?(ctx)
      assert lost(ctx) > 0
      assert count(starts(), @empower) == 1
    end

    test "every tick is Empowered, the last one too", ctx do
      plain = ticks(ctx, 1.0)
      strong = ticks(ctx, 10.0)
      assert [_, _, _, _] = plain
      assert [_, _, _, _] = strong

      # A hit rolls 95 to 102% of its base (`DamageCalculator`).
      for {p, s} <- Enum.zip(plain, strong),
          do: assert(s / p > 5, "#{inspect(plain)} #{inspect(strong)}")
    end

    test "Tier 7 and another ability give none", ctx do
      for spell4 <- [@tier_7, elem(Store.get_spell4_for_tier(@gamma_rays, 9), 1).id] do
        cast_id = press(ctx, spell4)
        eventually(fn -> not running?(ctx, cast_id) end)
        refute empowered?(ctx)
        refute @empower in starts(), "an Empower from #{spell4}"
      end
    end

    test "a channel the player stops takes the Empower with it", ctx do
      cast_id = press(ctx, @tier_8)
      eventually(fn -> empowered?(ctx) end)
      Instance.stop_cast(ctx.zone, ctx.player, cast_id)
      refute running?(ctx, cast_id)
      refute empowered?(ctx)
    end

    test "a second channel is Empowered again", ctx do
      for _ <- 1..2 do
        cast_id = press(ctx, @tier_8)
        eventually(fn -> empowered?(ctx) end)
        eventually(fn -> not running?(ctx, cast_id) end)
        refute empowered?(ctx)
      end
    end
  end

  describe "the end of the channel" do
    test "an interrupt, a forced stop, a lost target and a tick that can't be paid take the Empower off" do
      ends = %{
        interrupt: &Caster.interrupt(&1, 0x101, unit(), 700),
        own_counter: &Caster.counter_own(&1, 0x101, unit(), 700),
        force_removed: fn caster, _id ->
          {caster, actions, _} =
            Caster.interrupt_matching(caster, &(&1.base_spell_id == @cascade), 0x08, 1)

          {caster, actions}
        end,
        stop: &Caster.stop(&1, &2, unit(), 700),
        unpaid: &Caster.execute(&1, &2, %{unit() | vitals: %{@actuators => 0}}, 500, world()),
        target_gone: &Caster.execute(&1, &2, unit(), 500, %{world() | unit: fn _ -> nil end})
      }

      for {name, stop} <- ends do
        {caster, cast_id, buff_id} = channel()
        {caster, _} = Caster.execute(caster, buff_id, unit(), 0, world())

        {caster, actions} =
          if is_function(stop, 1), do: stop.(caster), else: stop.(caster, cast_id)

        refute is_map_key(caster.pending, cast_id), "#{name}"
        assert removals(actions) == [1], "#{name}: #{inspect(actions, limit: 10)}"
      end
    end

    test "an Empower still on its way when the channel stops never lands" do
      {caster, cast_id, buff_id} = channel()
      {caster, _} = Caster.stop(caster, cast_id, unit(), 0)
      {caster, actions} = Caster.execute(caster, buff_id, unit(), 0, world())
      refute is_map_key(caster.pending, buff_id)
      assert for({:apply_aura, _, _} = a <- actions, do: a) == []
    end

    test "another cast stopped during the channel leaves the Empower on" do
      {caster, cast_id, _} = channel()
      {:ok, %{id: other}} = Store.get_spell4_for_tier(@gamma_rays, 1)
      {caster, _} = Caster.cast(caster, %{spell4_id: other, user_initiated: false}, unit(), 100)
      [other_id] = for {id, %{spell4: %{id: ^other}}} <- caster.pending, do: id
      {caster, actions} = Caster.stop(caster, other_id, unit(), 200)
      assert is_map_key(caster.pending, cast_id)
      assert removals(actions) == []
    end

    # The press, with its first phase (no tick) run: the channel's cast id and the Empower's.
    defp channel do
      {caster, _} = Caster.cast(Caster.new(), %{spell4_id: @tier_8, target_id: 2}, unit(), 0)
      [cast_id] = Map.keys(caster.pending)
      {caster, _} = Caster.execute(caster, cast_id, unit(), 0, world())
      assert [buff_id] = for({id, %{spell4: %{id: @empower}}} <- caster.pending, do: id)
      {caster, cast_id, buff_id}
    end

    defp removals(actions),
      do: for({:remove_auras, guid, {:spell4, @empower}, _, _} <- actions, do: guid)
  end

  # The ability's cooldown (group 244) ends 2100 ms after the press and the last tick is due at 2000 ms:
  # when the zone runs that tick more than 100 ms late, a press can start a second channel before it.
  describe "two channels at once" do
    test "the end of the first leaves the Empower of the second, which ends with its own channel" do
      {run, first, second} = overlap()
      run = step(run, first, 2_110)
      refute pending?(run, first)
      assert pending?(run, second)
      assert on?(run), "the first channel's end took the second's Empower"

      run = Enum.reduce([2_600, 3_100, 3_600], run, &step(&2, second, &1))
      assert pending?(run, second)
      assert on?(run)

      run = step(run, second, 4_100)
      refute pending?(run, second)
      refute on?(run)
    end

    test "stopping the second leaves the Empower on until the first ends" do
      {run, first, second} = overlap()
      run = apply_step(run, Caster.stop(run.caster, second, unit(), 2_105), 2_105)
      refute pending?(run, second)
      assert pending?(run, first)
      assert on?(run), "the second channel's stop took the first's Empower"

      run = step(run, first, 2_110)
      refute pending?(run, first)
      refute on?(run)
    end

    test "an interrupt that ends both takes it off" do
      {run, _first, _second} = overlap()
      run = apply_step(run, Caster.interrupt(run.caster, 0x101, unit(), 2_105), 2_105)
      assert run.caster.pending == %{}
      refute on?(run)
    end

    # The first channel with its last tick still to come, and a second pressed at 2100 ms.
    defp overlap do
      {run, first} = press_at(%{caster: Caster.new(), auras: Auras.new()}, 0)
      run = Enum.reduce([500, 1_000, 1_500], run, &step(&2, first, &1))
      {run, second} = press_at(run, 2_100)
      assert pending?(run, first)
      assert on?(run)
      {run, first, second}
    end

    # The press, its first phase and the Empower that phase sets off.
    defp press_at(run, now) do
      before = Map.keys(run.caster.pending)
      request = %{spell4_id: @tier_8, target_id: 2}
      run = apply_step(run, Caster.cast(run.caster, request, unit(), now), now)
      assert [cast_id] = Map.keys(run.caster.pending) -- before
      run = step(run, cast_id, now)
      assert [buff_id] = for({id, %{spell4: %{id: @empower}}} <- run.caster.pending, do: id)
      {step(run, buff_id, now), cast_id}
    end

    defp step(run, cast_id, now),
      do: apply_step(run, Caster.execute(run.caster, cast_id, unit(), now, world()), now)

    # The caster after a step, with the step's auras put on and taken off the player.
    defp apply_step(run, {caster, actions}, now) do
      auras =
        Enum.reduce(actions, run.auras, fn
          {:apply_aura, 1, aura}, auras ->
            elem(Auras.add(auras, aura, now), 0)

          {:remove_auras, 1, selector, reason, opts}, auras ->
            elem(Auras.remove(auras, selector, reason, opts), 0)

          _action, auras ->
            auras
        end)

      %{caster: caster, auras: auras}
    end

    defp pending?(run, cast_id), do: is_map_key(run.caster.pending, cast_id)
    defp on?(run), do: Enum.any?(Map.values(run.auras), &(&1.spell4_id == @empower))
  end

  test "only a player's own press gives it" do
    for {request, caster_unit} <- [
          {%{user_initiated: false}, unit()},
          {%{}, %{unit() | type: :creature}}
        ] do
      request = Map.merge(%{spell4_id: @tier_8, target_id: 2}, request)
      {caster, _} = Caster.cast(Caster.new(), request, caster_unit, 0)
      [cast_id] = Map.keys(caster.pending)
      {caster, _} = Caster.execute(caster, cast_id, caster_unit, 0, world())
      refute Enum.any?(caster.pending, fn {_, cast} -> cast.spell4.id == @empower end)
    end
  end

  test "the link, by tier index: 9 alone" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@cascade, tier)
      expected = if tier == 9, do: [@empower], else: []
      assert DesignedLinks.while_channeling(spell4) == expected, "tier index #{tier}"
      assert @empower in DesignedLinks.reachable(spell4) == (tier == 9)
    end
  end

  test "the client data: the Empower's rows are on the caster, +3%, until removed" do
    rows = Store.get_spell4_effects(@empower)
    assert Enum.map(rows, & &1.dataBits00) == [141, 142, 143]

    for row <- rows do
      assert %{effectType: 11, targetFlags: 1, flags: 2, dataBits02: 0x3F83D70A} = row
      assert Map.get(row, :durationTime, 0) == 0
    end
  end

  # -- the zone ----------------------------------------------------------------------------------

  # Press the Spell4 with full Actuators; returns its cast id.
  defp press(ctx, spell4) do
    update_player(ctx, &Map.put(&1, :caster, Caster.new()))
    Instance.change_vital(ctx.zone, ctx.player, @actuators, 4)

    :ok =
      Instance.update_creature(ctx.zone, ctx.creature, fn c ->
        %{c | entity: %{c.entity | health: @health}}
      end)

    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, spell4}, ctx.creature)
    pending = info(ctx).caster.pending
    assert [cast_id] = for({id, %{spell4: %{id: ^spell4}}} <- pending, do: id)
    cast_id
  end

  # The damage of each tick of a Tier 8 channel whose Empower's multipliers are set to `factor`.
  defp ticks(ctx, factor) do
    update_player(ctx, fn info ->
      # No critical, no Multi-Hit, no glance.
      update_in(info.properties, &Map.merge(&1, %{154 => 0.0, 102 => 0.0, 34 => 0.0}))
    end)

    cast_id = press(ctx, @tier_8)
    eventually(fn -> empowered?(ctx) end)

    update_player(ctx, fn info ->
      Map.update!(info, :auras, fn auras ->
        Map.new(auras, fn
          {key, %{spell4_id: @empower} = aura} -> {key, put_in(aura.modifier.percentage, factor)}
          other -> other
        end)
      end)
    end)

    samples = sample(ctx, cast_id, [lost(ctx)])

    samples
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [a, b] -> b - a end)
    |> Enum.filter(&(&1 > 0))
  end

  defp sample(ctx, cast_id, acc) do
    running? = running?(ctx, cast_id)
    acc = [lost(ctx) | acc]

    if running? do
      Process.sleep(50)
      sample(ctx, cast_id, acc)
    else
      # A hit that lands after the channel's end.
      Process.sleep(600)
      Enum.reverse([lost(ctx) | acc])
    end
  end

  defp update_player(ctx, fun) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &update_in(&1.player_info[ctx.player], fun)
    )
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp running?(ctx, cast_id), do: is_map_key(info(ctx).caster.pending, cast_id)
  defp lost(ctx), do: @health - creature(ctx.zone, ctx.creature).entity.health

  defp empowered?(ctx),
    do: Enum.any?(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == @empower))

  defp starts do
    for {:server_spell_start, d} <- collect(300, @id), do: SpellPacketDecode.start(d).spell4_id
  end

  defp count(started, spell4_id), do: Enum.count(started, &(&1 == spell4_id))

  # -- the caster alone ----------------------------------------------------------------------------

  # A world of one creature, the cast's target.
  defp world do
    target = %{unit() | guid: 2, type: :creature, position: ahead(@pos, 0.0, 4.0)}

    %{
      units_near: fn _, _ -> [] end,
      unit: fn id -> if id == 2, do: target end,
      random: fn _, _ -> 1 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp unit do
    %{
      guid: 1,
      type: :player,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      class: 4,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{@actuators => 4}
    }
  end
end
