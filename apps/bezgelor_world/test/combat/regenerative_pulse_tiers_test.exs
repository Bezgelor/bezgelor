defmodule BezgelorWorld.Combat.RegenerativePulseTiersTest do
  @moduledoc """
  What Regenerative Pulse's Tier 4 and Tier 8 give, in a real zone instance (GitHub #2911).

    * Tier 4 (text 506197): "Cooldown is only triggered if Regenerative Pulse is cast a second time
      within `$(eff=204584.durationMS)`s". 83946 casts 78082 (shared cooldown 217 set to 0, and a mark
      of 5 s) when the mark is not there, else 78083, which takes the mark off.
    * Tier 8 (text 506198): "Restore `$(eff=205154.data01rawInt)` Spell Power to yourself", 78232.

  No client row casts 83946 or 78232 (`Spell.DesignedLinks.on_finish/1`). A Spell4's tier index is one
  more than the displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Caster, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_702
  @pos {1000.0, 10.0, 1000.0}

  @pulse 23_959
  @surged_pulse 31_034
  @shared_cooldown 217
  @spell_power 19
  @spell_surge_buff 47_439

  @window_check 83_946
  @mark 78_082
  @mark_off 78_083
  @power_grant 78_232
  @grants [@window_check, @mark, @mark_off, @power_grant]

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
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, player: player}
  end

  describe "Tier 4, the cooldown window" do
    test "below Tier 4 the first cast starts the cooldown and a second is refused", ctx do
      equip(ctx, 4)
      first = press(ctx, 1)
      assert first.started == [51_693]
      assert first.healed?
      assert_cooldown(ctx)

      second = press(ctx, 2)
      assert second.started == []
      refute second.healed?
    end

    test "the first cast starts no cooldown, a second within 5 s does and ends the window", ctx do
      equip(ctx, 5)
      first = press(ctx, 1)
      assert first.healed?
      assert first.started == [51_695, @window_check, @mark]
      assert mark?(ctx)
      assert_no_cooldown(ctx)
      # The client starts the timers with the cast; what it is told last is that they are over.
      assert first.cooldowns == %{{1, 51_695} => 0, {2, @shared_cooldown} => 0}

      second = press(ctx, 2)
      assert second.healed?, "the second cast was refused: #{inspect(second)}"
      assert second.started == [51_695, @window_check, @mark_off]
      refute mark?(ctx)
      assert_cooldown(ctx)
      assert second.cooldowns[{1, 51_695}] > 8_000
      assert second.cooldowns[{2, @shared_cooldown}] > 8_000

      third = press(ctx, 3)
      assert third.started == []
      refute third.healed?
    end

    for trip <- [:reload, :world_change] do
      test "the second cast keeps its deadline through #{trip}", ctx do
        equip(ctx, 5)
        assert press(ctx, 1).started == [51_695, @window_check, @mark]
        deadline = window(ctx).expires_at
        ctx = travel_with_cooldowns(ctx, unquote(trip))
        assert window(ctx).expires_at == deadline
        assert window(ctx).caster_guid == ctx.player
        assert_no_cooldown(ctx)

        second = press(ctx, 2)
        assert second.started == [51_695, @window_check, @mark_off]
        assert second.healed?
        refute mark?(ctx)
        assert_cooldown(ctx)
        assert press(ctx, 3).started == []
      end
    end

    test "loading time counts against the window", ctx do
      equip(ctx, 5)
      press(ctx, 1)
      deadline = window(ctx).expires_at

      ctx =
        travel_with_cooldowns(ctx, :reload, fn ->
          eventually(
            fn -> System.monotonic_time(:millisecond) >= deadline end,
            7_000,
            "window still open"
          )
        end)

      refute mark?(ctx)
      assert press(ctx, 2).started == [51_695, @window_check, @mark]
      assert_no_cooldown(ctx)
    end

    test "a reload without a first cast opens no window, and logout ends an open one", ctx do
      equip(ctx, 5)
      ctx = travel_with_cooldowns(ctx, :reload)
      refute mark?(ctx)
      assert press(ctx, 1).started == [51_695, @window_check, @mark]
      assert mark?(ctx)

      assert {:ok, _} = Instance.leave(ctx.zone, ctx.player)
      player = enter_player(ctx.zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
      ctx = %{ctx | player: player}
      refute mark?(ctx)
      assert press(ctx, 2).started == [51_695, @window_check, @mark]
      assert_no_cooldown(ctx)
    end

    test "a reload after expiry leaves the next cast as the first", ctx do
      equip(ctx, 5)
      press(ctx, 1)
      assert mark?(ctx)
      eventually(fn -> not mark?(ctx) end, 7_000, "the window did not end")
      ctx = travel_with_cooldowns(ctx, :reload)
      refute mark?(ctx)
      assert press(ctx, 2).started == [51_695, @window_check, @mark]
      assert_no_cooldown(ctx)
    end

    test "a cast after the 5 s are over is a first cast again", ctx do
      equip(ctx, 5)
      press(ctx, 1)
      assert mark?(ctx)
      eventually(fn -> not mark?(ctx) end, 7_000, "the window did not end")
      assert_no_cooldown(ctx)

      again = press(ctx, 2)
      assert again.started == [51_695, @window_check, @mark]
      assert_no_cooldown(ctx)
    end

    test "a surged cast opens the window for a normal one", ctx do
      equip(ctx, 5)
      surge(ctx)
      first = press(ctx, 1)
      assert first.started == [51_714, @window_check, @mark]
      assert_no_cooldown(ctx)

      Instance.clear_auras(ctx.zone, ctx.player)
      mark(ctx)
      second = press(ctx, 2)
      assert second.started == [51_695, @window_check, @mark_off]
      assert_cooldown(ctx)
    end

    test "another ability's cooldown is left alone", ctx do
      equip(ctx, 5)
      until = System.monotonic_time(:millisecond) + 60_000

      update_info(ctx, fn info ->
        %{info | caster: %{info.caster | cooldowns: %{27_638 => until}}}
      end)

      press(ctx, 1)
      assert %{27_638 => ^until} = info(ctx).caster.cooldowns
    end
  end

  describe "Tier 8, the Spell Power" do
    test "each cast grants it once, and Tier 7 does not", ctx do
      equip(ctx, 8)
      below = press(ctx, 1)
      assert below.healed?
      refute @power_grant in below.started

      equip(ctx, 9)
      fresh(ctx)
      first = press(ctx, 2)
      assert first.healed?
      assert Enum.count(first.started, &(&1 == @power_grant)) == 1
      # Tier 8 keeps Tier 4's window.
      assert @mark in first.started
      assert_no_cooldown(ctx)

      # In the window or not: the grant is every cast's.
      second = press(ctx, 3)
      assert Enum.count(second.started, &(&1 == @power_grant)) == 1

      refused = press(ctx, 4)
      assert refused.started == []
    end

    test "surged, Tier 8 grants it too", ctx do
      equip(ctx, 9)
      surge(ctx)
      started = press(ctx, 1).started
      assert 51_718 in started, "not surged: #{inspect(started)}"
      assert Enum.count(started, &(&1 == @power_grant)) == 1
    end

    # Spell Power refills by itself, so the amount is read from the grant's own action.
    test "it is 6 Spell Power, to the caster" do
      request = %{spell4_id: @power_grant, user_initiated: false}
      {caster, _} = Caster.cast(Caster.new(), request, unit(), 0)
      [cast_id] = Map.keys(caster.pending)
      {_, actions} = Caster.execute(caster, cast_id, unit(), 0, world())
      assert [{1, 6}] = for({:modify_vital, guid, _vital, n} <- actions, do: {guid, trunc(n)})
    end
  end

  test "normal and surged, each tier index gives its own and the lower tier's grants" do
    for tier <- 1..9, base <- [@pulse, @surged_pulse] do
      {:ok, spell4} = Store.get_spell4_for_tier(base, tier)

      expected =
        cond do
          tier == 9 -> [@window_check, @power_grant]
          tier >= 5 -> [@window_check]
          true -> []
        end

      assert DesignedLinks.on_finish(spell4) == expected, "#{base} tier index #{tier}"
    end

    # The surged spell is the client's alternate of the normal one, tier for tier.
    for tier <- 1..9 do
      {:ok, %{id: id}} = Store.get_spell4_for_tier(@pulse, tier)
      {:ok, %{id: surged}} = Store.get_spell4_for_tier(@surged_pulse, tier)
      assert Store.get_spell4_aura(id).spell4IdMechanicAlternateSpell == surged
    end
  end

  # -- the player ------------------------------------------------------------------------------

  defp window(ctx), do: Enum.find(Map.values(info(ctx).auras), &(&1.spell4_id == @mark))

  defp travel_with_cooldowns(ctx, trip, loading \\ fn -> :ok end) do
    character = Map.put(info(ctx).character, :login, false)
    zone = if trip == :reload, do: ctx.zone, else: elem(start_zone(), 0)

    assert {:ok, entity, spells, _} =
             Instance.transfer_out(ctx.zone, ctx.player, :with_spec, trip == :reload)

    guid = BezgelorCore.EntityId.next_player(@id)
    on_exit(fn -> BezgelorCore.EntityId.next_player(@id) end)
    assert guid != ctx.player
    loading.()

    session = %{pending_teleport: spells, carried_cooldowns: spells.cooldowns}
    carried = BezgelorProtocol.Teleport.carried_spell_state(session)

    assert :ok =
             Instance.enter(
               zone,
               %{entity | guid: guid},
               character,
               connection(@id),
               %{},
               nil,
               carried
             )

    %{ctx | zone: zone, player: guid}
  end

  defp equip(ctx, tier) do
    packet = %ClientRequestActionSetChanges{
      actions: [@pulse],
      action_set_index: 0,
      action_tiers: [{@pulse, tier}]
    }

    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[0]
      set.slots[0] == @pulse and Map.get(set.tiers, @pulse, 1) == tier
    end)
  end

  # Press the ability, hurt, and watch for a second: the Spell4 ids started, oldest first, whether
  # the cast healed, and the last cooldown the client was told, by timer (`{type, id}`).
  defp press(ctx, n) do
    :ok = Instance.update_entity(ctx.zone, ctx.player, &%{&1 | health: div(&1.max_health, 2)})
    flush_sent()
    cast(ctx.zone, ctx.player, @pulse, ctx.player, n)
    sent = collect(1_000, @id)

    started =
      for {:server_spell_start, data} <- sent,
          id = start_of(data),
          id in @grants or base_of(id) in [@pulse, @surged_pulse],
          do: id

    cooldowns =
      for {:server_spell_cooldown_start, data} <- sent, into: %{} do
        cooldown_of(data)
      end

    # The smaller heal row gives 34.51 a level, 1,725 at level 50; regeneration gives far less.
    entity = zone_state(ctx.zone).entities[ctx.player]
    healed? = entity.health - div(entity.max_health, 2) > 1_500

    %{started: started, healed?: healed?, cooldowns: cooldowns}
  end

  defp surge(ctx) do
    Instance.change_vital(ctx.zone, ctx.player, @spell_power, 100)
    server_cast(ctx, @spell_surge_buff)
  end

  defp mark(ctx), do: server_cast(ctx, @mark)

  defp server_cast(ctx, spell4_id) do
    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: spell4_id,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> aura?(ctx, spell4_id) end)
  end

  defp fresh(ctx) do
    Instance.clear_auras(ctx.zone, ctx.player)
    update_info(ctx, &Map.put(&1, :caster, Caster.new()))
  end

  defp assert_no_cooldown(ctx) do
    now = System.monotonic_time(:millisecond)
    caster = info(ctx).caster
    assert for({id, until} <- caster.cooldowns, until > now, do: id) == []
    assert for({id, {_, until}} <- caster.shared_cooldowns, until > now, do: id) == []
  end

  defp assert_cooldown(ctx) do
    now = System.monotonic_time(:millisecond)
    assert {_source, until} = info(ctx).caster.shared_cooldowns[@shared_cooldown]
    assert_in_delta until - now, 9_000, 900
  end

  defp mark?(ctx), do: aura?(ctx, @mark)

  defp aura?(ctx, spell4_id),
    do: Enum.any?(Map.values(Map.get(info(ctx), :auras) || %{}), &(&1.spell4_id == spell4_id))

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]

  defp update_info(ctx, fun) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &update_in(&1.player_info[ctx.player], fun)
    )
  end

  defp base_of(spell4_id) do
    {:ok, %{base_spell_id: base}} = Store.get(:spells, spell4_id)
    base
  end

  defp start_of(data) do
    {:ok, _id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end

  defp cooldown_of(data) do
    {:ok, type, r} = data |> PacketReader.new() |> PacketReader.read_bits(3)
    {:ok, _source, r} = PacketReader.read_bits(r, 18)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, ms, _} = PacketReader.read_uint32(r)
    {{type, id}, ms}
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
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
      class: 7,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{9 => 0}
    }
  end
end
