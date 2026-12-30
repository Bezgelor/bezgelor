defmodule BezgelorWorld.Combat.TransfusionAmpTest do
  @moduledoc """
  The Medic AMP Transfusion (EldanAugmentation 930, augment Spell4 60901) in a real zone instance (GitHub #2911,
  #2783): "While you have more than 30% health, you will automatically grant a Transfusion to a party member within
  15m who has less than 80% health. Can only occur every 2s. Transfusion: Sacrifice 155 health to restore 426 health
  to your ally every 1s."

  The client data: 60901's Proxy row 147771 ticks every 2 s in combat at 30% health or more (prerequisite 37274) and
  casts 77769, whose row 203516 casts 60902 on one unit within 15 m that prerequisite 11587 (health, comparison 6,
  80) takes, the one missing the most health. 60902 ticks three times, a second apart (200 of 206 in the logs): row 147773 heals the ally by 0.37
  Support Power and 3.92 a level, row 147780 takes 0.25 Support Power of health from the Medic. Both stop when the
  Medic is below 30% (24396).

  The grants here are cast as the tick casts them: 77769 by the server, for the Medic, at no unit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @amp 930
  @augment 60_901
  @area 77_769
  @transfer 60_902

  @medic_id 47_511
  @ally_id 47_512
  @other_id 47_513

  # Support Rating 2480 is 620 Support Power (GameFormula 1266): the 155 and (rounded up) 426 of #2783.
  @support_rating 2_480.0
  @cost 155
  @heal 425

  # A transfer's three ticks, 1, 2 and 3 s in, and some.
  @transfer_ms 4_500

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp medic(ctx), do: enter(ctx, @medic_id, 0.0, class: 4)

  # A player `distance` m from the Medic with 10,000 health, the Support Rating above and no critical heals.
  defp enter(ctx, id, distance, opts \\ []) do
    guid = enter_player(ctx.zone, id, [level: 50, position: at(distance), health: 10_000] ++ opts)

    :sys.replace_state(zone_pid(ctx), fn state ->
      update_in(
        state,
        [:player_info, guid, :properties],
        &Map.merge(&1, %{36 => @support_rating, 34 => 0.0, 102 => 0.0})
      )
    end)

    guid
  end

  defp at(distance), do: ahead(@pos, 0.0, -distance)

  defp party(ids) do
    Groups.sync()
    [leader | others] = ids
    assert {:ok, group} = Groups.form_group(ids, leader)

    on_exit(fn ->
      for id <- others ++ [leader], do: Groups.leave_group(id, group)
      Groups.sync()
    end)
  end

  defp zone_pid(%{zone: {world_id, instance}}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # In combat no health regenerates. Each player is on the threat list of a foe of its own, which stands still and
  # does nothing.
  defp fight(ctx, guids) do
    for guid <- guids do
      foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 6.0), health: 10_000_000, level: 50)

      :ok =
        Instance.update_creature(
          ctx.zone,
          foe,
          &Map.merge(&1, %{auto_attack: false, script_flags: %{stationary: true}})
        )

      :ok = Instance.creature_enter_combat(ctx.zone, foe, guid)
    end

    eventually(
      fn -> Enum.all?(guids, &MapSet.member?(zone_state(ctx.zone).players_in_combat, &1)) end,
      3_000,
      "the players never entered combat"
    )
  end

  defp set_percent(ctx, guid, percent),
    do: set_player_health(ctx.zone, guid, div(player(ctx.zone, guid).max_health * percent, 100))

  # The AMP's tick casts the area spell; then `ms` are watched.
  defp grant(ctx, medic, guids, ms \\ @transfer_ms) do
    flush_sent()
    health = Map.new(guids, &{&1, player(ctx.zone, &1).health})
    send(zone_pid(ctx), {:spec_auras, medic, [], [@area]})
    watch(ctx, health, ms)
  end

  # The units a Transfusion was cast at, a cast each, and each change of the units' health, in order.
  defp watch(ctx, health, ms) do
    steps = Map.new(health, fn {guid, _} -> {guid, []} end)
    {casts, steps} = watch_loop(ctx, health, now() + ms, %{}, steps)

    %{
      targets: Map.values(casts),
      steps: Map.new(steps, fn {guid, list} -> {guid, Enum.reverse(list)} end)
    }
  end

  defp watch_loop(ctx, health, until, casts, steps) do
    casts = Enum.reduce(collect(20), casts, &transfer_cast/2)

    {health, steps} =
      Enum.reduce(health, {health, steps}, fn {guid, before}, {health, steps} ->
        case player(ctx.zone, guid).health do
          ^before ->
            {health, steps}

          changed ->
            {Map.put(health, guid, changed), Map.update!(steps, guid, &[changed - before | &1])}
        end
      end)

    if now() < until, do: watch_loop(ctx, health, until, casts, steps), else: {casts, steps}
  end

  defp now, do: System.monotonic_time(:millisecond)

  # ServerSpellStart: every connection is told of a cast, and it is counted once.
  defp transfer_cast({:server_spell_start, data}, casts) do
    r = PacketReader.new(data)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, _caster, r} = PacketReader.read_uint32(r)
    {:ok, _unknown, r} = PacketReader.read_uint16(r)
    {:ok, target, _r} = PacketReader.read_uint32(r)
    if spell4 == @transfer, do: Map.put(casts, cast_id, target), else: casts
  end

  defp transfer_cast(_packet, casts), do: casts

  test "the AMP's tick casts the area spell every 2 s, in combat and from 30% health up", ctx do
    medic = medic(ctx)
    {:ok, %{spell4IdAugment: @augment}} = Amps.get(@amp)
    send(zone_pid(ctx), {:spec_auras, medic, [], [@augment]})

    aura =
      eventually(fn ->
        auras = Map.get(zone_state(ctx.zone).player_info[medic], :auras, %{})
        Enum.find(Map.values(auras), &(&1.spell4_id == @augment))
      end)

    assert %{kind: :proxy, tick_ms: 2_000, spell4_id: @area} = aura.periodic

    unit = Instance.spell_world(zone_state(ctx.zone)).unit.(medic)

    tick = fn percent, in_combat? ->
      caster = %{unit | health: div(unit.max_health * percent, 100), in_combat?: in_combat?}
      Caster.periodic_tick(aura, caster, caster_unit: caster)
    end

    for percent <- [30, 100] do
      assert [{:proxy_tick, ^medic, %{spell4_id: @area, user_initiated: false} = request}] =
               tick.(percent, true)

      refute Map.has_key?(request, :target_id)
    end

    assert tick.(29, true) == []
    assert tick.(100, false) == []
  end

  test "a hurt party member is healed three times, a second apart, for the Medic's health", ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 5.0)
    party([@medic_id, @ally_id])
    fight(ctx, [medic, ally])
    set_percent(ctx, ally, 50)

    seen = grant(ctx, medic, [medic, ally])

    assert seen.targets == [ally],
           "Transfusion was not granted to the party member: #{inspect(seen)}"

    assert seen.steps[medic] == [-@cost, -@cost, -@cost]
    assert [_, _, _] = seen.steps[ally]

    # A heal rolls 95 to 102% of its base (`DamageCalculator.heal/4`).
    for step <- seen.steps[ally],
        do:
          assert(
            step in trunc(@heal * 0.95)..trunc(@heal * 1.02),
            "the ally's health changed by #{step}"
          )
  end

  test "the party member must be at or below 80% health", ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 5.0)
    party([@medic_id, @ally_id])
    fight(ctx, [medic, ally])

    set_percent(ctx, ally, 81)
    assert grant(ctx, medic, [medic, ally]) == %{targets: [], steps: %{medic => [], ally => []}}

    set_percent(ctx, ally, 79)
    assert grant(ctx, medic, [medic, ally]).targets == [ally]
  end

  test "a party member below 30% keeps the heal: the 30% is the Medic's", ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 5.0)
    party([@medic_id, @ally_id])
    fight(ctx, [medic, ally])
    set_percent(ctx, ally, 10)

    seen = grant(ctx, medic, [medic, ally])
    assert seen.targets == [ally]
    assert length(seen.steps[ally]) == 3, "the ally was not healed three times: #{inspect(seen)}"
  end

  test "below 30% health the Medic gives nothing, and a transfer in progress stops", ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 5.0)
    party([@medic_id, @ally_id])
    fight(ctx, [medic, ally])
    set_percent(ctx, ally, 50)
    before = player(ctx.zone, ally).health

    set_percent(ctx, medic, 29)
    assert grant(ctx, medic, [medic, ally]).steps == %{medic => [], ally => []}

    set_percent(ctx, medic, 100)
    send(zone_pid(ctx), {:spec_auras, medic, [], [@area]})
    eventually(fn -> player(ctx.zone, ally).health > before end, 3_000, "the ally was not healed")
    set_percent(ctx, medic, 20)

    health = Map.new([medic, ally], &{&1, player(ctx.zone, &1).health})
    assert watch(ctx, health, 2_000).steps == %{medic => [], ally => []}
  end

  test "the one place goes to a member below 80%, not to one above it who misses more health",
       ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 5.0)
    big = enter(ctx, @other_id, 4.0)
    party([@medic_id, @ally_id, @other_id])
    fight(ctx, [medic, ally, big])
    :ok = Instance.update_entity(ctx.zone, big, &%{&1 | max_health: 100_000})
    set_percent(ctx, ally, 50)
    set_percent(ctx, big, 85)

    missing = fn guid -> player(ctx.zone, guid).max_health - player(ctx.zone, guid).health end
    assert missing.(big) > missing.(ally)

    seen = grant(ctx, medic, [ally, big])
    assert seen.targets == [ally], inspect(seen)
    assert seen.steps[big] == []

    # Both below 80%: one is taken, the one missing the most.
    set_percent(ctx, big, 70)
    assert grant(ctx, medic, [ally, big]).targets == [big]
  end

  test "neither a stranger, a friendly creature nor a party member beyond 15 m is granted it",
       ctx do
    medic = medic(ctx)
    ally = enter(ctx, @ally_id, 25.0)
    stranger = enter(ctx, @other_id, 4.0)
    npc = spawn_creature(ctx.world_id, at(3.0), health: 1_000_000, level: 50, faction: 166)
    :ok = Instance.update_creature(ctx.zone, npc, &put_in(&1.entity.health, 100_000))
    party([@medic_id, @ally_id])
    fight(ctx, [medic, ally, stranger])
    for guid <- [ally, stranger], do: set_percent(ctx, guid, 50)

    assert grant(ctx, medic, [medic, ally, stranger]) ==
             %{targets: [], steps: %{medic => [], ally => [], stranger => []}}

    move(ctx.zone, ally, at(10.0))
    assert grant(ctx, medic, [stranger]) == %{targets: [ally], steps: %{stranger => []}}
  end
end
