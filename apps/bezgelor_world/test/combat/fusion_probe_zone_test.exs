defmodule BezgelorWorld.Combat.FusionProbeZoneTest do
  @moduledoc """
  GitHub #2911 (F26), in a real zone instance: the Medic's Fusion Probe flies off, heals on its way, and detonates
  once, after 4 s or at the second press. The rows and the timing are in `BezgelorWorld.Spell.FusionProbeTest`.

  A press is the second one under the marker 88570, which the server casts on the Medic here.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.DefensiveEffectsCase
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @moduletag :capture_log

  @ability 88_568
  @launch 87_959
  @detonation 87_960
  @marker 88_570
  @free_press 231_994
  @probe 75_688
  @actuators 6
  @focus 15
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, _world_id} = start_zone()
    id = 5_000_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    {:ok, zone: zone, id: id, medic: medic}
  end

  # The Medic's Actuators and Focus, which do not come back by themselves, with no cooldown running. Actuators
  # refill out of combat, up to the property 10: without it they do not.
  defp resources(ctx, actuators, focus) do
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(elem(ctx.zone, 0), 1)), fn state ->
      update_in(state.player_info[ctx.medic], fn info ->
        %{
          info
          | vitals: Map.merge(info.vitals, %{@actuators => actuators, @focus => focus}),
            properties: Map.merge(info.properties, %{10 => 0.0, 107 => 0.0, 108 => 0.0}),
            caster: %{info.caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
        }
      end)
    end)
  end

  defp vitals(ctx), do: zone_state(ctx.zone).player_info[ctx.medic].vitals

  defp marked?(ctx) do
    auras = zone_state(ctx.zone).player_info[ctx.medic][:auras] || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == @marker))
  end

  # The launch of a probe: the packets up to the marker's own, and the marker's cast.
  defp launch_marked(ctx) do
    launch(ctx)
    eventually(fn -> marked?(ctx) end, 2_000, "the launch put no marker on the Medic")
    packets = collect(200, ctx.id)
    assert [%{server_unique_id: marker}] = started(packets, @marker)
    {packets, marker}
  end

  # The ends of cast `id` on the Medic that their client is sent: the buff's removal, or its running out.
  defp ends(ctx, packets, id) do
    medic = ctx.medic

    Enum.count(packets, fn
      {:server_spell_buff_remove, <<^id::little-32, _count::little-32, units::binary>>} ->
        medic in for(<<unit::little-32 <- units>>, do: unit)

      {:server_spell_buff_remove_single, bin} ->
        bin == <<id::little-32, medic::little-32>>

      _ ->
        false
    end)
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

  # Row 231994 of the marker (Spell4Modification 536 and 537) takes the 1 Actuator and 40 Focus that the ability asks for
  # down to 0. The costs are the launch's (87959), so the press that detonates spends nothing either.
  test "the press that detonates asks for no Actuator and no Focus, and the next launch asks for both",
       ctx do
    resources(ctx, 1, 40)
    guid = launch(ctx)
    eventually(fn -> marked?(ctx) end, 2_000, "the launch put no marker on the Medic")
    assert vitals(ctx)[@actuators] < 1 and vitals(ctx)[@focus] < 40

    resources(ctx, 0, 0)
    cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 2)

    eventually(
      fn -> not is_map_key(Map.new(probes(ctx.zone)), guid) end,
      1_500,
      "the second press was refused"
    )

    eventually(fn -> not marked?(ctx) end, 1_000, "the detonation left the marker")
    packets = collect(300, ctx.id)
    assert [_one] = started(packets, @detonation)
    assert [_launching, _detonating] = started(packets, @ability)

    for {actuators, focus} <- [{0, 40}, {1, 0}] do
      resources(ctx, actuators, focus)
      cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 3)

      packets = collect(400, ctx.id)

      # The ability itself is refused by its requirement; the launch would be by its own cost.
      assert started(packets, @ability) == [],
             "the press went off with #{actuators} Actuators and #{focus} Focus"

      assert started(packets, @launch) == []
    end
  end

  test "the press that detonates spends no Actuator and no Focus", ctx do
    guid = launch(ctx)
    eventually(fn -> marked?(ctx) end, 2_000, "the launch put no marker on the Medic")

    resources(ctx, 3, 100)
    cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 2)
    eventually(fn -> not is_map_key(Map.new(probes(ctx.zone)), guid) end, 1_500, "no detonation")
    assert [_one] = started(collect(300, ctx.id), @detonation)
    assert %{@actuators => actuators, @focus => focus} = vitals(ctx)
    assert {actuators, focus} == {3, 100}
  end

  # The client folds the row into the ability's requirement itself, for as long as the marker is on its own unit
  # (0x1403b1780): it must be told of the row, and of its end, to lift and restore its check.
  describe "the Medic's client is told of the free press" do
    test "by the marker's row, which lasts, until the probe detonates", ctx do
      {packets, marker} = launch_marked(ctx)

      listed =
        for {:server_spell_go, bin} <- packets,
            %{server_unique_id: ^marker} = go <- [Decode.go(bin)],
            target <- go.targets,
            effect <- target.effects,
            effect.spell4_effect_id == @free_press,
            do: {target.unit_id, effect.time_remaining}

      assert listed == [{ctx.medic, 4_000}]
      assert ends(ctx, packets, marker) == 0, "the marker ended at once"

      resources(ctx, 0, 0)
      cast(ctx.zone, ctx.medic, {:spell4, @ability}, ctx.medic, 2)
      eventually(fn -> not marked?(ctx) end, 1_500, "the detonation left the marker")

      assert ends(ctx, collect(300, ctx.id), marker) == 1,
             "no end of the marker at the detonation"
    end

    test "and of its end when the marker runs out", ctx do
      {packets, marker} = launch_marked(ctx)
      assert ends(ctx, packets, marker) == 0

      DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.medic, @marker)
      packets = collect(300, ctx.id)
      assert started(packets, @detonation) == [], "the probe detonated first"
      assert ends(ctx, packets, marker) == 1, "no end of the marker when it ran out"
    end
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
