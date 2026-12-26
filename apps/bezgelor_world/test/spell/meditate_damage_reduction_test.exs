defmodule BezgelorWorld.Spell.MeditateDamageReductionTest do
  @moduledoc """
  The Esper's Meditate (Spell4Base 19028) from its displayed Tier 4 up (tier index 5): "Damage taken
  while channeling reduced by $(eff=131893.data02pctSub)", a row of "Esper - Meditate - T4 Damage
  Reduction" (Spell4 55281: properties 159, 160 and 161 times 0.5 for 5 s), which no client row casts.
  The channel is 5 s long, 2 s at Tier 8 (tier index 9).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @player_id 47_428
  @pos {1000.0, 10.0, 1000.0}
  @meditate 19_028
  @reduction 55_281
  # Speed Burst's Swiftness, which a dash's proc casts.
  @swiftness 60_984
  # Meditate at tier index 1, 4, 5 and 9.
  @tier_0 32_818
  @tier_3 55_267
  @tier_4 55_268
  @tier_8 55_272

  describe "damage taken in a zone" do
    setup do
      {zone, _world_id} = start_zone()

      esper =
        enter_player(zone, @player_id, class: 3, level: 50, position: @pos, health: 1_000_000)

      attacker = passive_attacker(zone)
      {:ok, zone: zone, esper: esper, attacker: attacker, baseline: hits(zone, attacker, esper)}
    end

    test "Tier 4 halves it from the press until the player stops the channel", ctx do
      channel = press(ctx, @tier_4)
      # Before the first pulse, which comes at 1000 ms.
      assert zone_caster(ctx).pending[channel].step == 0
      assert hits(ctx) == halved(ctx.baseline)

      Instance.stop_cast(ctx.zone, ctx.esper, channel)
      assert hits(ctx) == ctx.baseline
      refute reduced?(ctx)
      refute channeling?(ctx, channel)
    end

    test "Tier 4 keeps it through the pulses, and loses it with the last", ctx do
      channel = press(ctx, @tier_4)

      # Past many checks of what an aura persists on (every 250 ms) and four of the five pulses.
      eventually(
        fn -> pulses(ctx, channel) == 4 end,
        6_000,
        "the channel did not reach its fourth pulse"
      )

      assert hits(ctx) == halved(ctx.baseline)
      assert channeling?(ctx, channel)

      eventually(fn -> not channeling?(ctx, channel) end, 3_000, "the channel did not end")
      assert hits(ctx) == ctx.baseline
    end

    test "moving out of the channel ends it", ctx do
      channel = press(ctx, @tier_4)
      Process.sleep(1_200)
      assert hits(ctx) == halved(ctx.baseline)

      {x, y, z} = @pos
      move(ctx.zone, ctx.esper, {x + 3.0, y, z})
      assert hits(ctx) == ctx.baseline
      refute channeling?(ctx, channel)
    end

    test "an interrupt by another unit ends it", ctx do
      channel = press(ctx, @tier_4)
      assert hits(ctx) == halved(ctx.baseline)

      interrupt(ctx)
      assert hits(ctx) == ctx.baseline
      refute channeling?(ctx, channel)
    end

    test "a dash pressed with it ends the channel before the reduction lands, and none lands",
         ctx do
      # The zone reads the dash, the press and the state in one go, before either cast executes.
      {world, instance} = ctx.zone
      via = Instance.via_tuple(world, instance)
      :sys.suspend(via)
      Instance.mobility(ctx.zone, ctx.esper, {:dash, 1})
      cast(ctx.zone, ctx.esper, {:spell4, @tier_4}, ctx.esper)
      request = :gen_server.send_request(via, :get_state)
      :sys.resume(via)

      {:reply, state} = :gen_server.receive_response(request, 10_000)
      queued = state.player_info[ctx.esper].caster
      channel = id_of(queued, @tier_4)
      assert is_integer(channel) and is_integer(id_of(queued, @reduction))

      eventually(fn -> zone_caster(ctx).pending == %{} end)
      refute reduced?(ctx), "the reduction (Spell4 #{@reduction}) landed with no channel"
      assert hits(ctx) == ctx.baseline
    end

    test "Tier 8 has it for its 2 s channel, not for the 5 s of the row", ctx do
      channel = press(ctx, @tier_8)
      assert hits(ctx) == halved(ctx.baseline)

      eventually(fn -> not channeling?(ctx, channel) end)
      assert hits(ctx) == ctx.baseline
    end

    for {tier, spell4_id} <- [{0, @tier_0}, {3, @tier_3}] do
      test "at Tier #{tier} the channel reduces nothing", ctx do
        cast(ctx.zone, ctx.esper, {:spell4, unquote(spell4_id)}, ctx.esper)
        channel = channel_id(ctx, unquote(spell4_id))
        Process.sleep(1_200)
        assert channeling?(ctx, channel)
        assert hits(ctx) == ctx.baseline
        refute reduced?(ctx)
      end
    end
  end

  describe "the caster" do
    test "a channel run to its end takes the reduction off with its last pulse, once" do
      {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @tier_4}, unit(), 0)
      channel = id_of(caster, @tier_4)
      caster = land_reduction(caster)

      {caster, removed} =
        Enum.reduce(1..5, {caster, removals(actions, 0)}, fn pulse, {caster, removed} ->
          {caster, actions} = Caster.execute(caster, channel, unit(), pulse * 1_000)
          {caster, removed ++ removals(actions, pulse)}
        end)

      assert removed == [{5, 1, {:spell4, @reduction}}]
      refute Map.has_key?(caster.pending, channel)
    end

    test "a channel stopped before the reduction has landed leaves none to land" do
      {caster, _} = Caster.cast(Caster.new(), %{spell4_id: @tier_4}, unit(), 0)
      waiting = id_of(caster, @reduction)
      assert is_integer(waiting)
      {caster, _} = Caster.stop(caster, id_of(caster, @tier_4), unit(), 0)

      assert caster.pending == %{}
      assert {_, []} = Caster.execute(caster, waiting, unit(), 0)
    end

    # A dash pressed just before Meditate runs its counter between the press and the reduction's
    # landing. It spares instant casts the server set off, but not one its channel holds.
    test "the caster's own counter leaves no waiting reduction, and spares another instant" do
      {caster, waiting, other} = waiting_with_another_instant()
      {caster, actions} = Caster.counter_own(caster, 0x101, unit(), 0)

      assert Map.keys(caster.pending) == [other],
             "the reduction (Spell4 #{@reduction}) still waits to land with no channel"

      assert waiting in interrupted(actions)
      refute other in interrupted(actions)
      assert {_, []} = Caster.execute(caster, waiting, unit(), 0)
    end

    # SpellForceRemoveChanneled, and a press of another ability.
    test "a channel stopped by its spell leaves no waiting reduction, and spares another instant" do
      {caster, waiting, other} = waiting_with_another_instant()
      channel = id_of(caster, @tier_4)

      {caster, actions, stopped} =
        Caster.interrupt_matching(caster, &(&1.id == @tier_4), 0x08, 1)

      assert Map.keys(caster.pending) == [other],
             "the reduction (Spell4 #{@reduction}) still waits to land with no channel"

      assert Map.keys(stopped) == [channel]
      assert waiting in interrupted(actions)
      refute other in interrupted(actions)
      assert {_, []} = Caster.execute(caster, waiting, unit(), 0)
    end

    test "a waiting reduction stays while its channel does" do
      {caster, waiting, other} = waiting_with_another_instant()

      {after_none, [], stopped} = Caster.interrupt_matching(caster, fn _ -> false end, 0x08, 1)
      assert stopped == %{}
      assert after_none.pending == caster.pending

      {after_other, _, _} = Caster.interrupt_matching(caster, &(&1.id == @swiftness), 0x08, 1)
      refute Map.has_key?(after_other.pending, other)
      assert Map.has_key?(after_other.pending, waiting)
      land_reduction(after_other)
    end

    test "only the player's own press gives it" do
      for {request, unit} <- [
            {%{user_initiated: false}, unit()},
            {%{}, %{unit() | type: :creature}}
          ] do
        {caster, _} =
          Caster.cast(Caster.new(), Map.put(request, :spell4_id, @tier_4), unit, 0)

        assert id_of(caster, @tier_4)
        refute id_of(caster, @reduction)
      end
    end

    test "another channel that ends takes nothing off" do
      # The Medic's Discharge.
      {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: 38_201}, unit(), 0)
      [channel] = Map.keys(caster.pending)
      {caster, actions} = Caster.stop(caster, channel, unit(), 100)
      assert caster.pending == %{}
      assert removals(actions, 0) == []
    end
  end

  test "the links: from tier index 5 up, and only Meditate's ends with its cast" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@meditate, tier)
      expected = if tier >= 5, do: [@reduction], else: []
      assert DesignedLinks.on_start(spell4) == expected, "tier index #{tier}"
      assert DesignedLinks.while_channeling(spell4) == expected, "tier index #{tier}"
    end

    # Rapid Fire's Tier 4 passive outlasts its cast.
    {:ok, rapid_fire} = Store.get_spell4_for_tier(21_056, 5)
    assert DesignedLinks.on_start(rapid_fire) == [77_240]
    assert DesignedLinks.while_channeling(rapid_fire) == []
  end

  test "the client data: 55281 halves the damage taken of each school" do
    rows = Store.get_spell4_effects(@reduction)
    assert Enum.sort(for row <- rows, do: row.dataBits00) == [159, 160, 161]

    for row <- rows do
      assert <<0.5::float-32>> == <<row.dataBits02::32>>
      assert row.durationTime == 5_000
    end
  end

  # -- the zone ----------------------------------------------------------------------------------

  # Press Meditate and wait for the reduction. Returns the channel's cast id.
  defp press(ctx, spell4_id) do
    cast(ctx.zone, ctx.esper, {:spell4, spell4_id}, ctx.esper)
    channel = channel_id(ctx, spell4_id)

    eventually(
      fn -> reduced?(ctx) end,
      900,
      "no damage reduction (Spell4 #{@reduction}) while channeling"
    )

    channel
  end

  defp channel_id(ctx, spell4_id), do: ctx |> zone_caster() |> id_of(spell4_id)
  defp channeling?(ctx, channel), do: Map.has_key?(zone_caster(ctx).pending, channel)
  defp pulses(ctx, channel), do: get_in(zone_caster(ctx).pending, [channel, :step])
  defp zone_caster(ctx), do: zone_state(ctx.zone).player_info[ctx.esper].caster

  defp reduced?(ctx) do
    auras = Map.get(zone_state(ctx.zone).player_info[ctx.esper], :auras) || %{}
    Enum.count(auras, fn {_id, aura} -> aura.spell4_id == @reduction end) == 3
  end

  # What an interrupting effect of the attacker's does as it lands.
  defp interrupt(%{zone: {world, instance}} = ctx) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      actions = [{:interrupt_cast, ctx.esper}]

      {:noreply, state} =
        Instance.handle_info(
          {:creature_spell_impact, ctx.attacker, ctx.esper, actions, nil},
          state
        )

      state
    end)
  end

  defp hits(ctx), do: hits(ctx.zone, ctx.attacker, ctx.esper)

  # Health and shield a fixed hit of each school takes.
  defp hits(zone, attacker, target) do
    set_test_shield(zone, target)

    for school <- [1, 2, 3] do
      {health, shield} = fixed_hit(zone, attacker, target, school)
      assert health > 0 and shield > 0
      health + shield
    end
  end

  defp halved(hits), do: Enum.map(hits, &round(&1 * 0.5))

  # -- the caster alone --------------------------------------------------------------------------

  defp id_of(caster, spell4_id),
    do:
      Enum.find_value(caster.pending, fn {id, cast} -> if cast.spell4.id == spell4_id, do: id end)

  # Meditate just pressed, its reduction not landed yet, and an instant cast of a proc waiting too.
  defp waiting_with_another_instant do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_id: @tier_4}, unit(), 0)

    {caster, _} =
      Caster.cast(caster, %{spell4_id: @swiftness, user_initiated: false}, unit(), 0)

    waiting = id_of(caster, @reduction)
    other = id_of(caster, @swiftness)
    assert is_integer(waiting) and is_integer(other)
    {caster, waiting, other}
  end

  defp interrupted(actions),
    do:
      for(
        {:to_caster, :server_spell_interrupted1, <<id::little-32, _::binary>>} <- actions,
        do: id
      )

  defp land_reduction(caster) do
    {caster, actions} = Caster.execute(caster, id_of(caster, @reduction), unit(), 0)
    assert Enum.count(actions, &match?({:apply_aura, 1, %{spell4_id: @reduction}}, &1)) == 3
    caster
  end

  defp removals(actions, at),
    do: for({:remove_auras, guid, selector, _reason, _opts} <- actions, do: {at, guid, selector})

  defp unit do
    %{
      guid: 1,
      type: :player,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      class: 3,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{15 => 1_000}
    }
  end
end
