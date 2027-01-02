defmodule BezgelorWorld.Combat.FieldAuraFinishTest do
  @moduledoc """
  A ChanneledField whose pulses put on an aura gets its ServerSpellFinish once the aura is gone, in a real zone instance:
  the Finish drops the buffs its ServerSpellGos listed (0x1407177b0), so with the Finish at the last pulse Tether Mine's
  crowd control lost its icon early. (Restraint's root ends with its field: `FieldRootUnbrokenTest`.) A field is never its caster's current cast on the client (0x1407a1820), so nothing
  of the channel stays with it. A Channeled cast is (Blade Dance), and still ends at its last pulse.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.CastMethod
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_802
  @pos {1000.0, 10.0, 1000.0}

  # The fields Restraint and Tether Mine (Tier 4) cast: five pulses in 4 s, a root of 3 s and a crowd control of 1 s.
  @restraint 38_836
  @tether_field 70_814
  # Blade Dance at Tier 4: Channeled with a cast bar, five pulses in 2 s, a buff of 2.5 s on its caster.
  @blade_dance 54_365
  # Annihilation's field at Tier 4: damage only, seven pulses in 3 s.
  @annihilation 60_038

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 3, level: 50, position: @pos, health: 1_000_000)

    foe =
      spawn_creature(world_id, ahead(@pos, 0.0, 3.0),
        level: 50,
        health: 50_000_000
      )

    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    view(foe, zone_state(zone).player_info[player].connection)
    flush_sent()
    {:ok, zone: zone, player: player, foe: foe}
  end

  for {name, spell} <- [{"Restraint", @restraint}, {"Tether Mine", @tether_field}] do
    test "#{name}: the field ends on the client after its last aura has", ctx do
      cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, ctx.foe)
      told = until_finished(unquote(spell))
      assert Enum.count(told, &(&1 == :go)) == 5, inspect(told)
      # (each pulse can put the aura on anew)
      assert Enum.take(told, -2) == [{:removed, ctx.foe}, :finish],
             "the cast ended first: #{inspect(told)}"
    end
  end

  # Controls: no aura, nothing to wait for; and a Channeled cast is over on the client with its Finish alone.
  test "Annihilation's field, which leaves no aura, ends at its last pulse", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @annihilation}, ctx.foe)
    told = until_finished(@annihilation)
    waited = System.monotonic_time(:millisecond) - Process.get(:last_go_at)
    assert told == List.duplicate(:go, 7) ++ [:finish]
    assert waited < 1_000, "its Finish waited #{waited} ms after the last pulse"
  end

  test "Blade Dance ends at its last pulse, and its buff with it", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @blade_dance}, ctx.foe)
    told = until_finished(@blade_dance)
    waited = System.monotonic_time(:millisecond) - Process.get(:last_go_at)
    assert Enum.count(told, &(&1 == :go)) == 5
    assert List.last(told) == :finish and waited < 300, "its Finish waited #{waited} ms: #{inspect(told)}"

    refute Enum.any?(zone_state(ctx.zone).player_info[ctx.player].auras, fn {_, a} ->
             a.spell4_id == @blade_dance
           end)
  end

  test "a creature due to leave goes at once, and its field ends on the client first", ctx do
    look = fn state ->
      with %{creature_casters: %{} = casters} <- state,
           %{finishing: finishing} <- casters[ctx.foe],
           {id, _} <- Enum.find(finishing, &match?({_id, %{over: true}}, &1)),
           do: id,
           else: (_ -> nil)
    end

    leave = fn id, state ->
      held = for {_, a} <- state.player_info[ctx.player].auras, a.cast_key == {ctx.foe, id}, do: a
      incarnation = Map.get(state.zone_creatures.creatures[ctx.foe], :incarnation, 0)

      state =
        update_in(
          state.zone_creatures.creatures[ctx.foe],
          &Map.merge(&1, %{auto_attack: false, attack_override: nil})
        )

      {:noreply, state} = Instance.handle_info({:despawn_unit, ctx.foe, incarnation}, state)
      left = state.zone_creatures.creatures[ctx.foe]
      {{held, left == nil or left.ai.state == :dead}, state}
    end

    {id, {held, gone?}} =
      catch_state(ctx.zone, look, leave, fn ->
        :ok =
          Instance.update_creature(
            ctx.zone,
            ctx.foe,
            &Map.merge(&1, %{auto_attack: true, attack_override: @tether_field})
          )

        Instance.creature_enter_combat(ctx.zone, ctx.foe, ctx.player)
      end)

    assert held != [], "the player was not held, so nothing was waited for"
    assert gone?, "it stayed for the crowd control its field left on the player"
    assert_receive {:sent, @id, :server_spell_finish, <<^id::little-32>>}, 1_000
  end

  test "which channels may wait" do
    waits? = fn id ->
      {:ok, spell4} = BezgelorData.Store.get(:spells, id)
      CastMethod.finish_waits_for_auras?(spell4)
    end

    assert waits?.(@restraint)
    assert waits?.(@tether_field)
    refute waits?.(@blade_dance)
    # Rayna's Molten Wave: a field whose telegraph has no end of its own.
    refute waits?.(54_394)
    # Stagger, Multiphase.
    refute waits?.(38_780)
  end

  # What the client was told of the cast of `spell`, up to its Finish.
  defp until_finished(spell, id \\ nil) do
    receive do
      {:sent, @id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        until_finished(spell, if(start.spell4_id == spell, do: start.server_unique_id, else: id))

      {:sent, @id, :server_spell_go, <<^id::little-32, _::binary>>} when id != nil ->
        Process.put(:last_go_at, System.monotonic_time(:millisecond))
        [:go | until_finished(spell, id)]

      {:sent, @id, :server_spell_buff_remove_single, <<^id::little-32, unit::little-32>>}
      when id != nil ->
        [{:removed, unit} | until_finished(spell, id)]

      {:sent, @id, :server_spell_buff_remove, <<^id::little-32, 1::little-32, unit::little-32>>}
      when id != nil ->
        [{:removed, unit} | until_finished(spell, id)]

      {:sent, @id, :server_spell_finish, <<^id::little-32>>} when id != nil ->
        [:finish]

      {:sent, @id, _, _} ->
        until_finished(spell, id)
    after
      30_000 -> flunk("the cast of #{spell} never finished")
    end
  end
end
