defmodule BezgelorWorld.Combat.PyrokineticFlamePartyTest do
  @moduledoc """
  Pyrokinetic Flame's Tier 4 in a real zone instance: "Party members who deal damage to the foe under Pyrokinetic Flame
  gain an Empower" (text 523922). The proc 80480 on the foe answered whoever hit it, a stranger too. Its spell 80479
  names the caster's group (`Spell.AoeTargets.group_only?/1`), so the proc asks who hit (`Spell.Procs` `:owner_group?`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.{AoeTargets, Procs}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @flame_t4 61_122
  @proc_spell 80_480
  @proc_row 213_190
  @empower 80_479
  @bruiserbot 27_082
  # The Empower's 1 s marker: prerequisite 39936 of the proc asks for its absence.
  @marker_row 221_102
  @empower_ms 4_000
  @buff_gone [:server_spell_buff_remove, :server_spell_buff_remove_single]

  @esper_id 47_541
  @mate_id 47_542
  @stranger_id 47_543
  @other_esper_id 47_544

  setup do
    {zone, world_id} = start_zone()

    [esper, mate, stranger, other_esper] =
      for {id, class, metres} <- [
            {@esper_id, 3, 0.0},
            {@mate_id, 2, 1.0},
            {@stranger_id, 2, 2.0},
            {@other_esper_id, 3, 3.0}
          ] do
        at = if metres == 0.0, do: @pos, else: ahead(@pos, 0.0, -metres)
        enter_player(zone, id, class: class, level: 50, position: at, health: 1_000_000)
      end

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 6.0), health: 50_000_000, level: 50)
    still = %{auto_attack: false, script_flags: %{stationary: true}}
    :ok = Instance.update_creature(zone, foe, &Map.merge(&1, still))

    {:ok,
     zone: zone, foe: foe, esper: esper, mate: mate, stranger: stranger, other_esper: other_esper}
  end

  test "the rows: the proc casts the Empower at who hit its holder, and the Empower is for the group" do
    assert %{dataBits00: 16, dataBits01: @empower, dataBits03: 12} =
             Enum.find(Store.get_spell4_effects(@proc_spell), &(&1.id == @proc_row))

    assert AoeTargets.group_only?(@empower)
    # Critical Priority's, held to the party by the same means; not the Flame itself.
    assert AoeTargets.group_only?(79_900)
    refute AoeTargets.group_only?(@proc_spell)
    refute AoeTargets.group_only?(0)
  end

  test "the caster and a party member who hit the foe get the Empower, a stranger does not",
       ctx do
    group([@esper_id, @mate_id])
    flame(ctx, ctx.esper)

    hit(ctx, ctx.stranger)
    assert fired(ctx, ctx.esper) == 0
    hit(ctx, ctx.mate)
    assert eventually(fn -> empowered?(ctx, ctx.mate) end)
    hit(ctx, ctx.esper)
    assert eventually(fn -> empowered?(ctx, ctx.esper) end)
    hit(ctx, ctx.stranger)

    Process.sleep(300)
    refute empowered?(ctx, ctx.stranger)
  end

  test "an Esper in no group still gets it, and nobody else", ctx do
    flame(ctx, ctx.esper)
    hit(ctx, ctx.mate)
    hit(ctx, ctx.esper)
    assert eventually(fn -> empowered?(ctx, ctx.esper) end)
    Process.sleep(300)
    refute empowered?(ctx, ctx.mate)
  end

  # A pet's damage is its owner's on this server, so the owner is who hit.
  test "a party member's pet's hit gives its owner the Empower, a stranger's pet's hit nobody",
       ctx do
    group([@esper_id, @mate_id])
    ours = summon(ctx.zone, ctx.mate)
    theirs = summon(ctx.zone, ctx.stranger)
    flame(ctx, ctx.esper)

    hit(ctx, theirs)
    assert fired(ctx, ctx.esper) == 0
    hit(ctx, ours)
    assert eventually(fn -> empowered?(ctx, ctx.mate) end)
    Process.sleep(300)
    refute empowered?(ctx, ctx.stranger)
  end

  test "in a match the team decides", ctx do
    group([@esper_id, @stranger_id])

    :sys.replace_state(zone_pid(ctx.zone), fn state ->
      Enum.reduce([{ctx.esper, 0}, {ctx.mate, 0}, {ctx.stranger, 1}], state, fn {guid, team},
                                                                                state ->
        put_in(state.player_info[guid][:pvp_team], team)
      end)
    end)

    flame(ctx, ctx.esper)
    hit(ctx, ctx.stranger)
    assert fired(ctx, ctx.esper) == 0
    hit(ctx, ctx.mate)
    assert eventually(fn -> empowered?(ctx, ctx.mate) end)
  end

  test "the proc's condition names the Empower's 1 s marker" do
    assert %{dataBits06: 39_936} =
             Enum.find(Store.get_spell4_effects(@proc_spell), &(&1.id == @proc_row))

    assert {:ok,
            %{prerequisiteTypeId0: 102, prerequisiteComparisonId0: 2, objectId0: @marker_row}} =
             Store.get_prerequisite(39_936)

    assert %{durationTime: 1_000} =
             Enum.find(Store.get_spell4_effects(@empower), &(&1.id == @marker_row))
  end

  test "hits renew the Empower once its marker is over; it does not stack and lasts its full time after them",
       ctx do
    group([@esper_id, @mate_id])
    flame(ctx, ctx.esper)
    flush_sent()

    # 3 s of hits, one every 200 ms, the stranger's among them. {when it was put on, its cast, its end}
    seen =
      for _ <- 1..15 do
        hit(ctx, ctx.stranger)
        hit(ctx, ctx.mate)
        Process.sleep(200)
        refute empowered?(ctx, ctx.stranger)
        rows = empower_rows(ctx, ctx.mate)
        # One application: its two rows, one cast, one stack.
        assert Enum.sort(Enum.map(rows, & &1.effect_id)) == [213_175, 213_176]

        assert [{cast, 1}] = Enum.uniq(for(a <- rows, do: {a.cast_id, a.stacks}))

        # Each row lasts the full time from its own start. The zone reads the clock for each, so the two of one cast may
        # be a few milliseconds apart: the cast says that they are one application.
        assert Enum.all?(rows, &(&1.expires_at - &1.applied_at == @empower_ms))

        {rows |> Enum.map(& &1.applied_at) |> Enum.min(), cast,
         rows |> Enum.map(& &1.expires_at) |> Enum.max()}
      end

    puts = Enum.uniq(seen)

    gaps =
      puts
      |> Enum.map(&elem(&1, 0))
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> b - a end)

    assert length(puts) >= 3,
           "put on #{length(puts)} time(s) in 3 s of hits, gaps #{inspect(gaps)}"

    assert Enum.all?(gaps, &(&1 >= 1_000)), "renewed under its marker: #{inspect(gaps)}"
    assert hd(gaps) < 2_000

    # No more hits: it stays for the rest of its 4 s, then goes.
    {_, last_cast, ends} = List.last(puts)
    Process.sleep(max(ends - 400 - System.monotonic_time(:millisecond), 0))
    assert empowered?(ctx, ctx.mate), "it ended before its time"
    eventually(fn -> not empowered?(ctx, ctx.mate) end, 2_000)

    # What the mate's client is told: each cast's start and its effects with their 4 s, and each earlier cast's buff
    # taken off as the next comes; the last one goes when its time is out.
    packets = collect(300, @mate_id)
    casts = for {_, cast, _} <- puts, do: cast
    assert List.last(casts) == last_cast

    starts =
      for {:server_spell_start, data} <- packets,
          %{spell4_id: @empower} = s <- [Decode.start(data)],
          do: s

    assert Enum.map(starts, & &1.server_unique_id) == casts
    assert Enum.all?(starts, &(&1.primary_target_id == ctx.mate))

    for cast <- casts do
      assert [go] =
               for(
                 {:server_spell_go, d} <- packets,
                 %{server_unique_id: ^cast} = g <- [Decode.go(d)],
                 do: g
               )

      assert go.target_ids == [ctx.mate]
    end

    told =
      for {op, <<id::little-32, _::binary>>} <- packets,
          id in casts,
          op in @buff_gone,
          do: {op, id}

    {replaced, [last]} = Enum.split(casts, -1)

    assert told ==
             for(id <- replaced, do: {:server_spell_buff_remove, id}) ++
               [{:server_spell_buff_remove_single, last}]
  end

  test "the Flames of two Espers who are strangers each answer their own", ctx do
    flame(ctx, ctx.esper)
    flame(ctx, ctx.other_esper)

    hit(ctx, ctx.esper)
    assert eventually(fn -> empowered?(ctx, ctx.esper) end)
    hit(ctx, ctx.other_esper)
    assert eventually(fn -> empowered?(ctx, ctx.other_esper) end)
  end

  test "a proc on damage taken whose spell is for no group asks nobody" do
    listener = fn spell4_id ->
      aura = %{
        effect_unique_id: 1,
        effect_id: 1,
        spell4_id: 1,
        caster_guid: 7,
        expires_at: nil,
        proc: %{
          trigger: 16,
          spell4_id: spell4_id,
          chance: 1.0,
          target: 12,
          filter: nil
        }
      }

      {_, _, casts} =
        Procs.fire(%{1 => aura}, :took_damage, 5, 9, 0, owner_group?: fn 7 -> false end)

      for {_, %{spell4_id: id, target_id: target}} <- casts, do: {id, target}
    end

    assert listener.(@proc_spell) == [{@proc_spell, 9}]
    assert listener.(@empower) == []
  end

  # Tier 4 at the foe, until its proc lies on it.
  defp flame(ctx, esper) do
    for vital <- 0..30, do: Instance.change_vital(ctx.zone, esper, vital, 1_000)

    :ok =
      Instance.cast_spell(ctx.zone, esper, %{
        spell4_id: @flame_t4,
        target_id: ctx.foe,
        client_cast_id: 1,
        ground_position: ahead(@pos, 0.0, 6.0)
      })

    eventually(fn -> proc_of(ctx, esper) end)
    # The Flame's own ticks are its Esper's hits: only the hits of the test may set the proc off.
    :ok =
      Instance.update_creature(ctx.zone, ctx.foe, fn creature ->
        Map.update!(creature, :auras, fn auras ->
          Map.reject(auras, fn {_, aura} -> is_map(aura[:periodic]) end)
        end)
      end)
  end

  # One settled hit of `attacker` on the foe.
  defp hit(ctx, attacker) do
    before = creature(ctx.zone, ctx.foe).entity.health
    landed = {:damage, ctx.foe, 100, %{spell4_id: 29_874, root_spell4_id: 0}}

    impact =
      if attacker in [ctx.esper, ctx.mate, ctx.stranger, ctx.other_esper],
        do: :spell_impact,
        else: :creature_spell_impact

    send(zone_pid(ctx.zone), {impact, attacker, ctx.foe, [landed], nil})
    zone_state(ctx.zone)

    assert creature(ctx.zone, ctx.foe).entity.health < before
  end

  defp proc_of(ctx, esper) do
    ctx.zone
    |> creature(ctx.foe)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1.effect_id == @proc_row and &1.caster_guid == esper))
  end

  # The Empower's rows on a player, without its marker.
  defp empower_rows(ctx, player) do
    for {_, %{spell4_id: @empower, effect_id: id} = aura} <-
          zone_state(ctx.zone).player_info[player].auras,
        id != @marker_row,
        do: aura
  end

  defp fired(ctx, esper), do: proc_of(ctx, esper).proc.fired

  defp empowered?(ctx, player), do: holds?(zone_state(ctx.zone).player_info[player])

  defp holds?(unit),
    do: Enum.any?(Map.values(Map.get(unit, :auras) || %{}), &(&1.spell4_id == @empower))

  defp summon(zone, owner) do
    cast(zone, owner, @bruiserbot, owner)

    eventually(fn ->
      case Map.keys(zone_state(zone).player_info[owner][:pets] || %{}) do
        [bot] -> bot
        _ -> nil
      end
    end)
  end

  defp group([leader | others] = ids) do
    Groups.sync()
    {:ok, group} = Groups.form_group(ids, leader)

    on_exit(fn ->
      for id <- others ++ [leader], do: Groups.leave_group(id, group)
      Groups.sync()
    end)
  end

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))
end
