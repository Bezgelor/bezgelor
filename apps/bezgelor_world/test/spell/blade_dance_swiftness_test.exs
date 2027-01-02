defmodule BezgelorWorld.Spell.BladeDanceSwiftnessTest do
  @moduledoc """
  Blade Dance's Swiftness from Tier 4 up. Its tooltip (text 507897) "grants a Swiftness while channeling"; the row is the
  channel's own (128617 of 54365 to 128721 of 54369: movement speed x1.2 for 2.5 s). Every one of the five pulses put it
  on for another 2.5 s, so the speed went on for about 2.5 s after the channel, while the client drops the icon with the
  channel's ServerSpellFinish.

  On a retail log (WildStar Logs, Slavemaster Drokk) the buff of 54369 was put on once in each of two casts, so the
  pulses do not renew it. Neither is a whole channel (six hits at Tier 8): it went after 2,504 ms, as the foe died with the
  fifth hit, and after 1,999 ms with three hits logged. That it ends with the channel is derived from the tooltip.

  Read here from what the client is sent: the ServerSpellGo entries that make the icon, the ServerSpellFinish and the
  removal that end it, and the movement speed of the property updates.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @psi_points 6
  @move_speed 100
  # {press, channel, its Swiftness row}
  @tiers [{"Tier 4", 54_356, 54_365, 128_617}, {"Tier 8", 54_360, 54_369, 128_721}]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    id = 5_400_000 + System.unique_integer([:positive])
    player = enter_player(zone, id, class: 3, level: 50, position: @pos, health: 1_000_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    view(foe, zone_state(zone).player_info[player].connection)
    Instance.change_vital(zone, player, @psi_points, 3)
    eventually(fn -> zone_state(zone).player_info[player].vitals[@psi_points] == 3 end)
    flush_sent()
    {:ok, zone: zone, id: id, player: player, foe: foe}
  end

  for {name, press, channel, row} <- @tiers do
    test "#{name}: icon and speed last for the channel's five pulses and end together", ctx do
      cast(ctx.zone, ctx.player, {:spell4, unquote(press)}, ctx.foe)
      seen = watch(ctx, unquote(channel), unquote(row), 5_200)

      assert length(seen.icon) == 5, "the icon came with #{length(seen.icon)} of the five pulses"
      assert_together(seen)
      assert seen.off - hd(seen.icon) in 1_900..2_500, "the speed lasted #{seen.off - hd(seen.icon)} ms"
    end

    test "#{name}: a channel stopped after two pulses takes icon and speed with it", ctx do
      cast(ctx.zone, ctx.player, {:spell4, unquote(press)}, ctx.foe)

      channel =
        eventually(fn ->
          Enum.find_value(zone_state(ctx.zone).player_info[ctx.player].caster.pending, fn {id, cast} ->
            if cast.spell4.id == unquote(channel) and Map.get(cast, :went), do: id
          end)
        end)

      Process.send_after(self(), {:stop, channel}, 600)
      seen = watch(ctx, unquote(channel), unquote(row), 4_000)

      assert length(seen.icon) in 1..2
      assert_together(seen)
      assert seen.off - hd(seen.icon) < 1_300, "the speed lasted #{seen.off - hd(seen.icon)} ms"
    end
  end

  test "a second Blade Dance keeps the Swiftness it puts on", ctx do
    cast(ctx.zone, ctx.player, {:spell4, 54_360}, ctx.foe)
    watch(ctx, 54_369, 128_721, 3_200)
    Instance.change_vital(ctx.zone, ctx.player, @psi_points, 3)
    eventually(fn -> zone_state(ctx.zone).player_info[ctx.player].vitals[@psi_points] == 3 end)
    cast(ctx.zone, ctx.player, {:spell4, 54_360}, ctx.foe, 2)
    seen = watch(ctx, 54_369, 128_721, 4_000)
    assert length(seen.icon) == 5
    assert_together(seen)
  end

  defp assert_together(seen) do
    assert seen.on != nil, "the client never got the speed"
    assert seen.speed_on > seen.speed_off
    assert_in_delta seen.speed_on / seen.speed_off, 1.2, 0.001
    assert seen.off != nil, "the client kept the speed"
    assert seen.gone != nil, "the client kept the icon"

    assert abs(seen.off - seen.gone) < 200,
           "the speed ended #{seen.off - seen.gone} ms after the icon (icon at #{seen.gone}, speed at #{seen.off})"
  end

  # What the client was sent in `ms`: `icon` when each Go listed the row, `gone` when the last cast's icon went (its
  # removal or its Finish, whichever came first after the last Go), `on`/`off` the first and last change of the speed.
  defp watch(ctx, channel, row, ms) do
    t0 = now()
    empty = %{casts: [], icon: [], gone: nil, on: nil, off: nil, speed_on: nil, speed_off: nil}
    loop(ctx, channel, row, t0, t0 + ms, empty)
  end

  defp loop(ctx, channel, row, t0, until, seen) do
    id = ctx.id
    again = &loop(ctx, channel, row, t0, until, &1)
    at = now() - t0

    receive do
      {:stop, cast_id} ->
        Instance.stop_cast(ctx.zone, ctx.player, cast_id)
        again.(seen)

      {:sent, ^id, :server_spell_start, bin} ->
        start = SpellPacketDecode.start(bin)
        again.(if start.spell4_id == channel, do: %{seen | casts: [start.server_unique_id | seen.casts]}, else: seen)

      {:sent, ^id, :server_spell_go, bin} ->
        go = SpellPacketDecode.go(bin)
        listed? = Enum.any?(go.targets, fn t -> Enum.any?(t.effects, &(&1.spell4_effect_id == row)) end)
        again.(if listed?, do: %{seen | icon: seen.icon ++ [at], gone: nil}, else: seen)

      {:sent, ^id, op, <<cast_id::little-32, _::binary>>}
      when op in [:server_spell_finish, :server_spell_buff_remove, :server_spell_buff_remove_single] ->
        again.(if cast_id in seen.casts and seen.gone == nil, do: %{seen | gone: at}, else: seen)

      {:sent, ^id, :server_entity_properties_update, bin} ->
        again.(speed(seen, at, ctx.player, bin))

      {:sent, _, _, _} ->
        again.(seen)
    after
      max(until - now(), 0) -> seen
    end
  end

  defp speed(seen, at, player, bin) do
    {:ok, unit, r} = PacketReader.read_uint32(PacketReader.new(bin))
    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {values, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, property, r} = PacketReader.read_bits(r, 8)
        {:ok, _base, r} = PacketReader.read_float32(r)
        {:ok, value, r} = PacketReader.read_float32(r)
        {{property, value}, r}
      end)

    case unit == player and List.keyfind(values, @move_speed, 0) do
      {_, value} when seen.on == nil -> %{seen | on: at, speed_on: value}
      {_, value} when value < seen.speed_on -> %{seen | off: at, speed_off: value}
      {_, _value} -> %{seen | off: nil}
      _ -> seen
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
