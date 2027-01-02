defmodule BezgelorWorld.Spell.ClassMechanicsTest do
  @moduledoc """
  The other classes' starting abilities in the Caster, with the client's own
  tables: channels (Electrocute), multiphase casts (Pulse Blast), ChargeRelease
  (Charged Shot), ability charges (Concentrated Blade), EMM costs (Mind Burst),
  heals and Focus (Mind Over Body), ForcedMove (Gate), absorbs, and the
  Spellslinger's random auto-attack. Every packet is checked by the client's
  parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5

  defp player(class, vitals) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 6,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance),
    do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp creature(n, position, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 3,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{}
      },
      attrs
    )
  end

  # Variance 100%, chance rolls fail, `pick` for weighted picks.
  defp world(units, pick \\ 0) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> pick
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast, then run every scheduled execution in time order (pulses, phases,
  # proxied casts), applying the caster's vital changes to its unit as the zone
  # would. Returns the caster, the unit and [{time, action}].
  defp run(caster, request, unit, now, world, until \\ 60_000) do
    {caster, actions} = Caster.cast(caster, request, unit, now)
    drain(caster, unit, Enum.map(actions, &{now, &1}), [], world, until)
  end

  defp drain(caster, unit, [], done, _world, _until), do: {caster, unit, Enum.reverse(done)}

  # A lasting effect on the caster, as the zone keeps it (PlayerAuras): the
  # aura container with its stacks, and the unit fields the spell pipeline
  # reads back (Spell.Unit).
  defp drain(caster, unit, [{t, {:apply_aura, guid, aura}} | rest], done, world, until)
       when unit.guid == guid do
    {container, _events} =
      BezgelorWorld.Spell.Auras.add(Map.get(unit, :aura_container, %{}), aura, t)

    unit =
      unit
      |> Map.put(:aura_container, container)
      |> Map.put(:auras, Enum.map(Map.values(container), & &1.spell4_id))
      |> Map.put(:aura_stacks, BezgelorWorld.Spell.Auras.stack_counts(container))

    drain(caster, unit, rest, [{t, {:apply_aura, guid, aura}} | done], world, until)
  end

  defp drain(caster, unit, [{t, action} | rest], done, world, until) do
    check(action)
    unit = apply_vital(unit, action)

    case action do
      {:schedule, delay, id} when t + delay <= until ->
        phase =
          case caster.pending[id] do
            %{steps: steps, step: step} -> Enum.at(steps, step).phase
            _ -> nil
          end

        {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t + delay, {:executed, id, phase}}, {t, action} | done], world, until)

      # A Proxy with its own delay (a player's cast waits it out, as the zone does).
      {:delayed_cast, delay, request} when t + delay <= until ->
        {caster, more} = Caster.cast(caster, request, unit, t + delay)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world, until)

      # A hit timed by the spell's missile lands when it arrives (Spell.Missile), as the zone does it.
      {:impact, delay, _target, landed, _blocked} when t + delay <= until ->
        queue = Enum.sort_by(rest ++ Enum.map(landed, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world, until)

      _ ->
        drain(caster, unit, rest, [{t, action} | done], world, until)
    end
  end

  defp apply_vital(%{guid: guid} = unit, {:modify_vital, guid, vital, delta}) do
    {:ok, v, _stat, _max} = BezgelorWorld.Spell.Vital.resource(vital, unit.class)
    %{unit | vitals: Map.update(unit.vitals, v, max(delta, 0.0), &max(&1 + delta, 0.0))}
  end

  defp apply_vital(unit, _action), do: unit

  # The client oracle checks the bytes only where it is set up (BezgelorProtocol.ClientOracle).
  defp check({_, opcode, payload}) when is_binary(payload) do
    if ClientOracle.available?(),
      do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})
  end

  defp check(_action), do: :ok

  defp cooldown_start(spell4, remaining, shared_id \\ nil),
    do:
      ClientOracle.encode(
        BezgelorProtocol.Packets.World.ServerSpellCooldownStart,
        %BezgelorProtocol.Packets.World.ServerSpellCooldownStart{
          spell4_id: spell4,
          time_remaining_ms: remaining,
          shared_cooldown_id: shared_id
        }
      )

  defp cast_result(client_id, spell4, result),
    do:
      ClientOracle.encode(
        BezgelorProtocol.Packets.World.ServerSpellCastResult,
        %BezgelorProtocol.Packets.World.ServerSpellCastResult{
          client_spell_cast_unique_id: client_id,
          spell4_id: spell4,
          cast_result: result
        }
      )

  # Run the executions a cast scheduled; their actions together.
  defp execute_scheduled(c, actions, unit, world) do
    Enum.reduce(for({:schedule, delay, id} <- actions, do: {delay, id}), {c, []}, fn {delay, id}, {c, acc} ->
      {c, more} = Caster.execute(c, id, unit, delay, world)
      {c, acc ++ more}
    end)
  end

  defp stage_casts(c, root), do: for(%{root_spell4_id: ^root} = p <- Map.values(c.pending), do: p.spell4.id)

  defp ops(timed), do: for({_t, a} <- timed, is_binary(elem(a, tuple_size(a) - 1)), do: elem(a, 1))
  defp count(timed, opcode), do: Enum.count(ops(timed), &(&1 == opcode))
  defp vital_changes(timed), do: for({_t, {:modify_vital, _, v, d}} <- timed, do: {v, d})

  # The phase each execution sent in its ServerSpellGo.
  defp go_phases(timed), do: for({_t, {:executed, _id, phase}} <- timed, phase != nil, do: phase)

  describe "channels (castMethod 1)" do
    # Electrocute (Engineer, level 1): 3000 ms channel, pulses every 500 ms
    # after 500, costing 8 Volatility (Resource1) each.
    @electrocute 25473

    test "Electrocute: a ServerSpellGo per pulse, 8 Volatility each, then ServerSpellFinish" do
      target = creature(1, ahead(5.0))
      unit = player(2, %{6 => 100.0})

      {_c, unit, timed} =
        run(Caster.new(), %{spell4_base_id: @electrocute, target_id: target.guid}, unit, 0, world([target]))

      assert count(timed, :server_spell_go) == 6
      assert count(timed, :server_spell_finish) == 1
      assert vital_changes(timed) == List.duplicate({6, -8}, 6)
      assert unit.vitals[6] == 52.0
      # Pulses at 500, 1000, ... 3000.
      assert for({t, {:to_all, :server_spell_go, _}} <- timed, do: t) == [500, 1000, 1500, 2000, 2500, 3000]
      assert Enum.all?(go_phases(timed), &(&1 == -1))
    end

    test "a pulse the caster can't pay ends the channel (CasterVitalCostResource1)" do
      unit = player(2, %{6 => 16.0})
      {_c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @electrocute}, unit, 0, world([]))

      assert count(timed, :server_spell_go) == 2
      assert count(timed, :server_spell_finish) == 0
      assert [{_, {:to_caster, :server_spell_interrupted1, bin}}, {_, {:to_others, :server_spell_interrupted1, viewers}}] =
               Enum.filter(timed, &match?({_, {_, :server_spell_interrupted1, _}}, &1))

      [{_, {_, :server_spell_start, <<cast_id::little-32, _::binary>>}} | _] =
        Enum.filter(timed, &match?({_, {_, :server_spell_start, _}}, &1))

      assert bin ==
               ClientOracle.encode(
                 BezgelorProtocol.Packets.World.ServerSpellInterrupted1,
                 %BezgelorProtocol.Packets.World.ServerSpellInterrupted1{
                   server_unique_id: cast_id,
                   cast_result: 0x33,
                   cancel_cast: true
                 }
               )

      # Everyone else who saw the channel start is told it ended (bez-s052, report 29: an
      # Electrocute cut short kept playing on other players' screens).
      assert viewers ==
               ClientOracle.encode(
                 BezgelorProtocol.Packets.World.ServerSpellInterrupted1,
                 %BezgelorProtocol.Packets.World.ServerSpellInterrupted1{
                   server_unique_id: cast_id,
                   cast_result: 0x22,
                   caster_unit_id: unit.guid,
                   cancel_cast: true
                 }
               )
    end

    test "with no Volatility it doesn't start" do
      {_c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @electrocute}, player(2, %{}), 0)
      assert [{:to_caster, :server_spell_cast_result, _}] = actions
    end
  end

  describe "multiphase casts (castMethod 8)" do
    # Pulse Blast (Engineer, level 1): phases at 0 and 1250 ms; phase 1
    # proxies its damage spell, itself multiphase (phases 0-3, damage in 1-3).
    @pulse_blast 26468

    test "Pulse Blast: all phases go, but a foe in all three lanes takes only the centre hit" do
      target = creature(1, ahead(5.0))

      {_c, _unit, timed} =
        run(Caster.new(), %{spell4_base_id: @pulse_blast}, player(2, %{}), 0, world([target]))

      starts = for {_t, {:to_all, :server_spell_start, bin}} <- timed, do: bin
      # Pulse Blast, its damage spell, and "Add 15 Volatility" (DesignedLinks).
      assert length(starts) == 3
      # Pulse Blast's phases 0 and 1, then the damage spell's 0, 1, 2, 3 (and
      # the single execution, -1, of the Volatility spell).
      assert Enum.reject(go_phases(timed), &(&1 == -1)) == [0, 1, 0, 1, 2, 3]
      assert count(timed, :server_spell_finish) == 2
      # All three lanes contain this foe. Only the strongest row (79090) hits it.
      assert [amount] = for {_, {:damage, _, amount, _}} <- timed, do: amount
      assert amount > 0
    end

    test "Mortar Strike takes each foe once, including one across the two rings" do
      primary = creature(1, ahead(5.0))
      boundary = creature(2, ahead(8.0))
      outer = creature(3, ahead(10.0))
      request = %{spell4_id: 41_457, target_id: primary.guid, user_initiated: false}

      {_, _, timed} =
        run(Caster.new(), request, player(2, %{}), 0, world([primary, boundary, outer]))

      hits = for {_, {:damage, guid, amount, _}} <- timed, do: {guid, amount}
      assert [{first, centre}, {second, centre}, {third, rim}] = Enum.sort(hits)
      assert [first, second, third] == [primary.guid, boundary.guid, outer.guid]
      assert centre > rim and rim > 0
    end

    test "Mortar Strike takes four other foes besides its target, and its target only once at the last tier" do
      primary = creature(1, ahead(5.0))
      others = for n <- 2..6, do: creature(n, ahead(4.0 + n * 0.6))
      units = [primary | others]

      for spell4_id <- [41_457, 55_516] do
        request = %{spell4_id: spell4_id, target_id: primary.guid, user_initiated: false}
        {_, _, timed} = run(Caster.new(), request, player(2, %{}), 0, world(units))

        hits = for {_, {:damage, guid, _, %{spell4_id: ^spell4_id}}} <- timed, do: guid
        assert length(hits) == 5, "Spell4 #{spell4_id} hit #{length(hits)} foes, not its target and four others"
        assert Enum.uniq(hits) == hits
        assert primary.guid in hits

        # The last tier's burn (77145), which a Proxy row of each ring casts at the primary target as well.
        burned = for {_, {:apply_aura, guid, %{spell4_id: 77_145}}} <- timed, do: guid
        assert Enum.sort(burned) == if(spell4_id == 55_516, do: Enum.sort(hits), else: [])
      end
    end

    test "Pulse Blast builds 15 Volatility in combat (Spell.DesignedLinks: 42148, InCombat)" do
      target = creature(1, ahead(5.0))
      engineer = player(2, %{})

      # Out of combat, the blast that hits a creature starts the fight: its hits put the
      # Engineer in combat, and the first blast builds as the next ones do.
      {_c, unit, first} =
        run(Caster.new(), %{spell4_base_id: @pulse_blast}, engineer, 0, world([target]))

      assert vital_changes(first) == [{6, 15}]
      assert unit.vitals[6] == 15.0

      # So does one at a creature 17 m off, which its first hits (29 m) reach and its last
      # (13 m) does not.
      {_c, _unit, far} =
        run(Caster.new(), %{spell4_base_id: @pulse_blast}, engineer, 0, world([creature(1, ahead(17.0))]))

      assert vital_changes(far) == [{6, 15}]

      # Out of combat at nothing, it builds nothing.
      {_c, _unit, at_nothing} =
        run(Caster.new(), %{spell4_base_id: @pulse_blast}, engineer, 0, world([]))

      assert vital_changes(at_nothing) == []

      {_c, unit, in_combat} =
        run(Caster.new(), %{spell4_base_id: @pulse_blast}, Map.put(engineer, :in_combat?, true), 0, world([target]))

      assert vital_changes(in_combat) == [{6, 15}]
      assert unit.vitals[6] == 15.0
    end
  end

  describe "ChargeRelease (castMethod 7)" do
    # Charged Shot (Spellslinger, level 1), 34718: stages 34720 (C1), 34722
    # (after 1000 ms), 36691 (after 1400 ms more); 8200 ms at most; 10 s cooldown.
    @charged_shot 20684

    test "press charges (Start, Update per stage), held-key resends are ignored, release fires the stage" do
      unit = player(7, %{})
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      Enum.each(actions, &check/1)
      assert :server_spell_threshold_start in for(a <- actions, do: elem(a, 1))
      assert {:schedule_threshold, 1000, 34718} in actions
      assert {:schedule_threshold, 8200, 34718} in actions

      # Continuous casting resends the held key: ignored.
      assert {c, []} = Caster.cast(c, %{spell4_base_id: @charged_shot}, unit, 300)
      assert %{kind: :charge, index: 0} = c.thresholds[34718]

      {c, actions} = Caster.threshold_expired(c, 34718, unit, 1000)
      Enum.each(actions, &check/1)
      assert [:server_spell_threshold_update] = for(a <- actions, is_binary(elem(a, 2)), do: elem(a, 1))
      assert {:schedule_threshold, 1400, 34718} in actions

      # The release fires the stage it has reached.
      {c, actions} = Caster.release(c, @charged_shot, unit, 1500)
      Enum.each(actions, &check/1)

      # Stage 1 (34722) is cast, parented to the root, and the window closes
      # with the root's cooldown.
      assert stage_casts(c, 34718) == [34722]

      assert [
               :server_spell_start,
               :server_spell_threshold_clear,
               :server_spell_cooldown_start,
               :server_spell_cooldown_start
             ] = for(a <- actions, tuple_size(a) == 3, is_binary(elem(a, 2)), do: elem(a, 1))

      assert c.thresholds == %{}
      assert c.cooldowns[34718] == 11_500
      assert c.shared_cooldowns[133] == {34718, 11_500}
    end

    test "a press right after a release does not take the release back" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, _} = Caster.release(c, @charged_shot, unit, 100)
      assert stage_casts(c, 34718) == [34720]
      {c, _} = Caster.cast(c, %{spell4_base_id: @charged_shot}, unit, 150)
      assert stage_casts(c, 34718) == [34720]
    end

    test "a late stage timer and repeated key-up cannot advance or fire a released shot again" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)

      # The second stage is due but its update has not reached the player.
      {c, actions} = Caster.release(c, @charged_shot, unit, 1_040)
      assert stage_casts(c, 34718) == [34720]
      assert c.thresholds == %{}
      refute List.keyfind(actions, :schedule_threshold, 0)
      refute Enum.any?(actions, &match?({:to_caster, :server_spell_threshold_update, _}, &1))

      assert {^c, []} = Caster.threshold_expired(c, 34718, unit, 1_050)
      assert {^c, []} = Caster.release(c, @charged_shot, unit, 1_100)
    end

    test "a repeated press at another rank preserves the original window and deadline" do
      unit = player(7, %{})
      press = %{spell4_base_id: @charged_shot}
      {c, _} = Caster.cast(Caster.new(), press, unit, 0)
      assert {^c, []} = Caster.cast(c, Map.put(press, :tier, 2), unit, 950)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 1_000)
      assert %{index: 1, expires_at: 8_200} = c.thresholds[34718]
      {c, _} = Caster.release(c, @charged_shot, unit, 1_100)
      assert stage_casts(c, 34718) == [34722]
      assert c.thresholds == %{}
    end

    test "the window's end fires the current stage" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 1000)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 2400)
      {c, actions} = Caster.threshold_expired(c, 34718, unit, 8200)
      Enum.each(actions, &check/1)
      assert stage_casts(c, 34718) == [36691]
      assert c.thresholds == %{}
    end

    # The client sends one release when the key comes up (0x1403bd8b0) and no press while a key is
    # held (0x1403bd3d0 returns early for a key in its held list), so nothing follows a release that
    # a wait would have to catch: the stage fires when the release arrives.
    test "the release fires the third stage at once" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 1000)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 2400)
      {c, actions} = Caster.release(c, @charged_shot, unit, 2500)
      Enum.each(actions, &check/1)

      refute Enum.any?(actions, &match?({:schedule_threshold, _, 34718}, &1))
      assert stage_casts(c, 34718) == [36691]
      assert c.thresholds == %{}
      assert c.cooldowns[34718] == 12_500
    end

    # Quick Draw (Spellslinger, level 1): Spell4Base 27638, its Pistol Shots 43498 and 43499.
    @quick_draw 27638

    test "another ability can't be cast while it charges; once released it can" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)

      # Quick Draw pressed while Charged Shot charges (player report, 2026-12-01): refused,
      # for the client's object of the press, and the charge goes on.
      press = %{spell4_base_id: @quick_draw, client_cast_id: 5, confirm_cast: true}
      {c, actions} = Caster.cast(c, press, unit, 1_500)
      assert [{:to_caster, :server_spell_cast_result, _}] = actions
      refute Enum.any?(Map.values(c.pending), &(&1.spell4.base_spell_id == @quick_draw))
      assert %{kind: :charge} = c.thresholds[34718]

      # A held key's resend of it (continuous casting, no client object): nothing.
      assert {^c, []} = Caster.cast(c, %{spell4_base_id: @quick_draw}, unit, 1_600)

      # Let go: the charge fires, and Quick Draw casts again.
      {c, _} = Caster.release(c, @charged_shot, unit, 2_000)
      assert c.thresholds == %{}
      {_c, actions} = Caster.cast(c, press, unit, 2_300)
      assert {:to_caster, :server_spell_confirm_cast, _} = List.keyfind(actions, :to_caster, 0)
    end

    @vitality_burst 23_479
    @rapid_fire_base 21_056

    test "other ChargeRelease and RapidTap openers are also refused during a hold" do
      unit = player(7, %{15 => 100.0})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)

      for {base, spell4, kind} <- [
            {@vitality_burst, 39_132, :charge},
            {@rapid_fire_base, 35_356, :tap}
          ] do
        press = %{spell4_base_id: base, client_cast_id: 6}
        refusal = cast_result(6, spell4, Caster.cast_results().spell_already_casting)

        assert {^c, [{:to_caster, :server_spell_cast_result, ^refusal}]} =
                 Caster.cast(c, press, unit, 1_500)

        {released, _} = Caster.release(c, @charged_shot, unit, 1_500)
        {next, _} = Caster.cast(released, press, unit, 1_550)
        assert %{kind: ^kind} = next.thresholds[spell4]
      end
    end

    test "an already-open RapidTap cannot advance during another ability's hold" do
      unit = player(7, %{})
      press = %{spell4_base_id: @rapid_fire_base, client_cast_id: 6}
      {c, _} = Caster.cast(Caster.new(), press, unit, 0)
      assert %{kind: :tap, index: 0} = c.thresholds[35_356]
      {c, _} = Caster.cast(c, %{spell4_base_id: @charged_shot}, unit, 1_500)
      assert %{kind: :charge} = c.thresholds[34718]

      refusal = cast_result(6, 35_356, Caster.cast_results().spell_already_casting)

      assert {^c, [{:to_caster, :server_spell_cast_result, ^refusal}]} =
               Caster.cast(c, press, unit, 3_000)
    end

    test "an old charge timer cannot affect another ability held after release" do
      unit = player(7, %{15 => 100.0})
      press = %{spell4_base_id: @charged_shot, client_cast_id: 5}
      {c, _} = Caster.cast(Caster.new(), press, unit, 0)
      {c, _} = Caster.threshold_expired(c, 34718, unit, 1_000)
      {c, _} = Caster.release(c, @charged_shot, unit, 1_500)
      {c, _} = Caster.cast(c, %{spell4_base_id: @vitality_burst}, unit, 1_550)
      assert %{kind: :charge} = c.thresholds[39_132]

      refusal = cast_result(5, 34718, Caster.cast_results().spell_already_casting)

      assert {^c, [{:to_caster, :server_spell_cast_result, ^refusal}]} =
               Caster.cast(c, press, unit, 1_650)

      assert stage_casts(c, 34718) == [34722]
      assert {^c, []} = Caster.threshold_expired(c, 34718, unit, 2_400)
      assert Map.keys(c.thresholds) == [39_132]
    end

    test "the zone's repeat of another held key while it charges is refused, quietly, and the charge goes on" do
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)

      # Quick Draw's key held down since before the charge (hold to cast, `Zone.Instance`
      # `:held_cast`): the repeat carries the press's client id and `held_resend`. The only
      # action is the cast result, which the zone drops from a repeat, so the player sees nothing.
      repeat = %{spell4_base_id: @quick_draw, client_cast_id: 5, held_resend: true}
      {c2, actions} = Caster.cast(c, repeat, unit, 1_500)
      assert [{:to_caster, :server_spell_cast_result, _}] = actions
      refute Enum.any?(Map.values(c2.pending), &(&1.spell4.base_spell_id == @quick_draw))
      assert c2.queued == %{}
      assert %{kind: :charge} = c2.thresholds[34718]

      # The repeat of Charged Shot's own held key still just keeps it charging.
      {c3, actions} = Caster.cast(c2, %{spell4_base_id: @charged_shot, client_cast_id: 3, held_resend: true}, unit, 1_600)
      assert actions == []
      assert %{kind: :charge} = c3.thresholds[34718]
    end

    test "a surged press spends its first stage's Spell Power and releases its stage" do
      # Spell Surge's buff (47439) and 100 Spell Power (vital 19, Resource4).
      unit = player(7, %{9 => 100.0}) |> Map.put(:auras, [47439])

      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      Enum.each(actions, &check/1)
      # 20684's surged version is 34719; its first row (129) costs 25 Spell Power.
      assert %{kind: :charge, index: 0, spell4: %{id: 34719}} = c.thresholds[34719]
      assert {:modify_vital, unit.guid, 19, -25} in actions

      # The release names the bar's base (20684), not the surged spell's (20685).
      {c, actions} = Caster.release(c, @charged_shot, unit, 100)
      Enum.each(actions, &check/1)
      # Released at once, the first stage fires: row 129's spell.
      assert stage_casts(c, 34719) == [79679]
    end

    test "a surged press without the Spell Power is refused and opens no window" do
      unit = player(7, %{9 => 10.0}) |> Map.put(:auras, [47439])

      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      assert [{:to_caster, :server_spell_cast_result, _}] = actions
      assert c.thresholds == %{}
    end

    test "losing Spell Surge during a hold does not start a second Charged Shot" do
      press = %{spell4_base_id: @charged_shot}
      surged = player(7, %{9 => 40.0}) |> Map.put(:auras, [47439])
      {caster, actions} = Caster.cast(Caster.new(), press, surged, 0)
      assert Map.keys(caster.thresholds) == [34719]

      unit = Enum.reduce(actions, surged, &apply_vital(&2, &1))
      assert unit.vitals[9] == 15.0
      # Below the persistence gate, the next press would select normal Charged Shot.
      unit = Map.put(unit, :auras, [])
      {caster, _} = Caster.threshold_expired(caster, 34719, unit, 600)
      {caster, _} = Caster.threshold_expired(caster, 34719, unit, 1_400)
      assert %{index: 2} = caster.thresholds[34719]

      repeat = Map.put(press, :held_resend, true)
      assert {^caster, []} = Caster.cast(caster, repeat, unit, 1_500)

      assert {^caster, []} = Caster.cast(caster, press, unit, 1_550)
      {caster, _} = Caster.release(caster, @charged_shot, unit, 1_650)
      assert stage_casts(caster, 34719) == [34767]
      assert caster.thresholds == %{}
    end

    @sustain 27504
    @surged_sustain 43398

    defp hold_surged_sustain(focus, focus_modifier) do
      unit = player(7, %{9 => 100.0, 15 => focus}) |> Map.put(:auras, [47439])
      unit = put_in(unit.properties[135], focus_modifier)
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @sustain}, unit, 0)
      [{:schedule, delay, root}] = for({:schedule, _, _} = a <- actions, do: a)
      unit = Enum.reduce(actions, unit, &apply_vital(&2, &1))
      {c, actions} = Caster.execute(c, root, unit, delay, world([]))
      unit = Enum.reduce(actions, unit, &apply_vital(&2, &1))

      assert %{kind: :charge, index: 0} = c.thresholds[@surged_sustain]
      assert unit.vitals[9] == 75.0
      {c, unit}
    end

    test "surged Sustain releases the last shown stage even if Focus regenerates after a refused stage" do
      {c, unit} = hold_surged_sustain(88.0, 1.0)
      assert unit.vitals[15] == 33.0
      assert {^c, []} = Caster.threshold_expired(c, @surged_sustain, unit, 900)
      assert %{index: 0} = c.thresholds[@surged_sustain]

      unit = put_in(unit.vitals[15], 34.0)
      for {c, actions} <- [
            Caster.release(c, @sustain, unit, 1_000),
            Caster.threshold_expired(c, @surged_sustain, unit, 7_500)
          ] do
        assert stage_casts(c, @surged_sustain) == [43400]
        refute Enum.any?(actions, &match?({:modify_vital, _, 15, _}, &1))
        refute Enum.any?(actions, &match?({:to_caster, :server_spell_threshold_update, _}, &1))
        assert c.thresholds == %{}
      end
    end

    test "a stage reached after key-up is not charged or shown" do
      {c, unit} = hold_surged_sustain(89.0, 1.0)
      {c, actions} = Caster.release(c, @sustain, unit, 850)
      assert stage_casts(c, @surged_sustain) == [43400]
      refute Enum.any?(actions, &match?({:modify_vital, _, 15, _}, &1))
      refute Enum.any?(actions, &match?({:to_caster, :server_spell_threshold_update, _}, &1))
      assert {^c, []} = Caster.threshold_expired(c, @surged_sustain, unit, 900)
    end

    test "repeating a held Sustain does not charge the same stage twice" do
      {c, unit} = hold_surged_sustain(89.0, 1.0)
      {c, actions} = Caster.threshold_expired(c, @surged_sustain, unit, 900)
      assert %{index: 1} = c.thresholds[@surged_sustain]
      assert {:modify_vital, unit.guid, 15, -34} in actions
      assert {:to_caster, :server_spell_threshold_update, _} = List.keyfind(actions, :to_caster, 0)

      unit = Enum.reduce(actions, unit, &apply_vital(&2, &1))
      assert {^c, []} = Caster.cast(c, %{spell4_base_id: @sustain}, unit, 950)
      assert {^c, []} = Caster.threshold_expired(c, @surged_sustain, unit, 1_050)
    end

    test "surged Sustain pays the second-stage Focus cost, including its Focus modifier" do
      for {starting_focus, factor} <- [{89.0, 1.0}, {86.0, 0.96}] do
        {c, unit} = hold_surged_sustain(starting_focus, factor)
        # Sustain's innate cost is rounded, unlike the later threshold cost.
        assert_in_delta unit.vitals[15], starting_focus - round(55 * factor), 0.0001

        {c, actions} = Caster.threshold_expired(c, @surged_sustain, unit, 900)
        assert %{index: 1} = c.thresholds[@surged_sustain]

        assert [{:modify_vital, _, 15, spent}] =
                 for({:modify_vital, _, _, _} = a <- actions, do: a)

        assert_in_delta spent, -34 * factor, 0.0001

        assert {:to_caster, :server_spell_threshold_update, _} =
                 List.keyfind(actions, :to_caster, 0)

        unit = Enum.reduce(actions, unit, &apply_vital(&2, &1))
        {c, actions} = Caster.release(c, @sustain, unit, 950)
        assert stage_casts(c, @surged_sustain) == [43401]
        refute Enum.any?(actions, &match?({:modify_vital, _, 15, _}, &1))
      end
    end

    test "a delayed stage timer cannot pay two overdue stages from the same Focus" do
      unit = player(7, %{15 => 30.0})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)

      # Model two payable threshold rows crossing their deadlines in one timer delivery.
      [initial, second, third] = c.thresholds[34718].rows
      cost = %{vitalEnumCostType00: 15, vitalCostValue00: 20}

      c =
        put_in(c.thresholds[34718].rows, [
          initial,
          Map.merge(second, cost),
          Map.merge(third, cost)
        ])

      {c, actions} = Caster.threshold_expired(c, 34718, unit, 2_500)
      assert %{index: 1} = c.thresholds[34718]
      assert [{:modify_vital, _, 15, -20}] = for({:modify_vital, _, _, _} = a <- actions, do: a)

      unit = Enum.reduce(actions, unit, &apply_vital(&2, &1))
      {c, actions} = Caster.release(c, @charged_shot, unit, 2_550)
      assert stage_casts(c, 34718) == [34722]
      refute Enum.any?(actions, &match?({:modify_vital, _, 15, _}, &1))
    end

    test "the window's close ends the root's until-removed aura, so the root cast finishes" do
      # 34718's one effect is an until-removed Fluff on the caster (flag 0x2,
      # no duration): it lasts while the charge does, not after.
      unit = player(7, %{})
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, actions} = execute_scheduled(c, actions, unit, world([]))
      assert [{guid, {:apply_aura, guid, aura}}] = for({:apply_aura, g, _} = a <- actions, do: {g, a})
      assert guid == unit.guid
      [{root, %{held: true, aura_targets: [^guid]}}] = Map.to_list(c.finishing)

      # While charging, the aura holds the Finish.
      {c, [{:schedule_finish, _, ^root}]} = Caster.finish_due(c, root, fn _ -> :indefinite end, 100)

      {c, actions} = Caster.release(c, @charged_shot, unit, 100)
      assert {:remove_auras, unit.guid, {:cast_id, root}, :removed, []} in actions
      assert {:schedule_finish, 0, root} in actions
      assert aura.cast_id == root

      # With the aura gone, the root cast finishes.
      {_c, actions} = Caster.finish_due(c, root, fn _ -> :none end, 300)
      assert Enum.any?(actions, &match?({:to_all, :server_spell_finish, _}, &1))
    end

    test "release before the root executes cleans up the late charge aura and finishes" do
      unit = player(7, %{})
      {c, press} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      assert {:schedule, _, root} = List.keyfind(press, :schedule, 0)
      {c, _release} = Caster.release(c, @charged_shot, unit, 0)
      assert stage_casts(c, 34718) == [34720]

      {c, actions} = execute_scheduled(c, press, unit, world([]))
      guid = unit.guid

      assert [
               {:apply_aura, ^guid, %{cast_id: ^root}},
               {:remove_auras, ^guid, {:cast_id, ^root}, :removed, []}
             ] = Enum.filter(actions, &(elem(&1, 0) in [:apply_aura, :remove_auras]))

      assert {:schedule_finish, delay, ^root} = List.keyfind(actions, :schedule_finish, 0)
      {c, actions} = Caster.finish_due(c, root, fn _ -> :none end, delay)
      assert [{:to_all, :server_spell_finish, _}] = actions
      refute Map.has_key?(c.finishing, root)
    end

    test "released at once, C1 fires and its ModifySpellCooldown clears the cooldown" do
      target = creature(1, ahead(10.0))
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, actions} = Caster.release(c, @charged_shot, unit, 100)
      assert stage_casts(c, 34718) == [34720]
      [{:schedule, delay, id}] = for {:schedule, _, _} = a <- actions, do: a

      {c, actions} = Caster.execute(c, id, unit, 100 + delay, world([target]))
      Enum.each(actions, &check/1)
      assert c.cooldowns == %{}

      assert c.shared_cooldowns == %{}
      assert [cooldown_start(34718, 0), cooldown_start(34718, 0, 133)] ==
               for({_, :server_spell_cooldown_start, bin} <- actions, do: bin)
    end

    # Spell Surge's buff (47439) and 100 Spell Power: 34719, stages 79679
    # (C1), 34766 (after 600 ms), 34767 (after 800 ms more).
    defp surged_release(charge_ms) do
      target = creature(1, ahead(10.0))
      unit = player(7, %{9 => 100.0}) |> Map.put(:auras, [47439])
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot}, unit, 0)
      {c, _} = if charge_ms >= 600, do: Caster.threshold_expired(c, 34719, unit, 600), else: {c, []}
      {c, actions} = Caster.release(c, @charged_shot, unit, charge_ms)
      at = charge_ms
      assert c.cooldowns[34719] == at + 10_000
      [{:schedule, delay, id}] = for {:schedule, _, _} = a <- actions, do: a
      [stage] = stage_casts(c, 34719)
      {c, actions} = Caster.execute(c, id, unit, at + delay, world([target]))
      Enum.each(actions, &check/1)
      {stage, c, actions, at + delay}
    end

    test "surged, released at once, C1's ModifySpellCooldown (mode 3, 0 ms) clears the cooldown" do
      {stage, c, actions, _now} = surged_release(100)
      assert stage == 79679
      assert c.cooldowns == %{}
      assert c.shared_cooldowns == %{}

      # The pressed 34718's icon and shared group clear with the surged 34719.
      expected = [cooldown_start(34719, 0), cooldown_start(34718, 0), cooldown_start(34719, 0, 133)]
      updates = for {_, :server_spell_cooldown_start, bin} <- actions, do: bin
      assert Enum.sort(updates) == Enum.sort(expected)
    end

    test "surged, released at the second stage, its ModifySpellCooldown sets 4 s, after the Go" do
      {stage, c, actions, now} = surged_release(700)
      assert stage == 34766
      assert c.cooldowns == %{34719 => now + 4_000, 34718 => now + 4_000}
      assert c.shared_cooldowns == %{133 => {34719, now + 4_000}}

      # The client applies the effect itself when the Go lists it: the new
      # cooldown follows the Go, so it is what the client ends with.
      ops = for a <- actions, tuple_size(a) == 3, is_binary(elem(a, 2)), do: elem(a, 1)
      go = Enum.find_index(ops, &(&1 == :server_spell_go))
      start = Enum.find_index(ops, &(&1 == :server_spell_cooldown_start))
      assert go < start
      updates = for {_, :server_spell_cooldown_start, bin} <- actions, do: bin
      assert cooldown_start(34719, 4_000) in updates
      assert cooldown_start(34718, 4_000) in updates
      assert cooldown_start(34719, 4_000, 133) in updates
    end

    test "a tier-2 Charged Shot's cooldown is cleared by its own C1 (selector 0 names the Spell4Base)" do
      target = creature(1, ahead(10.0))
      unit = player(7, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot, tier: 2}, unit, 0)
      {c, actions} = Caster.release(c, @charged_shot, unit, 100)
      assert c.cooldowns == %{48940 => 10_100}
      assert stage_casts(c, 48940) == [48958]
      [{:schedule, delay, id}] = for {:schedule, _, _} = a <- actions, do: a

      {c, actions} = Caster.execute(c, id, unit, 100 + delay, world([target]))
      Enum.each(actions, &check/1)
      assert c.cooldowns == %{}
      assert c.shared_cooldowns == %{}
      assert [cooldown_start(48940, 0), cooldown_start(48940, 0, 133)] ==
               for({_, :server_spell_cooldown_start, bin} <- actions, do: bin)
    end
  end

  describe "Rapid Fire shared cooldowns" do
    @rapid_fire %{spell4_base_id: 21_056, tier: 3}
    @surged_rapid_fire 76_850
    @rapid_fire_group 212

    test "an executed first surged shot still suppresses group 212 when the tap window expires" do
      unit = %{player(7, %{9 => 100.0}) | auras: [47_439]}
      unrelated = %{229 => {32_943, 20_000}}
      caster = Caster.with_shared_cooldowns(Caster.new(), unrelated, 0)
      {caster, _, _} = run(caster, @rapid_fire, unit, 0, world([]))
      assert %{kind: :tap} = caster.thresholds[@surged_rapid_fire]

      {caster, actions} = Caster.threshold_expired(caster, @surged_rapid_fire, unit, 7_000)
      assert [{:to_caster, :server_spell_threshold_clear, _} | _] = actions
      assert caster.shared_cooldowns == unrelated
      refute Enum.any?(actions, &match?({:to_caster, :server_spell_cooldown_start, _}, &1))

      for auras <- [[], [47_439]] do
        {_, actions} = Caster.cast(caster, @rapid_fire, %{unit | auras: auras}, 7_000)
        assert Enum.any?(actions, &match?({:schedule, _, _}, &1))
      end
    end

    test "a normal chain after a surged one starts its cooldown: its first tap takes the surged reset off" do
      unit = player(7, %{9 => 100.0})
      surged_taps = [{0, @surged_rapid_fire}, {1_000, 76_860}, {2_500, 76_877}]
      {caster, unit} = rapid_fire_chain(Caster.new(), unit, [47_439], surged_taps)

      # The last surged shot holds cooldown 212 at zero through 10.5 s, and the normal chain closes before
      # that. Its first tap (row 227674) removes spell group 708, the surged taps: both timers start (#3995).
      normal_taps = [{6_500, 51_392}, {7_500, 51_401}, {8_500, 51_420}]
      {normal, normal_unit} = rapid_fire_chain(caster, unit, [], normal_taps)
      assert normal.cooldowns[51_392] == 13_500
      assert normal.shared_cooldowns[@rapid_fire_group] == {51_392, 13_500}
      {_, actions} = Caster.cast(normal, @rapid_fire, %{normal_unit | auras: []}, 9_750)
      refute Enum.any?(actions, &match?({:schedule, _, _}, &1))

      # So does one that closes at the reset's end.
      late_taps = [{8_500, 51_392}, {9_500, 51_401}, {10_500, 51_420}]
      {late, _} = rapid_fire_chain(caster, unit, [], late_taps)
      assert late.cooldowns[51_392] == 15_500
      assert late.shared_cooldowns[@rapid_fire_group] == {51_392, 15_500}

      # Chill belongs to group 160, so neither of its timers is suppressed.
      {chill, _, actions} = run(caster, %{spell4_id: 43_609}, %{unit | auras: []}, 4_000, world([]))
      assert {at, {:spell_success, 43_609, _}} =
               Enum.find(actions, &match?({_, {:spell_success, 43_609, _}}, &1))

      assert chill.cooldowns[43_609] == at + 7_000
      assert chill.shared_cooldowns[160] == {43_609, at + 7_000}
    end

    defp rapid_fire_chain(caster, unit, auras, taps) do
      {caster, unit} =
        Enum.reduce(taps, {caster, unit}, fn {at, spell4}, {caster, unit} ->
          {caster, unit, actions} = run(caster, @rapid_fire, %{unit | auras: auras}, at, world([]))
          assert Enum.any?(actions, &match?({^at, {:spell_success, ^spell4, _}}, &1))
          {caster, unit}
        end)

      assert caster.thresholds == %{}
      {caster, unit}
    end

    test "opening a surged window without executing the shot does not suppress group 212" do
      unit = %{player(7, %{9 => 100.0}) | auras: [47_439]}
      {caster, _} = Caster.cast(Caster.new(), @rapid_fire, unit, 0)
      assert %{kind: :tap} = caster.thresholds[@surged_rapid_fire]

      {caster, _} = Caster.threshold_expired(caster, @surged_rapid_fire, unit, 7_000)
      assert caster.shared_cooldowns == %{@rapid_fire_group => {@surged_rapid_fire, 12_000}}
    end

    test "normal Rapid Fire and a late timeout after the surged reset expires still start group 212" do
      for {auras, spell4, at} <- [{[], 51_392, 7_000}, {[47_439], @surged_rapid_fire, 8_500}] do
        unit = %{player(7, %{9 => 100.0}) | auras: auras}
        {caster, _, _} = run(Caster.new(), @rapid_fire, unit, 0, world([]))

        {caster, actions} = Caster.threshold_expired(caster, spell4, unit, at)
        assert caster.shared_cooldowns == %{@rapid_fire_group => {spell4, at + 5_000}}
        starts = for {:to_caster, :server_spell_cooldown_start, bin} <- actions, do: bin
        assert cooldown_start(spell4, 5_000, @rapid_fire_group) in starts
      end
    end
  end

  describe "ModifySpellCooldown selectors (dataBits00) and modes (dataBits02)" do
    # The developers' test spells: 29212 "Spell with a long cooldown" (60 s,
    # spell group 219); 29213 "Reduces Spell Group by 50%" (selector 2, mode
    # 1, 0.5); 29214 "Reduces 29212 by 30 seconds" (1, 2, -30000); 29215
    # "Sets 29212 to 5s" (1, 3, 5000).
    @long_cooldown 29212

    defp modify(cooldowns, spell4_id, now) do
      unit = player(7, %{})
      caster = Caster.with_cooldowns(Caster.new(), cooldowns, 0)
      {c, _unit, timed} = run(caster, %{spell4_id: spell4_id}, unit, now, world([]))
      starts = for {_t, {_, :server_spell_cooldown_start, bin}} <- timed, do: bin
      {c.cooldowns, starts}
    end

    test "selector 1 (a Spell4), mode 2 adds ms to the remaining cooldown" do
      {cooldowns, starts} = modify(%{@long_cooldown => 60_000, 34718 => 10_000}, 29214, 1_000)
      assert cooldowns == %{@long_cooldown => 30_000, 34718 => 10_000}
      assert starts == [cooldown_start(@long_cooldown, 29_000)]
    end

    test "selector 1, mode 3 sets the remaining cooldown" do
      {cooldowns, _} = modify(%{@long_cooldown => 60_000}, 29215, 1_000)
      assert cooldowns == %{@long_cooldown => 6_000}
    end

    test "selector 1 leaves a cooldown that isn't running" do
      assert {%{}, []} = modify(%{}, 29215, 1_000)
    end

    test "selector 2 (a spell group), mode 1 multiplies the remaining cooldown" do
      {cooldowns, _} = modify(%{@long_cooldown => 60_000, 34718 => 10_000}, 29213, 20_000)
      assert cooldowns == %{@long_cooldown => 40_000, 34718 => 10_000}
    end

    test "selector 3 (a shared cooldown id), mode 2: Runes of Protection takes 1 s off cooldown 165" do
      # 70250's row 177900: selector 3, cooldown 165, -1000 ms; 39092 lists
      # spellCoolDownId00 165, 29212 doesn't.
      {cooldowns, _} = modify(%{39092 => 18_000, @long_cooldown => 60_000}, 70250, 2_000)
      assert cooldowns == %{39092 => 17_000, @long_cooldown => 60_000}
    end
  end

  describe "ability charges" do
    # Concentrated Blade (Esper, level 4), 44641: two charges, 12 s recharge.
    @concentrated_blade 28756

    test "each cast uses a charge (ServerSpellAbilityCharges); at 0, SpellNoCharges; the timer brings one back" do
      unit = player(3, %{})
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @concentrated_blade}, unit, 0)
      Enum.each(actions, &check/1)

      assert {:schedule_recharge, 12_000, @concentrated_blade, recharge_ref} =
               List.keyfind(actions, :schedule_recharge, 0)

      assert is_reference(recharge_ref)
      assert Caster.charges_left(c, %{base_spell_id: @concentrated_blade, ability_charge_count: 2}) == 1

      {c, actions} = Caster.cast(c, %{spell4_base_id: @concentrated_blade}, unit, 2_000)
      refute List.keyfind(actions, :schedule_recharge, 0)
      assert :server_spell_ability_charges in for(a <- actions, tuple_size(a) == 3, do: elem(a, 1))

      {c, actions} =
        Caster.cast(c, %{spell4_base_id: @concentrated_blade, client_cast_id: 4}, unit, 4_000)

      assert [{:to_caster, :server_spell_cast_result, bin}] = actions
      assert bin == cast_result(4, 44641, 0xB6)

      {c, actions} = Caster.recharge(c, @concentrated_blade, 12_000)
      Enum.each(actions, &check/1)

      assert {:schedule_recharge, 12_000, @concentrated_blade, next_ref} =
               List.keyfind(actions, :schedule_recharge, 0)

      assert is_reference(next_ref) and next_ref != recharge_ref
      {c, actions} = Caster.recharge(c, @concentrated_blade, 24_000)
      refute List.keyfind(actions, :schedule_recharge, 0)
      assert Caster.charges_left(c, %{base_spell_id: @concentrated_blade, ability_charge_count: 2}) == 2
    end

    # Punish (Stalker, level 5), Spell4Base 32336, tier 1 Spell4 48584: two charges, 15 s recharge.
    # Impale proxies "Punish - Fluff" (70775), whose row 180712 is a ModifySpellCooldown of
    # Spell4Base 32336, mode 2, -1500 ms. The client applies it to Punish's running charge recharge
    # timer as well as to cooldowns (WildStar64.exe 0x1405a7380), so its recharge bar fills 1.5 s
    # sooner for each Impale; the server's charge must come back at the same moment.
    @punish 32336
    @punish_rank %{id: 48584, base_spell_id: @punish, ability_charge_count: 2}

    test "a ModifySpellCooldown shortens Punish's running charge recharge, as the client's bar does" do
      # Fail both 50% bonus rows (231992 and 231993) to isolate the guaranteed reduction.
      unit = Map.put(player(5, %{}), :random_roll, 100)
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @punish}, unit, 0)
      assert {:schedule_recharge, 15_000, @punish, original} =
               List.keyfind(actions, :schedule_recharge, 0)

      assert is_reference(original)
      assert Caster.charges_left(c, @punish_rank) == 1

      # Impale's 70775 lands at 5 s: 10 s were left, 8.5 s are.
      {c, _unit, timed} = run(c, %{spell4_id: 70775}, unit, 5_000, world([]))

      assert [{5_000, {:schedule_recharge, 8_500, @punish, replacement}}] =
               for({_, {:schedule_recharge, _, _, _}} = timer <- timed, do: timer)

      assert is_reference(replacement) and replacement != original
      assert %{due_at: 13_500, recharge_ref: ^replacement} = c.charges[@punish]
      assert {^c, []} = Caster.recharge(c, @punish, 13_499)

      # The charge is back at 13.5 s, when the client's bar is full.
      {c, actions} = Caster.recharge(c, @punish, 13_500)
      Enum.each(actions, &check/1)
      assert Caster.charges_left(c, @punish_rank) == 2
      refute List.keyfind(actions, :schedule_recharge, 0)

      # The first timer, still due at 15 s, gives nothing more.
      assert {_c, []} = Caster.recharge(c, @punish, 15_000)
    end

    test "a stale recharge timer does not cut short the next charge's recharge" do
      unit = player(5, %{})
      {c, _} = Caster.cast(Caster.new(), %{spell4_base_id: @punish}, unit, 0)
      {c, _unit, _timed} = run(c, %{spell4_id: 70775}, unit, 5_000, world([]))
      {c, _} = Caster.recharge(c, @punish, 13_500)

      # A charge spent again at 14 s: its recharge is due at 29 s.
      {c, _} = Caster.cast(c, %{spell4_base_id: @punish}, unit, 14_000)
      assert Caster.charges_left(c, @punish_rank) == 1

      # The first, superseded timer fires at 15 s: no charge.
      {c, actions} = Caster.recharge(c, @punish, 15_000)
      assert actions == []
      assert Caster.charges_left(c, @punish_rank) == 1

      {c, _} = Caster.recharge(c, @punish, 29_000)
      assert Caster.charges_left(c, @punish_rank) == 2
    end
  end

  describe "costs" do
    # Mind Burst (Esper, level 1), 32809: 1 Psi Point and up to 4 more; damage
    # rows 61993..61997 for 1..5 Psi Points.
    @mind_burst 19019

    test "Mind Burst spends every Psi Point (up to 5) and hits with the matching row" do
      target = creature(1, ahead(5.0))
      unit = player(3, %{6 => 3.0})

      {_c, unit, timed} =
        run(Caster.new(), %{spell4_base_id: @mind_burst, target_id: target.guid}, unit, 0, world([target]))

      assert vital_changes(timed) == [{6, -3}]
      assert unit.vitals[6] == 0.0
      # One damage row, 61995 (3 Psi Points), hitting once per telegraph the
      # target is in; 61995 at 100% variance is 0.7788 AP + 41.54 per level.
      amounts = for {_t, {:damage, _, amount, _}} <- timed, do: amount
      assert amounts != [] and Enum.uniq(amounts) |> length() == 1

      {_c, _unit, five} =
        run(Caster.new(), %{spell4_base_id: @mind_burst}, player(3, %{6 => 5.0}), 0, world([target]))

      assert vital_changes(five) == [{6, -5}]
      [five_amount | _] = for {_t, {:damage, _, amount, _}} <- five, do: amount
      assert five_amount > hd(amounts)
    end

    # Bolt Caster (Engineer), 34836: three phases, one bolt each, 25 Volatility; no phase is
    # marked as paying (SpellPhase.phaseFlags 0x80), so the cast pays once (report 771).
    @bolt_caster 20763
    # Runic Healing (Spellslinger), 38507: four phases, each marked 0x80, each a heal, 16 Focus.
    @runic_healing 23012

    test "Bolt Caster pays 25 Volatility once for its three bolts" do
      target = creature(1, ahead(5.0))
      unit = player(2, %{6 => 100.0})
      request = %{spell4_base_id: @bolt_caster, target_id: target.guid}

      {_c, unit, timed} = run(Caster.new(), request, unit, 0, world([target]))

      assert Enum.reject(go_phases(timed), &(&1 == -1)) == [0, 1, 2]
      assert vital_changes(timed) == [{6, -25}]
      assert unit.vitals[6] == 75.0
    end

    test "Runic Healing pays 16 Focus in each of its four marked phases" do
      unit = player(7, %{15 => 1000.0})
      request = %{spell4_base_id: @runic_healing}

      {_c, _unit, timed} = run(Caster.new(), request, unit, 0, world([]))

      assert Enum.reject(go_phases(timed), &(&1 == -1)) == [0, 1, 2, 3]
      assert vital_changes(timed) == List.duplicate({15, -16}, 4)
    end

    test "the phases that pay are the marked ones; none marked means the first" do
      alias BezgelorWorld.Spell.CastMethod
      # Wild Barrage when surged (34773): eleven phases, only the first marked (report 642).
      assert CastMethod.cost_phases(%{id: 34_773}) == [0]
      assert CastMethod.cost_phases(%{id: 38_507}) == [0, 1, 2, 3]
      # Impale (Stalker, 38779): its second phase only.
      assert CastMethod.cost_phases(%{id: 38_779}) == [1]
      assert CastMethod.cost_phases(%{id: 34_836}) == :first
    end

    test "costs a resource the caster lacks: CasterVitalCost for its slot" do
      {_c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @mind_burst, client_cast_id: 2}, player(3, %{}), 0)
      assert [{:to_caster, :server_spell_cast_result, bin}] = actions
      assert bin == cast_result(2, 32809, 0x33)
    end
  end

  describe "support effects" do
    # Mind Over Body (Esper, level 6), 32820: 1250 ms cast, 22 Focus, heals
    # its target ("yourself or an ally") and grants a Psi Point.
    @mind_over_body 19030
    # Gate (Spellslinger, level 1), 34355: ForcedMove 20 m.
    @gate 20325
    # Phantasmal Armor (Esper, level 6), 32823: absorb on "yourself or an ally".
    @phantasmal_armor 19033

    test "Mind Over Body heals the caster when an enemy is targeted, and costs 22 Focus" do
      enemy = creature(1, ahead(5.0))
      unit = player(3, %{15 => 1000.0})

      {_c, _unit, timed} =
        run(Caster.new(), %{spell4_base_id: @mind_over_body, target_id: enemy.guid}, unit, 0, world([enemy]))

      assert {15, -22} in vital_changes(timed)
      assert [{guid, amount}] = for {_t, {:heal, g, a}} <- timed, do: {g, a}
      assert guid == unit.guid and amount > 0 and amount <= 300
      # The heal's result rides in the ServerSpellGo (the client logs it from there).
      assert count(timed, :server_combat_log) == 0
      assert count(timed, :server_spell_go) >= 1
    end

    # Blade-Wind's opening 63171 ("Static Barrier - MOO", Spell4Base 41319, target mechanic 4: "yourself or an
    # ally"; CCStateSet 9 for 8.5 s on the primary target). Lightning Strike's proxy 63331 casts it at each unit its
    # circle hits (Proxy row 158986, targetFlags 4). A cast the server aims at a unit is for that unit: aimed at a foe,
    # it does not fall back to its caster as a player's press of such a spell does (Mind Over Body, above).
    test "a server's cast of a 'yourself or an ally' spell at a foe does not land on its caster" do
      boss = creature(1, @pos)
      foe = %{player(1, %{}) | guid: 0x2000_0002, position: ahead(3.0)}
      ally = creature(2, ahead(3.0))
      w = world([boss, foe, ally])

      opening_on = fn request ->
        {_c, _unit, timed} = run(Caster.new(), Map.put(request, :user_initiated, false), boss, 0, w)
        for {_t, {:apply_aura, guid, %{spell4_id: 63_171}}} <- timed, uniq: true, do: guid
      end

      assert opening_on.(%{spell4_id: 63_171, target_id: foe.guid}) == []
      # Lightning Strike's NPC proxy at the player under the strike: still nothing on Blade-Wind.
      assert opening_on.(%{spell4_id: 63_331, target_id: foe.guid, target_position: foe.position}) == []
      # Aimed at an ally, at the caster itself (the Channeler's own cast) or at no unit, it lands as before.
      assert opening_on.(%{spell4_id: 63_171, target_id: ally.guid}) == [ally.guid]
      assert opening_on.(%{spell4_id: 63_171, target_id: boss.guid}) == [boss.guid]
      assert opening_on.(%{spell4_id: 63_171}) == [boss.guid]
    end

    test "Gate moves the caster 20 m along its facing" do
      unit = player(7, %{})
      {_c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @gate}, unit, 0, world([]))
      assert [{guid, {x, y, z}}] = for {_t, {:forced_move, g, p}} <- timed, do: {g, p}
      assert guid == unit.guid
      {px, py, pz} = @pos
      assert_in_delta :math.sqrt((x - px) ** 2 + (z - pz) ** 2), 20.0, 0.01
      assert y == py
    end

    # Its Stun (Proxy 30436, delayTime 140) lands on the path before the blink (ForcedMove, 200):
    # the move waits for its own delay (bez-h1e7).
    test "Gate stuns the enemy on its path, then blinks 60 ms later" do
      enemy = creature(1, ahead(5.0))
      unit = player(7, %{})
      {_c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @gate, target_id: enemy.guid}, unit, 0, world([enemy]))
      assert [{stun_at, 0}] = for {t, {:apply_aura, g, %{spell4_id: 30_436} = a}} <- timed, g == enemy.guid, do: {t, a.cc_state}
      assert [move_at] = for {t, {:forced_move, g, _}} <- timed, g == unit.guid, do: t
      assert {stun_at, move_at} == {140, 200}
    end

    # The client makes the dash itself the moment Gate goes off and sends its new position, so by the
    # time the stun proxy (30436, 140 ms) is placed the caster's position is already the landing point
    # (the ForcedMove is only 200 ms in the table). The stun is the path's, from where Gate was cast.
    @gate_stun 30_436

    # Gate cast at `@pos`; the proxy's request as the zone holds it for its 140 ms wait.
    defp gate_proxy(unit, world) do
      {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @gate}, unit, 0)
      {c, acts} = execute_scheduled(c, actions, unit, world)
      {c, for({:delayed_cast, 140, %{spell4_id: @gate_stun} = request} <- acts, do: request)}
    end

    # Reports the caster at `at` in one step, casts the proxy, runs it and lists who it stunned.
    defp gate_stunned(request, c, unit, at, world) do
      moved = %{unit | position: at}
      {c, []} = Caster.moved(c, unit.guid, {100, unit.position, at})
      {c, actions} = Caster.cast(c, request, moved, 140)
      {_c, acts} = execute_scheduled(c, actions, moved, world)
      for {:apply_aura, g, %{spell4_id: @gate_stun}} <- actions ++ acts, do: g
    end

    test "Gate's stun proxy stuns the enemy on the path the caster crossed, not those ahead of the landing point" do
      on_path = creature(1, ahead(5.0))
      beyond = creature(2, Telegraph.point_for_telegraph(ahead(20.0), @yaw + :math.pi() / 2, 5.0))
      unit = player(7, %{})
      world = world([on_path, beyond])
      {c, [request]} = gate_proxy(unit, world)

      assert gate_stunned(request, c, unit, ahead(20.0), world) == [on_path.guid]
    end

    test "Gate's stun proxy keeps the whole path for a caster the client has not moved yet" do
      on_path = creature(1, ahead(5.0))
      unit = player(7, %{})
      world = world([on_path])
      {c, [request]} = gate_proxy(unit, world)

      assert gate_stunned(request, c, unit, @pos, world) == [on_path.guid]
    end

    test "Gate's stun proxy ends where the caster landed: an enemy past a blink into a wall is not stunned" do
      near = creature(1, ahead(3.0))
      past_wall = creature(2, ahead(12.0))
      unit = player(7, %{})
      world = world([near, past_wall])
      {c, [request]} = gate_proxy(unit, world)

      assert gate_stunned(request, c, unit, ahead(6.0), world) == [near.guid]
    end

    # Leap's landing hit (43046, 700 ms) comes after its ForcedMove (43051): it is placed where the
    # caster lands, not where Leap went off.
    test "a proxy after the ForcedMove is not given the pre-move place (Leap's landing hit)" do
      unit = player(1, %{})
      world = world([])
      {c, actions} = Caster.cast(Caster.new(), %{spell4_id: 43_051}, unit, 0)
      {_c, acts} = execute_scheduled(c, actions, unit, world)
      landing = for {:delayed_cast, 700, %{spell4_id: 43_046} = request} <- acts, do: request
      assert [request] = landing
      refute Map.has_key?(request, :pre_move_origin)
    end

    test "Phantasmal Armor shields the caster; damage takes from the shield first" do
      unit = player(3, %{15 => 1000.0})
      {_c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @phantasmal_armor}, unit, 0, world([]))
      assert [{guid, amount, 10_000}] =
               for({_t, {:apply_aura, g, %{absorb: a, duration: d}}} <- timed, do: {g, a, d})

      assert guid == unit.guid and amount > 0

      # A yeti's auto-attack (33251) on the shielded player.
      yeti = creature(2, ahead(2.0), %{properties: %{35 => 50.0}, creature_difficulty: 1})
      victim = Map.put(unit, :absorb, 1_000)

      {c, [_, {:schedule, delay, id}]} =
        Caster.cast(Caster.new(), %{spell4_id: 33251, target_id: victim.guid}, yeti, 0)

      {_c, actions} = Caster.execute(c, id, yeti, delay, world([victim]))
      Enum.each(actions, &check/1)
      assert [{_, absorbed}] = for {:consume_absorb, g, a} <- actions, do: {g, a}
      assert [{_, 0}] = for {:damage, g, a, _} <- actions, do: {g, a}
      assert absorbed > 0
    end
  end

  describe "ProxyRandomExclusive" do
    # Spellslinger auto-attack 55665: Pistol Shot 435 or 1837, 50/50.
    test "the Spellslinger auto-attack picks one Pistol Shot" do
      target = creature(1, ahead(5.0))

      for {pick, spell} <- [{10, 435}, {60, 1837}] do
        {c, [_, {:schedule, delay, id}]} =
          Caster.cast(Caster.new(), %{spell4_id: 55665, target_id: target.guid}, player(7, %{}), 0)

        {c, actions} = Caster.execute(c, id, player(7, %{}), delay, world([target], pick))
        Enum.each(actions, &check/1)
        assert spell in for(%{spell4: %{id: s}} <- Map.values(c.pending), do: s)
      end
    end

    # "Recommended Doses" (8062, 7757): Vera and the Inquisitor are up at once and shoot 500 ms later, the delayTime of
    # the row, with one of four spells of equal weight.
    test "a row with a delayTime casts its pick that much later, at the target" do
      target = creature(1, ahead(5.0))
      unit = player(1, %{})

      for {gun, outcomes} <- [
            {41_093, [69_367, 69_368, 69_369, 69_371]},
            {69_507, [69_508, 69_509, 69_510, 69_511]}
          ],
          {outcome, pick} <- Enum.with_index(outcomes) do
        world = world([target], pick)
        {c, actions} = Caster.cast(Caster.new(), %{spell4_id: gun, target_id: target.guid}, unit, 0)
        {_c, acts} = execute_scheduled(c, actions, unit, world)

        assert [{500, %{spell4_id: ^outcome, target_id: target_id}}] =
                 for({:delayed_cast, ms, request} <- acts, do: {ms, request})

        assert target_id == target.guid
      end
    end
  end

  # The Medic's Discharge (level 1, base 38201): the channel's damage spell
  # 58832 proxies Power Charge (80382 -> 42569) per pulse while the caster's
  # stacks of it are under 2 (Prerequisite type 59: 33154), and at 2 (32921)
  # casts 80383, whose SpellForceRemove clears the charges and whose proxy
  # 42568 ("Add 1 Power Core") grants the Actuator: VitalModifier vital 6 +1.
  describe "Medic resource building" do
    @discharge 38201

    # Power Charge's Spell4Effects row carries 903 as its caster-persistence
    # prerequisite (Prerequisite type 28: InCombat), so a builder only builds
    # while its caster is in combat, as the Medic tooltips say.
    test "Discharge builds an Actuator every three pulses (Power Charge, bez-dwi)" do
      target = creature(1, ahead(5.0))
      unit = player(4, %{}) |> Map.put(:in_combat?, true)

      {_c, unit, timed} =
        run(Caster.new(), %{spell4_base_id: @discharge, target_id: target.guid}, unit, 0, world([target]), 3_000)

      # Power Charge stacks: two applied, then removed when the third pulse
      # spends them (SpellForceRemove 80383 on 42569).
      charges = for {t, {:apply_aura, _, %{spell4_id: 42569}}} <- timed, do: t
      assert length(charges) == 2

      # Each stack keeps the gate that landed it, so leaving combat removes it
      # (Zone.PlayerAuras.check_persistence/3).
      assert Enum.all?(timed, fn
               {_t, {:apply_aura, _, %{spell4_id: 42569} = aura}} -> 903 in aura.persistence
               _ -> true
             end)

      removed = for {_t, {:remove_auras, g, {:spell4, 42569}, :removed, []}} <- timed, do: g
      assert [guid] = removed

      # The Actuator: a modify_vital of +1 to vital 6 (Resource1).
      assert [{:modify_vital, ^guid, 6, 1}] =
               for {_t, {:modify_vital, _g, _v, _d} = a} <- timed, do: a

      assert unit.vitals[6] == 1
    end

    test "Discharge out of combat at a creature it can't hurt builds no Power Charge and spends no Actuator" do
      # A friendly creature: Discharge strikes nothing, so its Medic stays out of combat.
      target = creature(1, ahead(5.0), %{faction: 166})
      unit = player(4, %{}) |> Map.put(:in_combat?, false)

      {_c, unit, timed} =
        run(Caster.new(), %{spell4_base_id: @discharge, target_id: target.guid}, unit, 0, world([target]), 3_000)

      refute Enum.any?(timed, &match?({_t, {:apply_aura, _, %{spell4_id: 42569}}}, &1))
      assert for({_t, {:modify_vital, _g, _v, _d} = a} <- timed, do: a) == []
      assert Map.get(unit.vitals, 6, 0) == 0
    end

    test "Discharge from out of combat at a hostile creature builds from its first pulse" do
      # Its first pulse strikes the creature, which puts the Medic in combat (`Spell.Caster`),
      # as the zone would on its next tick.
      target = creature(1, ahead(5.0))
      unit = player(4, %{}) |> Map.put(:in_combat?, false)

      {_c, _unit, timed} =
        run(Caster.new(), %{spell4_base_id: @discharge, target_id: target.guid}, unit, 0, world([target]), 3_000)

      assert length(for {t, {:apply_aura, _, %{spell4_id: 42569}}} <- timed, do: t) == 2
    end
  end

  describe "Spell Surge cooldown" do
    # Wild Barrage (Spellslinger, base 20734, Spell4 34772 at tier 1): a surged press casts 34773, which has its
    # own Spell4Base. The action bar shows the pressed spell, so its cooldown has to be told too (issue 1309).
    @wild_barrage 20_734

    test "a surged Wild Barrage starts the cooldown of the pressed spell as well as the surged one" do
      unit = player(7, %{9 => 100.0}) |> Map.put(:auras, [47439])

      {c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @wild_barrage, client_cast_id: 1}, unit, 0, world([]))

      told = for {_, {:to_caster, :server_spell_cooldown_start, bin}} <- timed, do: bin
      assert cooldown_start(34_773, 12_000) in told
      assert cooldown_start(34_772, 12_000) in told
      assert Map.has_key?(c.cooldowns, 34_772)
    end

    test "a surged tier-9 Wild Barrage (48911 -> 48920) tells the cooldown of the pressed spell too" do
      unit = player(7, %{9 => 100.0}) |> Map.put(:auras, [47439])

      request = %{spell4_base_id: @wild_barrage, tier: 9, client_cast_id: 2}
      {c, _unit, timed} = run(Caster.new(), request, unit, 0, world([]))

      told = for {_, {:to_caster, :server_spell_cooldown_start, bin}} <- timed, do: bin
      assert cooldown_start(48_920, 12_000) in told
      assert cooldown_start(48_911, 12_000) in told
      assert Map.has_key?(c.cooldowns, 48_911)
    end

    test "an unsurged Wild Barrage tells its personal and shared cooldowns" do
      unit = player(7, %{9 => 100.0})

      {_c, _unit, timed} = run(Caster.new(), %{spell4_base_id: @wild_barrage, client_cast_id: 1}, unit, 0, world([]))

      assert [cooldown_start(34_772, 12_000), cooldown_start(34_772, 12_000, 140)] ==
               for({_, {:to_caster, :server_spell_cooldown_start, bin}} <- timed, do: bin)
    end

    # Lucan's Charged Shot (vm1 dev.log, 22:51:30 PST): pressed 20684 (spell 34718, 10 s), surged to 34719. The
    # ChargeRelease window closes through close_threshold, which told only the surged id.
    test "a surged Charged Shot (20684 -> 34719) tells the cooldown of the pressed 34718 too" do
      unit = player(7, %{9 => 100.0}) |> Map.put(:auras, [47439])

      {c, _actions} = Caster.cast(Caster.new(), %{spell4_base_id: @charged_shot, client_cast_id: 3}, unit, 0)
      [window] = Map.keys(c.thresholds)
      {c, _} = Caster.threshold_expired(c, window, unit, 1000)
      {_c, actions} = Caster.release(c, @charged_shot, unit, 1500)

      told = for {:to_caster, :server_spell_cooldown_start, bin} <- actions, do: bin
      assert cooldown_start(34_719, 10_000) in told
      assert cooldown_start(34_718, 10_000) in told
    end
  end
end
