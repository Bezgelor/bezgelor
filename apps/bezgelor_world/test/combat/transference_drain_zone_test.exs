defmodule BezgelorWorld.Combat.TransferenceDrainZoneTest do
  @moduledoc """
  What a Transference (effect type 5: damage that heals its caster) restores in a zone: Energy Siphon the caster's
  shield (dataBits01 2), the Stalker's Nano Virus health, and never more in the combat log than the caster gained.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @energy_siphon 82_335
  # Its eighth tier: the Transference row at 300 ms.
  @nano_virus_t8 60_357
  @nano_virus_t8_row 145_750
  @capacity 1_000_000

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, 1, class: 5, level: 50, position: @pos)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  for {state, shield} <- [{"a broken", 0}, {"a worn", 400}] do
    test "Energy Siphon restores #{state} shield and leaves the health", ctx do
      put_shield(ctx, unquote(shield))
      set_player_health(ctx.zone, ctx.player, 5_000)
      # (too far off to strike back)
      cast(ctx.zone, ctx.player, {:spell4, @energy_siphon}, foe(ctx, 15.0))

      eventually(fn -> shield(ctx) > unquote(shield) end)
      assert [%{amount: amount, vital: 3, overheal: 0}] = heals()
      assert shield(ctx) == unquote(shield) + amount
      assert player(ctx.zone, ctx.player).health == 5_000
    end
  end

  # A Stalker's hit is settled as it lands: its line is capped at the health missing then, not at the cast.
  test "a drain that lands later is capped at the health its caster misses by then", ctx do
    %{max_health: max} = player(ctx.zone, ctx.player)
    set_player_health(ctx.zone, ctx.player, 1_000)
    cast(ctx.zone, ctx.player, {:spell4, @nano_virus_t8}, foe(ctx, 3.0))
    assert_receive {:sent, 1, :server_spell_go, _}, 2_000
    refute_received {:sent, 1, :server_combat_log, _}
    set_player_health(ctx.zone, ctx.player, max)

    # (the hit lands 300 ms after the cast)
    # (the foe may have struck back by then, for less than the drain)
    assert [%{vital: 1, overheal: rest}] = heals(700)
    assert rest > 0
  end

  # No row of the client has both a delay and dataBits01 2, so Nano Virus's is given the 2.
  test "a drain to the shield that lands later restores the shield, not health", ctx do
    override(@nano_virus_t8_row, %{dataBits01: 2})
    put_shield(ctx, 0)
    set_player_health(ctx.zone, ctx.player, 5_000)
    cast(ctx.zone, ctx.player, {:spell4, @nano_virus_t8}, foe(ctx, 3.0))

    # (the foe may strike the shield or the health meanwhile, so the line is read, not the values)
    assert [%{amount: amount, vital: 3, overheal: 0}] = heals(700)
    assert amount > 0
    assert shield(ctx) > 0
  end

  defp override(row, fields) do
    table = :bezgelor_data_spell_effect_overrides
    assert :ets.lookup(table, row) == []
    :ets.insert(table, {row, %{fields: fields}})
    on_exit(fn -> :ets.delete(table, row) end)
  end

  defp foe(ctx, distance),
    do: spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), health: 1_000_000)

  defp put_shield(%{zone: {world_id, instance}, player: player}, shield) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[player], fn info ->
        # (ShieldRegenPct 0: it does not recharge meanwhile; BaseMultiHitChance 0: no second heal, in an entry of its own)
        Map.merge(info, %{
          shield: shield,
          properties: Map.merge(info.properties, %{41 => @capacity / 1, 176 => 0.0, 154 => 0.0})
        })
      end)
    end)
  end

  defp shield(ctx), do: zone_state(ctx.zone).player_info[ctx.player].shield

  # The heals of the Transference entries (type 15) sent so far, each once.
  defp heals(ms \\ 100) do
    for {:server_combat_log, bin} <- collect(ms, 1),
        {:ok, 15, r} <- [PacketReader.read_bits(PacketReader.new(bin), 6)] do
      r =
        Enum.reduce([32, 3, 32, 32, 32, 32, 1], r, fn bits, r ->
          elem(PacketReader.read_bits(r, bits), 2)
        end)

      {:ok, 1, r} = PacketReader.read_uint32(r)

      {heal, _r} =
        Enum.map_reduce([unit: 32, amount: 32, vital: 5, overheal: 32], r, fn {name, bits}, r ->
          {:ok, value, r} = PacketReader.read_bits(r, bits)
          {{name, value}, r}
        end)

      Map.new(heal)
    end
  end
end
