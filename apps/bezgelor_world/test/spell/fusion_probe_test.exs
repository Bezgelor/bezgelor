defmodule BezgelorWorld.Spell.FusionProbeTest do
  @moduledoc """
  GitHub #2911 (F26): the Medic's Fusion Probe, "Launches a healing probe forward 30m. The probe heals all nearby
  allies ... every 0.5s. After 4s the probe detonates, healing all allies within 15m ... Casting Fusion Probe again
  will detonate the probe early" (text 769840).

  The launch 87959 names the probe as its positional unit (Creature2 75688) and no unit was placed: its Heal row
  became an endless aura on whoever stood round the Medic, its Proxy row (the detonation, at 4000 ms) and ForcedMove
  row (30 m in 4000 ms), both aimed at the probe, found no unit, and neither did the second press's detector 88569.

  On a clock of its own: `play/2` runs the timers of a Medic's casts in order. In a real zone:
  `BezgelorWorld.Combat.FusionProbeZoneTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks, PlayerProperties, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  # Spell4Base ids: the ability, its launch, its detonation and the second press's detector.
  @ability 63_410
  @launch 63_021
  @detonation 63_022
  @detector 63_411
  # "Fusion Probe - Active Probe Fluff": a press under it is the second one (prerequisites 44532 and 44533).
  @marker 88_570
  # "Fusion Probe - Remove Fluff": takes the marker off, and starts the ability's cooldown (row 231973).
  @remove_marker 88_590
  @probe 75_688

  @medic 0x2000_0001
  @ally 0x2000_0002
  @other_medic 0x2000_0003
  @foe 0x4000_0001

  # The Medic faces yaw 0 (-z): the probe flies from z 100 to z 70, 7.5 m a second.
  @start {100.0, 0.0, 100.0}
  @end_z 70.0
  @cast_ms 233
  @ticks for n <- 0..7, do: @cast_ms + n * 500
  @natural @cast_ms + 4_000

  defp player(guid, {_, _, _} = position, opts \\ []) do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, 4)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {Keyword.get(opts, :yaw, 0.0), 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 10_000_000,
      shield: 0,
      max_shield: 0,
      properties: 4 |> PlayerProperties.base(50) |> Map.merge(%{35 => 100.0, 36 => 100.0}),
      alive?: true,
      class: 4,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # A hurt creature hostile to the Medic.
  defp foe(position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: @foe,
        type: :creature,
        creature_id: 11_441,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 50,
        health: 1_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      ai: AI.new(position)
    })
  end

  defp at(z, x \\ 100.0), do: {x, 0.0, z}

  # The Medic presses the ability at 0 ms, and every timer runs. Options: `rank` (1), `yaw`, `others` (the other
  # units, or a function of the time), `medic` (a function of the time: where the Medic stands), `press` (ms of a
  # second press, under the marker), `caster` and `do` (`{ms, fun}`, `fun.(caster, medic)` run once at that time).
  defp play(opts \\ []) do
    rank = Keyword.get(opts, :rank, 1)
    {:ok, ability} = Store.get_spell4_for_tier(@ability, rank)

    timers =
      [{0, {:press, ability.id, []}}] ++
        for(ms <- List.wrap(opts[:press]), do: {ms, {:press, ability.id, [@marker]}}) ++
        for({ms, fun} <- List.wrap(opts[:do]), do: {ms, {:do, fun}})

    loop(Keyword.get(opts, :caster, Caster.new()), opts, timers, [])
  end

  defp loop(_caster, _opts, [], log), do: log

  defp loop(caster, opts, [{now, timer} | queue], log) do
    assert now < 60_000, "the probe's casts never end"
    others = resolve(Keyword.get(opts, :others, []), now)

    medic =
      @medic
      |> player(resolve(Keyword.get(opts, :medic, @start), now), Keyword.take(opts, [:yaw]))
      |> Map.put(:ability_tiers, %{@ability => Keyword.get(opts, :rank, 1)})

    units = [medic | others]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {caster, actions} =
      case timer do
        {:press, id, auras} ->
          # (the shared cooldown is the marker's and the ability's own, not the probe's: the press is let through)
          caster = %{caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
          request = %{spell4_id: id, user_initiated: true}
          Caster.cast(caster, request, %{medic | auras: auras}, now, world)

        {:schedule, id} ->
          auras = if opts[:press] && now >= opts[:press], do: [@marker], else: []
          Caster.execute(caster, id, %{medic | auras: auras}, now, world)

        {:schedule_finish, id} ->
          Caster.finish_due(caster, id, fn _guids -> :none end, now)

        {:delayed_cast, request} ->
          Caster.cast(caster, request, medic, now, world)

        {:do, fun} ->
          fun.(caster, medic)
      end

    later = for {kind, ms, what} <- actions, kind in kinds(), do: {now + ms, {kind, what}}

    loop(
      caster,
      opts,
      Enum.sort_by(queue ++ later, &elem(&1, 0)),
      log ++ Enum.map(actions, &{now, &1})
    )
  end

  defp kinds, do: [:schedule, :schedule_finish, :delayed_cast]
  defp resolve(fun, now) when is_function(fun, 1), do: fun.(now)
  defp resolve(value, _now), do: value

  defp starts(log, base) do
    for {ms, {_, :server_spell_start, bin}} <- log,
        start = Decode.start(bin),
        {:ok, %{base_spell_id: ^base}} <- [Store.get(:spells, start.spell4_id)],
        do: {ms, start}
  end

  # When the casts of `base` healed `guid`, by their Heal rows in each ServerSpellGo.
  defp healed(log, base, guid) do
    ids = for {_, start} <- starts(log, base), do: start.server_unique_id

    for {ms, {_, :server_spell_go, bin}} <- log,
        go = Decode.go(bin),
        go.server_unique_id in ids,
        %{unit_id: ^guid, effects: effects} <- go.targets,
        %{spell4_effect_id: id} <- effects,
        match?({:ok, %{effectType: 10}}, Store.get(:spell4_effects, id)),
        do: ms
  end

  defp ticks(log, guid), do: healed(log, @launch, guid)
  defp blasts(log, guid), do: healed(log, @detonation, guid)

  defp probes(log),
    do: for({ms, {:spawn_field_unit, %{creature_id: @probe} = f}} <- log, do: {ms, f})

  # When the probe is taken out of the world: the earliest of what takes it.
  defp gone(log, guid) do
    Enum.min(
      for {ms, action} <- log,
          after_ms <-
            (case action do
               {:despawn_field_unit, ^guid} -> [0]
               {:despawn_field_unit, ^guid, wait} -> [wait]
               {:despawn_unit, ^guid, wait} -> [wait]
               _ -> []
             end),
          do: ms + after_ms
    )
  end

  defp finishes(log, base) do
    ids = for {_, start} <- starts(log, base), do: start.server_unique_id

    for {ms, {_, :server_spell_finish, bin}} <- log,
        <<id::little-32, _::binary>> = bin,
        id in ids,
        do: ms
  end

  describe "the first press" do
    test "launches one probe from where the Medic stands, facing as the Medic, as the launch's primary target" do
      log = play()
      assert [{0, probe}] = probes(log)
      assert probe.position == @start
      assert probe.owner == @medic
      assert [{0, start}] = starts(log, @launch)
      assert start.primary_target_id == probe.guid
      assert starts(log, @detector) == []
    end

    test "the probe flies 30 m ahead in 4 s, whichever way the Medic faces" do
      for {yaw, x, z} <- [{0.0, 100.0, @end_z}, {:math.pi() / 2, 70.0, 100.0}] do
        log = play(yaw: yaw)
        [{_, probe}] = probes(log)
        guid = probe.guid

        assert [{@cast_ms, {tx, ty, tz}, 4_000}] =
                 for({ms, {:fly_field_unit, ^guid, to, time}} <- log, do: {ms, to, time})

        assert_in_delta tx, x, 0.001
        assert_in_delta ty, 0.0, 0.001
        assert_in_delta tz, z, 0.001
      end
    end

    test "it heals whoever is within 6 m of it every 0.5 s, as it passes" do
      # In reach (6 m and the unit's own 1 m) while the probe is between z 92 and 78: 1.07 s to 2.93 s of its flight.
      log = play(others: [player(@ally, at(85.0))])
      assert ticks(log, @ally) == for(n <- 3..5, do: @cast_ms + n * 500)
      # The Medic, who stays at its start, until it is 7 m off (0.93 s).
      assert ticks(log, @medic) == for(n <- 0..1, do: @cast_ms + n * 500)
    end

    test "an ally who keeps up with it takes all eight ticks and no more, and no endless heal" do
      log = play(others: &[player(@ally, at(100.0 - max(&1 - @cast_ms, 0) * 0.0075))])
      assert ticks(log, @ally) == @ticks
      refute Enum.any?(log, &match?({_, {:apply_aura, @ally, _}}, &1))
    end

    test "it heals no foe and nobody out of its path" do
      log = play(others: [player(@ally, at(85.0, 110.0)), foe(at(85.0))])
      assert ticks(log, @ally) == []
      assert ticks(log, @foe) == []
      assert blasts(log, @foe) == []
    end
  end

  test "the Medic pays for the press and the launch once, and for no tick" do
    paid = for {ms, {:modify_vital, @medic, vital, n}} when n < 0 <- play(), do: {ms, vital, n}
    assert paid != []
    assert Enum.all?(paid, fn {ms, _, _} -> ms <= @cast_ms end), inspect(paid)
    assert paid == Enum.uniq_by(paid, fn {_, vital, _} -> vital end), inspect(paid)
  end

  describe "the natural end" do
    test "it detonates once, 4 s after its launch, where its flight ended, and is gone" do
      # 14 m past the end of the flight, and 14 m from its start.
      log = play(others: [player(@ally, at(@end_z - 14.0)), player(@other_medic, at(114.0))])
      assert [{@natural, blast}] = starts(log, @detonation)
      [{_, probe}] = probes(log)
      assert blast.primary_target_id == probe.guid
      {_, _, z} = blast.field_position
      assert_in_delta z, @end_z, 0.001

      assert blasts(log, @ally) == [@natural]
      assert blasts(log, @other_medic) == []
      assert blasts(log, @medic) == []
      assert gone(log, probe.guid) == @natural
      assert finishes(log, @launch) == [@natural]
    end

    test "the Medic is healed by it when within 15 m" do
      log = play(medic: &if(&1 < 2_000, do: @start, else: at(75.0)))
      assert blasts(log, @medic) == [@natural]
    end
  end

  describe "the second press" do
    test "detonates the probe where it is, once, and nothing of it is left" do
      # At 2233 ms the probe has flown 15 m, to z 85.
      press = @cast_ms + 2_000

      log =
        play(
          press: press,
          others: [player(@ally, at(71.0)), player(@other_medic, at(@end_z - 14.0))]
        )

      assert [_one] = probes(log)
      assert [_one] = starts(log, @launch)
      assert [_one] = starts(log, @detector)
      assert [{detonated, blast}] = starts(log, @detonation)
      assert detonated in press..(press + 100)
      {_, _, z} = blast.field_position
      assert_in_delta z, 85.0, 0.8

      assert blasts(log, @ally) == [detonated]
      # (in reach of the flight's end only)
      assert blasts(log, @other_medic) == []

      [{_, probe}] = probes(log)
      assert gone(log, probe.guid) in detonated..(detonated + 100)
      assert finishes(log, @launch) == [detonated]
    end

    test "no tick follows it" do
      keeps_up = &[player(@ally, at(100.0 - max(&1 - @cast_ms, 0) * 0.0075))]
      log = play(press: @cast_ms + 1_100, others: keeps_up)
      assert ticks(log, @ally) == Enum.take(@ticks, 3)
    end

    test "just before the end, after the last tick, it is still the only detonation" do
      log = play(press: @natural - 200, others: [player(@ally, at(@end_z))])
      assert [{detonated, _}] = starts(log, @detonation)
      assert detonated < @natural
      assert blasts(log, @ally) == [detonated]
    end

    test "a press under the marker with no probe out heals nobody and launches none" do
      {:ok, ability} = Store.get_spell4_for_tier(@ability, 1)

      press = fn caster, medic ->
        Caster.cast(
          %{caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}},
          %{spell4_id: ability.id, user_initiated: true},
          %{medic | auras: [@marker]},
          6_000,
          %{}
        )
      end

      # (well after the first probe has detonated)
      log = play(do: {6_000, press}, press: 6_000, others: [player(@ally, at(@end_z))])
      assert [_ | _] = starts(log, @detector)
      assert [{@natural, _}] = starts(log, @detonation)
      assert [_one] = probes(log)
    end

    test "another Medic's probe is not detonated by it" do
      {:ok, detector} = Store.get_spell4_for_tier(@detector, 1)
      # The other Medic's zone has a probe out; this one's own caster has none.
      stranger = %{player(0x4000_0009, at(95.0)) | type: :creature}
      stranger = Map.merge(stranger, %{creature_id: @probe, owner_guid: @other_medic})
      medic = player(@medic, @start)

      world = %{
        units_near: fn _, _ -> [medic, stranger] end,
        unit: fn guid -> Enum.find([medic, stranger], &(&1.guid == guid)) end
      }

      request = %{spell4_id: detector.id, user_initiated: false}
      {caster, actions} = Caster.cast(Caster.new(), request, medic, 0, world)
      [id] = for {:schedule, _, id} <- actions, do: id
      {_caster, actions} = Caster.execute(caster, id, medic, 0, world)
      assert starts(Enum.map(actions, &{0, &1}), @detonation) == []
    end
  end

  describe "what ends the probe early" do
    test "crowd control on the Medic and the Medic's dash leave it in flight" do
      for fun <- [
            &Caster.interrupt_controlled(&1, 0x101, &2, @cast_ms + 1_200),
            &Caster.counter_own(&1, 0x101, &2, @cast_ms + 1_200)
          ] do
        log = play(do: {@cast_ms + 1_200, fun}, others: [player(@ally, at(@end_z))])
        assert [{@natural, _}] = starts(log, @detonation)
        assert blasts(log, @ally) == [@natural]
      end
    end

    test "the Medic's death ends it with no detonation" do
      for ms <- [@cast_ms + 1_200, @natural - 200] do
        die = &Caster.interrupt(&1, 0x24, &2, ms)
        log = play(do: {ms, die}, others: [player(@ally, at(@end_z))])
        [{_, probe}] = probes(log)
        # (the zone drops a dead Medic's delayed cast: `Caster.drop_delayed/2`)
        if ms < @natural - 500, do: assert(starts(log, @detonation) == [])
        assert gone(log, probe.guid) <= @natural
      end
    end

    test "the flight is not a cast under way" do
      seen = self()

      look = fn caster, _medic ->
        send(seen, {:casting, Caster.under_way?(caster), Caster.casting_spell4_id(caster)})
        {caster, []}
      end

      play(do: {1_000, look})
      assert_received {:casting, false, 0}
    end
  end

  # The marker goes on and comes off by `Spell.DesignedLinks`: each spell linked to the launch must go with the launch
  # (its first execution), not with the last of its eight ticks, or a press in the first 3.5 s launches another probe.
  test "what is linked to the launch is cast once, as it goes off, and what is linked to the detonation, with that" do
    log = play()
    {:ok, launch} = Store.get_spell4_for_tier(@launch, 1)
    {:ok, detonation} = Store.get_spell4_for_tier(@detonation, 1)

    for {spell4, at} <- [{launch, @cast_ms}, {detonation, @natural}],
        linked <- DesignedLinks.on_finish(spell4) do
      cast_at =
        for {ms, {_, :server_spell_start, bin}} <- log,
            Decode.start(bin).spell4_id == linked,
            do: ms

      assert cast_at == [at], "#{linked}, linked to #{spell4.id}, was cast at #{inspect(cast_at)}"
    end
  end

  describe "the ability's cooldown" do
    test "is 1 s from the first press, for the second, and starts in full with \"Remove Fluff\", at every rank" do
      for rank <- [1, 9] do
        {:ok, ability} = Store.get_spell4_for_tier(@ability, rank)
        assert ability.cooldown > 1_000
        test = self()

        look = fn caster, _medic ->
          send(test, {:until, Map.get(caster.cooldowns, ability.id)})
          {caster, []}
        end

        remove = fn caster, medic ->
          Caster.cast(caster, %{spell4_id: @remove_marker, user_initiated: false}, medic, 6_000)
        end

        log = play(rank: rank, do: [{500, look}, {6_000, remove}, {6_100, look}])
        assert_received {:until, first}
        assert first in 1_000..(1_000 + @cast_ms)
        assert_received {:until, second}
        assert second == 6_000 + ability.cooldown, "rank #{rank}"

        # The client is told.
        assert Enum.any?(log, &match?({6_000, {:to_caster, :server_spell_cooldown_start, _}}, &1))
      end
    end

    test "no other cooldown starts with it" do
      test = self()
      remove = &Caster.cast(&1, %{spell4_id: @remove_marker, user_initiated: false}, &2, 6_000)

      look = fn caster, _medic ->
        send(test, {:running, for({id, until} <- caster.cooldowns, until > 6_100, do: id)})
        {caster, []}
      end

      {:ok, ability} = Store.get_spell4_for_tier(@ability, 1)
      play(do: [{6_000, remove}, {6_100, look}])
      assert_received {:running, running}
      assert running == [ability.id]
    end
  end

  test "every rank's probe ticks every 0.5 s and detonates its own rank after 4 s" do
    for rank <- 1..9 do
      keeps_up = &[player(@ally, at(100.0 - max(&1 - @cast_ms, 0) * 0.0075))]
      log = play(rank: rank, others: keeps_up)
      {:ok, launch} = Store.get_spell4_for_tier(@launch, rank)
      {:ok, detonation} = Store.get_spell4_for_tier(@detonation, rank)

      assert [{0, %{spell4_id: id}}] = starts(log, @launch)
      assert id == launch.id
      assert [{@natural, %{spell4_id: id}}] = starts(log, @detonation)
      assert id == detonation.id
      assert ticks(log, @ally) == @ticks, "rank #{rank}"
      assert blasts(log, @ally) == [@natural], "rank #{rank}"
    end
  end
end
