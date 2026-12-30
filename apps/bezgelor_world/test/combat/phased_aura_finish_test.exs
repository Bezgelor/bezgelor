defmodule BezgelorWorld.Combat.PhasedAuraFinishTest do
  @moduledoc """
  A multiphase cast whose phases put on an aura gets its ServerSpellFinish once the aura is gone, in a real zone
  instance. The Finish ends the client's cast and drops the buffs its ServerSpellGos listed (0x1407177b0), so with the
  Finish at the last execution Stagger's stun lost its debuff on the client after 0.6 s of its 2.5.

  Evidence: on WildStar Logs Stagger's debuff was removed with its stun, about 2.5 s after it was applied, and at once
  where the stun did not land; a creature's Concussion Blitz (41753: phases of 2 s, a stun of 5) kept its for 5.0 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_801
  @pos {1000.0, 10.0, 1000.0}

  # Stagger's press, and the Multiphase spell it casts: the stun (2.5 s) is in the first of its four phases.
  @stagger_base 23_173
  @stagger 38_780
  # Its row is in the last phase (4 s).
  @nano_spike 88_219

  setup tags do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)

    foe =
      spawn_creature(world_id, ahead(@pos, 0.0, 3.0),
        level: 50,
        health: 50_000_000,
        interrupt_armor: tags[:armor] || 0
      )

    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    view(foe, zone_state(zone).player_info[player].connection)
    Instance.change_vital(zone, player, 8, 100)
    flush_sent()
    {:ok, zone: zone, player: player, foe: foe}
  end

  for {name, spell} <- [{"Stagger", @stagger}, {"Nano Spike", @nano_spike}] do
    test "#{name}: the cast ends on the client after its aura has", ctx do
      cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, ctx.foe)
      told = until_finished(unquote(spell))

      assert Enum.any?(told, &match?({:go, unquote(spell), _}, &1))

      assert [{:removed, foe}, :finish] = Enum.reject(told, &match?({:go, _, _}, &1)),
             inspect(told)

      assert foe == ctx.foe
      eventually(fn -> open(ctx) == [] end)
    end
  end

  # Control: no aura, nothing to wait for.
  @tag armor: 5
  test "Stagger on interrupt armor: no stun, and the cast ends after its last phase", ctx do
    cast(ctx.zone, ctx.player, {:spell4, @stagger}, ctx.foe)
    told = until_finished(@stagger)
    assert List.last(told) == :finish
    refute Enum.any?(told, &match?({:removed, _}, &1)), inspect(told)
    assert Enum.count(told, &match?({:go, _, _}, &1)) == 4, inspect(told)
    eventually(fn -> open(ctx) == [] end)
  end

  # Only the packet waits: the press, which waits for the casts it proxied, no longer counts that one once it has run.
  test "the cast that proxied Stagger's does not wait for the stun", ctx do
    cast(ctx.zone, ctx.player, @stagger_base, ctx.foe)
    child = started(@stagger)

    # (one look at the zone holds both, and the stun lasts 1.9 s longer than the phases)
    {press, others} =
      eventually(
        fn ->
          %{pending: pending, finishing: finishing} = caster(ctx)

          if is_map_key(finishing, child) and not is_map_key(pending, child) do
            [press] = for {_id, %{children: n} = entry} <- finishing, n > 0, do: entry
            {press, for({id, %{parent: parent}} <- finishing, id != child, parent != nil, do: parent)}
          end
        end,
        30_000,
        "Stagger's cast never waited for its stun"
      )

    assert press.children == length(others), "the press still waits for Stagger's cast: #{inspect(press)}"
    eventually(fn -> open(ctx) == [] end, 30_000, "a cast stayed open")
  end

  # A creature turns to its telegraph and holds that facing until 250 ms after its cast is over; while it does it neither
  # swings nor chases. {name, spell}: Stormtalon's Lair's Shockwave and Skullcano's Collapse, with a stun of 2 and 3 s.
  for {name, spell} <- [{"Shockwave", 39_993}, {"Lava Tube Collapse", 63_698}] do
    @tag foe_casts: spell
    test "#{name}: the creature's facing goes when its cast is over, not when the stun is", ctx do
      now = fn -> System.monotonic_time(:millisecond) end

      {id, {left, kept}} =
        when_over(ctx, fn state ->
          c = state.zone_creatures.creatures[ctx.foe]
          kept = now.() + 600_000
          # (from here on: a facing of its next cast, which the late Finish of this one must leave alone)
          c1 = Map.merge(c, %{auto_attack: false, attack_override: nil, facing_held: 0.0, facing_release_at: kept})
          {{c.facing_release_at - now.(), kept}, put_in(state.zone_creatures.creatures[ctx.foe], c1)}
        end)

      assert left <= 250, "it holds its facing for another #{left} ms"

      assert_receive {:sent, @id, :server_spell_finish, <<^id::little-32>>}, 30_000
      assert creature(ctx.zone, ctx.foe).facing_release_at == kept, "the late Finish let go of another cast's facing"
    end
  end

  # As a single cast's (`Zone.SpellFinish.leave/3`, GitHub #3709): its Finish would drop the player's stun early.
  @tag foe_casts: 63_698
  test "a creature due to leave waits for the stun its cast left on a player, then goes", ctx do
    {id, left} =
      when_over(ctx, fn state ->
        incarnation = Map.get(state.zone_creatures.creatures[ctx.foe], :incarnation, 0)
        # (no further cast that would hold it as well)
        state = update_in(state.zone_creatures.creatures[ctx.foe], &Map.merge(&1, %{auto_attack: false, attack_override: nil}))
        {:noreply, state} = Instance.handle_info({:despawn_unit, ctx.foe, incarnation}, state)
        {state.zone_creatures.creatures[ctx.foe], state}
      end)

    assert left != nil and left.ai.state != :dead, "it went while the player was stunned"
    assert_receive {:sent, @id, :server_spell_finish, <<^id::little-32>>}, 30_000
    held = zone_state(ctx.zone).player_info[ctx.player].auras |> Map.values() |> Enum.filter(&(&1.cast_key == {ctx.foe, id}))
    assert held == [], "the cast ended on the client before the stun"

    gone? = fn ->
      foe = zone_state(ctx.zone).zone_creatures.creatures[ctx.foe]
      foe == nil or foe.ai.state == :dead
    end

    eventually(gone?, 2_000, "it stayed after its cast had ended")
  end

  # Runs `fun.(state)` in the zone as soon as a cast of the foe is over with its Finish still to come: its id and the reply.
  defp when_over(ctx, fun) do
    look = fn
      %{creature_casters: %{} = casters} ->
        with %{finishing: finishing} <- casters[ctx.foe],
             {id, _} <- Enum.find(finishing, &match?({_id, %{outlived: true, impact_results: 0}}, &1)),
             do: id,
             else: (_ -> nil)

      _ ->
        nil
    end

    catch_state(ctx.zone, look, fn _id, state -> fun.(state) end, fn ->
      :ok = Instance.update_creature(ctx.zone, ctx.foe, &Map.merge(&1, %{auto_attack: true, attack_override: ctx.foe_casts}))
      Instance.creature_enter_combat(ctx.zone, ctx.foe, ctx.player)
    end)
  end

  defp started(spell) do
    receive do
      {:sent, @id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        if start.spell4_id == spell, do: start.server_unique_id, else: started(spell)
    after
      30_000 -> flunk("the cast of #{spell} never started")
    end
  end

  defp caster(ctx), do: zone_state(ctx.zone).player_info[ctx.player].caster

  defp open(ctx) do
    %{pending: pending, finishing: finishing} =
      zone_state(ctx.zone).player_info[ctx.player].caster

    Map.keys(pending) ++ Map.keys(finishing)
  end

  # What the client was told of the cast of `spell`, up to its Finish: its Gos, and the ends of its buffs.
  defp until_finished(spell, id \\ nil) do
    receive do
      {:sent, @id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        until_finished(spell, if(start.spell4_id == spell, do: start.server_unique_id, else: id))

      {:sent, @id, :server_spell_go, <<^id::little-32, _::binary>> = bin} when id != nil ->
        [{:go, spell, SpellPacketDecode.go(bin)} | until_finished(spell, id)]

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
