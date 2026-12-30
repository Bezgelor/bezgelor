defmodule BezgelorWorld.Combat.FusionProbeZoneTest do
  @moduledoc """
  GitHub #2911 (F26), in a real zone instance: the Medic's Fusion Probe flies off, heals on its way, and detonates
  once, after 4 s or at the second press. The rows and the timing are in `BezgelorWorld.Spell.FusionProbeTest`.

  A press is the second one under the marker 88570, which the server casts on the Medic here.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag :capture_log

  @ability 88_568
  @launch 87_959
  @detonation 87_960
  @marker 88_570
  @probe 75_688
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    id = 5_000_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, id: id, medic: medic}
  end

  defp probes(zone) do
    for {guid, %{spawn_def: %{creature_id: @probe}} = unit} <-
          zone_state(zone).zone_creatures.creatures,
        do: {guid, unit}
  end

  defp launch(ctx) do
    cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 1)
    [{guid, _}] = eventually(fn -> flying(ctx.zone) end, 3_000, "no probe set off")
    guid
  end

  defp flying(zone) do
    case probes(zone) do
      [{_, %{move: %{}}}] = one -> one
      _ -> nil
    end
  end

  defp hurt(zone, guid), do: :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1_000})

  defp started(packets, spell4_id) do
    for {:server_spell_start, bin} <- packets,
        start = Decode.start(bin),
        start.spell4_id == spell4_id,
        do: start
  end

  defp finished(packets, cast_id),
    do: for({:server_spell_finish, <<^cast_id::little-32, _::binary>>} <- packets, do: cast_id)

  # The spells of the Medic's casts that are not over, named by their ServerSpellStart, without the marker's own
  # casts, which last by themselves.
  defp under_way(ctx, packets) do
    caster = zone_state(ctx.zone).player_info[ctx.medic].caster

    spells =
      for {:server_spell_start, bin} <- packets,
          start = Decode.start(bin),
          into: %{},
          do: {start.server_unique_id, start.spell4_id}

    for id <- Map.keys(caster.pending) ++ Map.keys(caster.finishing),
        spell4_id = Map.get(spells, id, id),
        spell4_id != @marker,
        do: spell4_id
  end

  test "it flies 30 m ahead, detonates there once, heals who stands there, and is gone", ctx do
    {to_x, _, to_z} = to = ahead(@pos, 0.0, 30.0)

    friend =
      enter_player(ctx.zone, ctx.id + 1,
        class: 4,
        level: 50,
        position: to,
        health: 1_000_000,
        report: false
      )

    launch(ctx)
    hurt(ctx.zone, friend)

    [{_, unit}] = probes(ctx.zone)
    {x, _, z} = unit.move.to
    assert_in_delta x, to_x, 0.01
    assert_in_delta z, to_z, 0.01
    assert unit.move.arrives_at - unit.move.started_at == 4_000
    {_, _, z} = CreatureCombat.current_position(unit, unit.move.started_at + 2_000)
    assert_in_delta z, 985.0, 0.01

    packets = collect(5_500, ctx.id)
    assert [blast] = started(packets, @detonation)
    assert player(ctx.zone, friend).health > 1_000
    assert probes(ctx.zone) == []
    assert under_way(ctx, packets) == []
    {_, _, z} = blast.field_position
    assert_in_delta z, to_z, 0.01
  end

  test "the second press detonates it where it is, and nothing follows", ctx do
    guid = launch(ctx)

    Instance.cast_spell(ctx.zone, ctx.medic, %{
      spell4_id: @marker,
      target_id: ctx.medic,
      user_initiated: false
    })

    eventually(fn ->
      Enum.any?(
        Map.values(zone_state(ctx.zone).player_info[ctx.medic][:auras] || %{}),
        &(&1.spell4_id == @marker)
      )
    end)

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(ctx.zone, 0), 1)), fn state ->
      update_in(
        state.player_info[ctx.medic].caster,
        &%{&1 | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
      )
    end)

    cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 2)
    eventually(fn -> probes(ctx.zone) == [] end, 1_500, "the second press left the probe")

    # Past the end the flight would have had.
    packets = collect(4_800, ctx.id)
    assert [_one] = launches = started(packets, @launch)
    assert [blast] = started(packets, @detonation)
    assert blast.primary_target_id == guid
    {_, _, z} = blast.field_position
    assert z > 971.0 and z < 1_000.0
    assert finished(packets, hd(launches).server_unique_id) != []
    assert under_way(ctx, packets) == []
  end

  test "the Medic's death takes the probe with it, with no detonation", ctx do
    {world_id, _} = ctx.zone
    foe = spawn_creature(world_id, ahead(@pos, 0.0, -40.0), level: 50, health: 50_000_000)
    launch(ctx)
    blow = {:damage, ctx.medic, 2_000_000, %{spell4_id: 0, root_spell4_id: 0}}

    send(
      GenServer.whereis(Instance.via_tuple(world_id, 1)),
      {:creature_spell_impact, foe, ctx.medic, [blow], nil}
    )

    eventually(fn -> player(ctx.zone, ctx.medic).health == 0 end, 2_000, "the Medic did not die")
    eventually(fn -> probes(ctx.zone) == [] end, 1_000, "the probe outlived its Medic")
    assert started(collect(4_500, ctx.id), @detonation) == []
  end

  test "a Medic who leaves the zone leaves no probe behind", ctx do
    launch(ctx)
    Instance.leave(ctx.zone, ctx.medic)
    eventually(fn -> probes(ctx.zone) == [] end, 6_000, "the probe stayed")
  end
end
