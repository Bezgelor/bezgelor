defmodule BezgelorWorld.Combat.TransferenceTickTest do
  @moduledoc """
  A tick of a Transference (effect type 5: damage that heals its caster, the Stalker's Nano Virus) is told to the client
  as its hit is, with one Transference combat log entry (type 15), in a real zone instance.

  The client builds no damage object for the type (factory 0x140718120), so a tick cannot be announced, and it shows no
  number for a plain damage entry (type 3): a tester saw none for Decimate, sent that way. The Transference entry fires
  its FloaterTransference event, which the FloatText add-on draws. On the retail servers a tick's damage and
  its heal came in the same millisecond, equal once overheal is counted (WildStar Logs, spell 78918), and a heal at full
  health was logged as 0 with all of it as overheal (Nano Virus's hit 60350 and
  the Momentum buff's Life Drain 37552).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_781
  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000

  # "Stalker - Nano Virus - DoT", tiers 1, 5 and 9: one Transference row, 5 s, a tick a second.
  @ticks [70_744, 70_749, 78_918]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)
    # No Multi-Hit, whose extra hit has an entry of its own.
    :ok = Instance.update_entity(zone, player, &Map.put(&1, :properties, %{154 => 0.0}))
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 3.0), level: 50, health: @health)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    view(foe, zone_state(zone).player_info[player].connection)
    flush_sent()
    {:ok, zone: zone, player: player, foe: foe}
  end

  for spell <- @ticks do
    test "each tick of #{spell} is one Transference entry with the health the foe lost and what it healed", ctx do
      # Hurt once the DoT is on, before its first tick: the heal is told by what the Stalker misses at the tick.
      cast_then(ctx, unquote(spell), &put_in(&1.entities[ctx.player].health, 1_000))

      entries = entries_until_over(ctx)
      lost = @health - creature(ctx.zone, ctx.foe).entity.health

      assert lost > 0, "no tick landed"

      assert Enum.uniq(for {type, _} <- entries, type in [3, 12, 15], do: type) == [15],
             "a tick was not sent as a Transference entry alone: #{inspect(entries)}"

      told = for {15, entry} <- entries, do: entry
      assert Enum.sum(Enum.map(told, & &1.damage)) == lost
      assert Enum.all?(told, &(&1.spell4_id == unquote(spell) and &1.target_id == ctx.foe))
      assert Enum.all?(told, &(&1.heals == [{ctx.player, &1.damage, 0}])), inspect(told)

      # The foe has no shield and no absorb, and lives; the client adds the shield damage to the number it shows.
      assert Enum.all?(told, &match?(%{shield: 0, absorption: 0, overkill: 0, glance: 0}, &1)), inspect(told)
    end
  end

  test "at full health a tick's heal is all overheal", ctx do
    # Hurt at the cast and whole before the first tick: what counts is what the Stalker misses at the tick.
    set_player_health(ctx.zone, ctx.player, 1_000)
    cast_then(ctx, hd(@ticks), &put_in(&1.entities[ctx.player].health, &1.entities[ctx.player].max_health))

    told = for {15, entry} <- entries_until_over(ctx), do: entry
    assert told != [], "no tick was told"
    assert Enum.all?(told, &(&1.heals == [{ctx.player, 0, &1.damage}])), inspect(told)
  end

  # Casts `spell` at the foe and changes the zone's state with `fun` as soon as the DoT is on it.
  defp cast_then(ctx, spell, fun) do
    look = fn
      %{zone_creatures: %{creatures: creatures}} -> creatures[ctx.foe][:auras] not in [nil, %{}]
      _ -> false
    end

    catch_state(ctx.zone, look, fn true, state -> {:ok, fun.(state)} end, fn ->
      cast(ctx.zone, ctx.player, {:spell4, spell}, ctx.foe)
    end)
  end

  # The combat log entries until the DoT has left the foe, however long that takes.
  defp entries_until_over(ctx, acc \\ []) do
    over? = creature(ctx.zone, ctx.foe)[:auras] in [nil, %{}]
    acc = acc ++ for({:server_combat_log, bin} <- collect(200, @id), do: entry(bin))
    if over?, do: acc, else: entries_until_over(ctx, acc)
  end

  # ServerCombatLog: the entry type (6 bits); CombatLogTransference as the client unpacks it (0x14009f6b0).
  defp entry(bin) do
    {:ok, type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)
    {type, if(type == 15, do: transference(r))}
  end

  defp transference(r) do
    {:ok, damage, r} = PacketReader.read_uint32(r)
    {:ok, _damage_type, r} = PacketReader.read_bits(r, 3)
    {:ok, shield, r} = PacketReader.read_uint32(r)
    {:ok, absorption, r} = PacketReader.read_uint32(r)
    {:ok, overkill, r} = PacketReader.read_uint32(r)
    {:ok, glance, r} = PacketReader.read_uint32(r)
    {:ok, _vulnerable, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {heals, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, amount, r} = PacketReader.read_uint32(r)
        # (1 is Health)
        {:ok, 1, r} = PacketReader.read_bits(r, 5)
        {:ok, overheal, r} = PacketReader.read_uint32(r)
        {:ok, _absorption, r} = PacketReader.read_uint32(r)
        {{unit, amount, overheal}, r}
      end)

    {:ok, _caster, r} = PacketReader.read_uint32(r)
    {:ok, target, r} = PacketReader.read_uint32(r)
    {:ok, spell4, _r} = PacketReader.read_bits(r, 18)

    %{
      damage: damage,
      shield: shield,
      absorption: absorption,
      overkill: overkill,
      glance: glance,
      heals: heals,
      target_id: target,
      spell4_id: spell4
    }
  end
end
