defmodule BezgelorWorld.Combat.CreatureStackCountOrderTest do
  @moduledoc """
  A buff's stack count (ServerSpellBuffsUpdate) reaches a client after the ServerSpellGo that lists the buff's cast on
  the unit. The client looks the count up by the cast and the unit (WildStar64.exe 0x1405a5980) and does nothing for a
  cast it was not told of: the Repairbot's Tier 4 buff (55852, up to 2 stacks) showed 1 on the bot at Tier 8. The
  counts of a player's casts and of the casts of creatures and pets are checked by the packets themselves.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @viewer 1
  @repairbot 26_998
  # "Engineer - Repair Bot - Tier 4": on its caster, until removed, stack group 1220 (cap 2).
  @bot_buff 55_852
  # "Torine Sister - Claws - Sundering Surge - Sundered Armor - Debuff": one property row on the primary target, cap 5.
  @debuff 42_987
  # "Power-Infused Skeledroid - Inferno Debuff Proxy": a Damage row and three property rows, cap 10.
  @damage_and_debuff 48_552

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, @viewer, class: 2, position: @pos, level: 50, health: 1_000_000)
    %{zone: zone, world_id: world_id, player: player}
  end

  test "the client's rows: the spells stack" do
    assert %{cap: 2} = Auras.rule(@bot_buff)
    assert %{cap: 5} = Auras.rule(@debuff)
    assert %{cap: 10} = Auras.rule(@damage_and_debuff)

    assert [8, 11, 11, 11] =
             @damage_and_debuff |> Store.get_spell4_effects() |> Enum.map(& &1.effectType)
  end

  test "a creature's buff on itself is listed before its count", ctx do
    creature = creature(ctx)
    for _ <- 1..2, do: creature_cast(ctx, creature, @bot_buff, creature)

    packets = packets_until_count(creature, 2)
    assert [2] = counts_after_listing(packets, creature)
  end

  for spell4_id <- [@debuff, @damage_and_debuff] do
    test "a creature's debuff #{spell4_id} on a player is listed before each of its counts",
         ctx do
      creature = creature(ctx)

      # (a hit may be deflected, and puts nothing on)
      eventually(fn ->
        creature_cast(ctx, creature, unquote(spell4_id), ctx.player)
        stacks(ctx.zone, ctx.player, unquote(spell4_id)) >= 3
      end)

      packets = packets_until_count(ctx.player, 3)
      counts = counts_after_listing(packets, ctx.player)
      assert counts == [2, 3]
    end
  end

  test "a creature's debuff on another creature is listed before its count", ctx do
    creature = creature(ctx)
    other = creature(ctx, 12.0, 166)
    for _ <- 1..2, do: creature_cast(ctx, creature, @debuff, other)

    packets = packets_until_count(other, 2)
    assert [2] = counts_after_listing(packets, other)
  end

  test "the Repairbot's own buff at Tier 8 is listed before its count of 2", ctx do
    {world, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[ctx.player].spec, fn spec ->
        %{spec | sets: Map.update!(spec.sets, spec.active, &%{&1 | tiers: %{@repairbot => 9}})}
      end)
    end)

    cast(ctx.zone, ctx.player, @repairbot, ctx.player)

    bot =
      eventually(fn ->
        List.first(Map.keys(zone_state(ctx.zone).player_info[ctx.player][:pets] || %{}))
      end)

    view(bot, zone_state(ctx.zone).player_info[ctx.player].connection)
    # It has the buff from its summon; the bot casts it on itself again.
    eventually(fn -> stacks(ctx.zone, bot, @bot_buff) == 1 end)
    creature_cast(ctx, bot, @bot_buff, bot)

    packets = packets_until_count(bot, 2)
    assert [2] = counts_after_listing(packets, bot)
    assert stacks(ctx.zone, bot, @bot_buff) == 2
  end

  test "a player's debuff on a creature is listed before its count", ctx do
    creature = creature(ctx)

    cast(ctx.zone, ctx.player, {:spell4, @debuff}, creature)

    # (a press within the global cooldown is refused)
    eventually(fn ->
      cast(ctx.zone, ctx.player, {:spell4, @debuff}, creature, 2)
      stacks(ctx.zone, creature, @debuff) >= 2
    end)

    packets = packets_until_count(creature, 2)
    assert [2] = counts_after_listing(packets, creature)
  end

  defp creature(ctx, distance \\ 4.0, faction \\ 171) do
    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance),
        level: 50,
        health: 1_000_000,
        faction: faction
      )

    view(guid, zone_state(ctx.zone).player_info[ctx.player].connection)
    guid
  end

  # The zone's own message for a creature's cast.
  defp creature_cast(%{zone: {world, instance}}, caster, spell4_id, target),
    do:
      send(
        GenServer.whereis(Instance.via_tuple(world, instance)),
        {:creature_delayed_cast, caster,
         %{spell4_id: spell4_id, target_id: target, user_initiated: false}}
      )

  defp stacks(zone, guid, spell4_id) do
    state = zone_state(zone)
    holder = state.player_info[guid] || state.zone_creatures.creatures[guid]
    holder |> Map.get(:auras, %{}) |> Auras.stack_counts() |> Map.get(spell4_id, 0)
  end

  # What the player's client is sent, in order, up to the first count of `count` on `unit`.
  defp packets_until_count(unit, count, seen \\ []) do
    receive do
      {:sent, @viewer, opcode, data} ->
        seen = [{opcode, data} | seen]

        if opcode == :server_spell_buffs_update and
             Enum.any?(buffs(data), &(&1.unit == unit and &1.count == count)),
           do: Enum.reverse(seen),
           else: packets_until_count(unit, count, seen)
    after
      10_000 -> flunk("no stack count of #{count} on #{unit}")
    end
  end

  # The counts sent for `unit`; each must name a cast that a ServerSpellGo has listed on it by then.
  defp counts_after_listing(packets, unit) do
    {counts, _listed} =
      Enum.reduce(packets, {[], MapSet.new()}, fn
        {:server_spell_go, data}, {counts, listed} ->
          go = SpellPacketDecode.go(data)

          if unit in go.target_ids,
            do: {counts, MapSet.put(listed, go.server_unique_id)},
            else: {counts, listed}

        {:server_spell_buffs_update, data}, {counts, listed} ->
          own = for buff <- buffs(data), buff.unit == unit, do: buff

          for buff <- own,
              do:
                assert(
                  buff.cast in listed,
                  "the count #{buff.count} of cast #{buff.cast} on #{unit} came before the ServerSpellGo that lists it"
                )

          {counts ++ Enum.map(own, & &1.count), listed}

        _packet, acc ->
          acc
      end)

    counts
  end

  # ServerSpellBuffsUpdate: a count, then per buff the cast, the unit and its stacks, uint32 each.
  defp buffs(data) do
    {:ok, n, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()

    {buffs, _reader} =
      Enum.map_reduce(List.duplicate(nil, n), reader, fn _, r ->
        {:ok, cast, r} = PacketReader.read_uint32(r)
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, count, r} = PacketReader.read_uint32(r)
        {%{cast: cast, unit: unit, count: count}, r}
      end)

    buffs
  end
end
