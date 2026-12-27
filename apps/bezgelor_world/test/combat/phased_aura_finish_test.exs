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
