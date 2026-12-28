defmodule BezgelorWorld.Combat.TierCastProcsTest do
  @moduledoc """
  Two ability tiers whose listener is a Proc row on trigger 10 (the holder cast a spell), GitHub #2911,
  in a real zone instance:

    * Flame Burst, Tier 4: "Landing a magic attack reduces Flame Burst's cooldown by 0.5s" (text
      506166). Ranks 5 to 9 put "Flame Burst - CDR Proc" (59598, 8 s) on the Spellslinger; its row
      142941 names spell group 474 (the magic attacks) and casts 54288, -500 ms on group 473 (Flame
      Burst), once per 250 ms.
    * Shield Burst, Tier 8: it restores shield within 3 s of Bolstering Strike or Emergency Reserves.
      The Warrior's On Start (46707) row 128641 names group 568 (those two) and casts the 3 s marker
      54379 while Shield Burst is on the action set (condition 25979). Only rank 9 (57703) has the
      restore (row 200859, condition 22733: under the marker) and the marker's removal (200860).

  A Spell4's tier index is one more than the displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @id 7_911
  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000

  @flame_burst 30_666
  @flame_ready 69_706
  @flame_listener 59_598
  @quick_draw 27_638
  @charged_shot 20_684
  @charged_c1 34_720
  @ignite 34_756
  # Its 1 s cast, and its first burn.
  @ignite_ms 2_500

  @shield_burst 37_245
  @marker 54_379
  @bolstering_strike 32_345
  @emergency_reserves 32_358
  @menacing_strike 61_053
  @max_shield 1_000
  @kinetic_energy 6

  setup do
    for {key, value} <- [ability_store: :memory, innate_passives: true] do
      previous = Application.fetch_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, value)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end)
    end

    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)
    on_exit(fn -> Persistence.reset(@id) end)
    :ok
  end

  describe "Flame Burst" do
    test "Tier 4: a landed magic attack takes 0.5 s off the running cooldown" do
      ctx = spellslinger(5)
      before = flame_burst(ctx)
      assert aura?(ctx, @flame_listener)

      # A tap of Charged Shot: its first stage, 34720.
      cast(ctx.zone, ctx.player, @charged_shot, ctx.creature, 2)
      Process.sleep(200)
      Instance.release_spell(ctx.zone, ctx.player, @charged_shot)
      eventually(fn -> hurt?(ctx) end)
      Process.sleep(200)

      assert cooldown(ctx) == before - 500
    end

    test "Tier 3 has no listener: a landed magic attack leaves the cooldown" do
      ctx = spellslinger(4)
      before = flame_burst(ctx)
      refute aura?(ctx, @flame_listener)
      strike(ctx, @charged_c1)
      assert hurt?(ctx)
      assert cooldown(ctx) == before
    end

    test "Tier 4: a physical attack does not count" do
      ctx = spellslinger(5)
      before = flame_burst(ctx)
      cast(ctx.zone, ctx.player, @quick_draw, ctx.creature, 2)
      eventually(fn -> hurt?(ctx) end)
      Process.sleep(200)
      assert aura?(ctx, @flame_listener)
      assert cooldown(ctx) == before
    end

    test "Tier 4: a magic attack that hits no one does not count" do
      ctx = spellslinger(5)
      before = flame_burst(ctx)
      move(ctx.zone, ctx.player, @pos, :math.pi())
      flush_sent()
      strike(ctx, @charged_c1, 0)

      # It ran, under the listener, and reached only the Spellslinger (its row 80977, on the caster):
      # a refused cast would leave the cooldown too.
      assert [%{target_ids: reached}] = executions(ctx, @charged_c1)
      assert reached == [ctx.player]
      assert aura?(ctx, @flame_listener)
      refute hurt?(ctx)
      assert cooldown(ctx) == before, "a cast that hit no one shortened the cooldown"
    end

    # The selected foe is in range, behind the player: the cast names it as its target, and none of the
    # cast's rows, which aim at its area, reach it.
    for {name, spell4_id, wait} <- [
          {"Charged Shot", @charged_c1, 600},
          {"Ignite", @ignite, @ignite_ms}
        ] do
      test "Tier 4: #{name} that misses the selected foe does not count" do
        ctx = spellslinger(5)
        before = flame_burst(ctx)
        move(ctx.zone, ctx.player, @pos, :math.pi())
        flush_sent()
        strike(ctx, unquote(spell4_id), ctx.creature, unquote(wait))

        assert [_] = executions(ctx, unquote(spell4_id))
        assert aura?(ctx, @flame_listener)
        refute hurt?(ctx)

        assert cooldown(ctx) == before,
               "a cast that missed the selected foe shortened the cooldown"
      end
    end

    # Ignite's own row aims at the caster: it launches 34754, which burns the foe and is not in the group.
    test "Tier 4: Ignite counts once, by the spell it launches" do
      ctx = spellslinger(5)
      before = flame_burst(ctx)
      strike(ctx, @ignite, ctx.creature, @ignite_ms)
      assert hurt?(ctx)
      assert cooldown(ctx) == before - 500
    end

    test "Tier 4: once per 250 ms, and only while the 8 s listener lasts" do
      ctx = spellslinger(5)
      before = flame_burst(ctx)

      # Both in one callback of the zone, so inside one window.
      update_state(ctx, fn state ->
        Enum.reduce(1..2, state, fn _, state ->
          request = %{spell4_id: @charged_c1, target_id: ctx.creature, user_initiated: false}
          {:noreply, state} = Instance.handle_cast({:cast_spell, ctx.player, request}, state)
          state
        end)
      end)

      Process.sleep(300)
      assert cooldown(ctx) == before - 500

      strike(ctx, @charged_c1)
      assert cooldown(ctx) == before - 1_000

      expire(ctx, @flame_listener)
      strike(ctx, @charged_c1)
      assert cooldown(ctx) == before - 1_000
    end
  end

  describe "Shield Burst" do
    test "Tier 8 restores shield after Bolstering Strike and after Emergency Reserves" do
      for opener <- [@bolstering_strike, @emergency_reserves] do
        ctx = warrior(9)
        strike(ctx, opener)
        # Bolstering Strike's shield restore (32346) follows its hit, 400 ms after the press.
        eventually(fn -> aura?(ctx, @marker) end, 1_500, "no marker after #{opener}")
        assert shield_after_burst(ctx) > 100, "no shield after #{opener}"
        refute aura?(ctx, @marker), "the marker is used up"

        # Used up: a second Shield Burst inside the 3 s restores nothing.
        assert shield_after_burst(ctx) == 100
      end
    end

    test "Tier 7 restores none after an opener" do
      ctx = warrior(8)
      strike(ctx, @emergency_reserves)
      assert shield_after_burst(ctx) == 100
    end

    test "Tier 8 restores none without an opener, or after another ability" do
      ctx = warrior(9)
      assert shield_after_burst(ctx) == 100
      strike(ctx, @menacing_strike)
      refute aura?(ctx, @marker)
      assert shield_after_burst(ctx) == 100
    end

    test "Tier 8 restores none once the 3 s are over" do
      ctx = warrior(9)
      strike(ctx, @emergency_reserves)
      assert %{duration: 3_000} = aura(ctx, @marker)
      expire(ctx, @marker)
      assert shield_after_burst(ctx) == 100
    end

    test "no marker with Shield Burst off the action set" do
      ctx = warrior(9)
      update_info(ctx, &put_in(&1.spells.action_set, []))
      strike(ctx, @emergency_reserves)
      refute aura?(ctx, @marker)
    end
  end

  # -- the players -----------------------------------------------------------------------------

  defp spellslinger(tier) do
    ctx = fighter(7)
    equip(ctx, @flame_burst, tier, [@quick_draw, @charged_shot])
    ctx
  end

  defp warrior(tier) do
    ctx = fighter(1)
    equip(ctx, @shield_burst, tier, [])
    # Bolstering Strike asks for 250.
    Instance.change_vital(ctx.zone, ctx.player, @kinetic_energy, 1_000)
    ctx
  end

  # A level 50 player that never crits or Multi-Hits, and a creature 4 m in front that never deflects.
  defp fighter(class) do
    {zone, world} = start_zone()
    Persistence.reset(@id)
    player = enter_player(zone, @id, class: class, level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(world, ahead(@pos, 0.0, 4.0), health: @health, level: 50)
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    Instance.set_target(zone, player, creature)
    ctx = %{zone: zone, player: player, creature: creature}

    update_info(ctx, fn info ->
      Map.update!(info, :properties, &Map.merge(&1, %{34 => 0.0, 102 => 0.0, 154 => 0.0}))
    end)

    ctx
  end

  defp equip(ctx, base, tier, others) do
    packet = %ClientRequestActionSetChanges{
      actions: [base | others],
      action_set_index: 0,
      action_tiers: [{base, tier}]
    }

    eventually(fn ->
      :ok = Instance.update_creature(ctx.zone, ctx.creature, &%{&1 | ai: AI.exit_combat(&1.ai)})
      update_state(ctx, &%{&1 | players_in_combat: MapSet.new()})
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[0]
      set.slots[0] == base and Map.get(set.tiers, base, 1) == tier
    end)
  end

  # Press Flame Burst (made usable as a critical does), heal the creature, and return when the
  # cooldown ends.
  defp flame_burst(ctx) do
    strike(ctx, @flame_ready, ctx.player)
    cast(ctx.zone, ctx.player, @flame_burst, ctx.creature, 1)
    eventually(fn -> hurt?(ctx) end)
    Process.sleep(200)

    :ok =
      Instance.update_creature(ctx.zone, ctx.creature, fn c ->
        %{c | entity: %{c.entity | health: @health}}
      end)

    refute hurt?(ctx)
    cooldown(ctx)
  end

  # The end of Flame Burst's cooldown (the zone's clock), whatever its rank.
  defp cooldown(ctx) do
    {:ok, %{id: rank}} =
      BezgelorData.Store.get_spell4_for_tier(
        @flame_burst,
        info(ctx).spec.sets[0].tiers[@flame_burst]
      )

    Map.fetch!(info(ctx).caster.cooldowns, rank)
  end

  # Shield Burst pressed at 100 of 1,000 shield, with no cooldown and the shield's refill held off.
  defp shield_after_burst(ctx) do
    update_info(ctx, fn info ->
      info
      |> Map.put(:caster, Caster.new())
      |> Map.update!(:properties, &Map.put(&1, 41, @max_shield))
      |> Map.put(:shield, 100)
      |> Map.put(:shield_hit_at, System.monotonic_time(:millisecond) + 10_000_000)
    end)

    Instance.change_vital(ctx.zone, ctx.player, @kinetic_energy, 1_000)
    health = creature(ctx.zone, ctx.creature).entity.health
    cast(ctx.zone, ctx.player, @shield_burst, ctx.creature, System.unique_integer([:positive]))
    eventually(fn -> creature(ctx.zone, ctx.creature).entity.health < health end)
    Process.sleep(300)
    {shield, _max} = PlayerResources.shield_values(info(ctx))
    shield
  end

  # The player's cast of `spell4_id`, and time for it and what it sets off to land.
  defp strike(ctx, spell4_id, target \\ nil, wait \\ 600) do
    request = %{
      spell4_id: spell4_id,
      target_id: target || ctx.creature,
      user_initiated: false
    }

    Instance.cast_spell(ctx.zone, ctx.player, request)
    Process.sleep(wait)
  end

  # The ServerSpellGo packets, received since `flush_sent/0`, of the player's casts of `spell4_id`.
  defp executions(ctx, spell4_id) do
    packets = collect(0, @id)

    casts =
      for {:server_spell_start, data} <- packets,
          %{caster_id: caster, spell4_id: ^spell4_id} = start <- [SpellPacketDecode.start(data)],
          caster == ctx.player,
          do: start.server_unique_id

    for {:server_spell_go, data} <- packets,
        go = SpellPacketDecode.go(data),
        go.server_unique_id in casts,
        do: go
  end

  # The aura's time is up: its end is set to now, and the zone's own sweep takes it off.
  defp expire(ctx, spell4_id) do
    %{effect_unique_id: key} = aura(ctx, spell4_id)
    now = System.monotonic_time(:millisecond)
    update_info(ctx, &put_in(&1.auras[key].expires_at, now - 1))
    eventually(fn -> not aura?(ctx, spell4_id) end)
  end

  defp hurt?(ctx), do: creature(ctx.zone, ctx.creature).entity.health < @health
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp aura?(ctx, spell4_id), do: aura(ctx, spell4_id) != nil

  defp aura(ctx, spell4_id),
    do: Enum.find(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == spell4_id))

  defp update_info(ctx, fun), do: update_state(ctx, &update_in(&1.player_info[ctx.player], fun))

  defp update_state(%{zone: {world, instance}}, fun),
    do: :sys.replace_state(Instance.via_tuple(world, instance), fun)
end
