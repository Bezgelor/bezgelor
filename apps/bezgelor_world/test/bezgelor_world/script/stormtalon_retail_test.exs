defmodule BezgelorWorld.Script.StormtalonRetailTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Script.{Context, EncounterSpec}
  alias BezgelorWorld.Scripts.StormtalonsLair.Stormtalon
  alias BezgelorWorld.Zone.Creatures

  @autos [39_579, 39_580]
  @center {60.208538, -11.479619, 257.313171}

  defp pull(difficulty \\ 0) do
    args =
      EncounterSpec.parse_encounter(%{
        difficulty: if(difficulty == 0, do: "normal", else: "veteran"),
        events: false,
        auto_attack: @autos,
        tuning: %{normal: %{damage_scale: 0.08}},
        abilities: [
          %{spell4_id: 40_647, target: :random_player},
          %{spell4_id: 39_613, target: :self}
        ]
      })

    tank = %Entity{guid: 11, type: :player, position: @center, health: 100, max_health: 100}
    pet = %{tank | guid: 12, type: :creature}
    boss = %{tank | guid: 37, type: :creature, creature_id: 17_163}
    creature = %{entity: boss, ai: %AI{state: :combat, target_guid: 11, threat_table: %{11 => 1}}}

    ctx = %Context{
      args: args,
      owner: 37,
      now: -1_000,
      world_id: 382,
      zone: {382, 1},
      z: %{
        zone_data: %{instance: %{difficulty: difficulty}},
        zone_creatures: %Creatures{creatures: %{37 => creature}},
        entities: %{11 => tank, 12 => pet},
        player_info: %{11 => %{}}
      }
    }

    {_, s} = Stormtalon.on_load(ctx)
    {_, s} = Stormtalon.on_enter_combat(11, %{ctx | state: s})
    %{ctx | state: s}
  end

  defp call(ctx) do
    {actions, moving} = Stormtalon.on_signal("static_wave", nil, ctx)
    assert {:move_to, :self, @center} in actions
    {actions, calling} = Stormtalon.on_timer(:at_center, nil, %{ctx | state: moving})
    assert {:cast, :self, 39_633, :self} in actions
    assert {:cast, :self, 39_640, :self} in actions
    %{ctx | state: calling}
  end

  defp channel(ctx) do
    assert {[{:timer, :wave_start, 1_500}], arming} = Stormtalon.on_spell_hit(39_633, [11], ctx)
    assert :ok = Stormtalon.on_spell_hit(39_633, [11], %{ctx | state: arming})

    assert {[{:set_interrupt_armor, :self, 2}], wave} =
             Stormtalon.on_timer(:wave_start, nil, %{ctx | state: arming})

    %{ctx | state: wave}
  end

  test "only the completed Wave bursts once, with no flat penalty" do
    ctx = pull() |> call() |> channel()
    assert :ok = Stormtalon.on_spell_hit(39_681, [11], ctx)
    assert :ok = Stormtalon.on_timer(:wave_end, nil, ctx)
    assert :ok = Stormtalon.on_interrupted([39_633], ctx)
    {actions, s} = Stormtalon.on_cast_completed(39_681, [], ctx)
    assert [{:cast, :self, 40_014, :self}] == Enum.filter(actions, &match?({:cast, _, _, _}, &1))
    refute Enum.any?(actions, &match?({:hurt, _, _, _}, &1))
    assert {:set_interrupt_armor, :self, -1} in actions
    assert {:auto_attack, :self, @autos} in actions
    refute s.wave
    assert :ok = Stormtalon.on_cast_completed(39_681, [], %{ctx | state: s})
    assert :ok = Stormtalon.on_interrupted([39_681], %{ctx | state: s})
  end

  test "Eye waits for a committed Call, the interrupt and recovery" do
    ctx = call(pull())
    {[], pending} = Stormtalon.on_signal("eye_of_the_storm", nil, ctx)
    ctx = channel(%{ctx | state: pending})
    {actions, s} = Stormtalon.on_interrupted([39_681], ctx)
    refute Enum.any?(actions, &match?({:cast, _, _, _}, &1))
    assert {:set_interrupt_armor, :self, -1} in actions
    assert {:timer, :eye_due, 500} in actions
    ctx = %{ctx | state: s}
    assert :ok = Stormtalon.on_cast_completed(39_681, [], ctx)
    busy = put_in(ctx.z.zone_creatures.creatures[37][:casting_until], 0)
    assert {[{:timer, :eye_due, 500}], _} = Stormtalon.on_timer(:eye_due, nil, busy)
    {actions, s} = Stormtalon.on_timer(:eye_due, nil, ctx)
    assert {:cast, :self, 39_793, 11} in actions
    assert s.rod_target == 11
  end

  test "the mark includes the tank, uses the native ramp and only pauses the kit during the Eye" do
    ctx = pull()
    {setup, _} = Stormtalon.on_load(ctx)

    assert {:set_flags, :self, %{scripted_proxies: [39_796]}} in setup

    {actions, s} = Stormtalon.on_signal("eye_of_the_storm", nil, ctx)
    assert {:cast, :self, 39_793, 11} in actions
    assert {:cast, :self, 39_796, 11, [follow_target: true]} in actions
    assert {:cast, :self, 39_800, :self} in actions
    assert {:timer, :rod_over, 15_000} in actions
    assert {:timer, :eye_due, 30_000} in actions
    refute {:cast, :self, 63_801, 11} in actions
    ctx = %{ctx | state: s}
    assert :ok = Stormtalon.on_signal("static_wave", nil, ctx)
    assert :ok = Stormtalon.on_timer(:eye_due, nil, ctx)

    for i <- [0, 1] do
      assert [{:timer, {:ability, ^i}, 500}] = Stormtalon.on_timer({:ability, i}, nil, ctx)
    end

    assert {[{:auto_attack, :self, @autos}], s} = Stormtalon.on_timer(:rod_over, nil, ctx)
    assert s.eye and is_nil(s.rod_target)
    ctx = %{ctx | state: s}
    assert {[{:cast, :self, 40_647, 11}], _} = Stormtalon.on_timer({:ability, 0}, nil, ctx)
    assert {[{:cast, :self, 39_613, :self}], _} = Stormtalon.on_timer({:ability, 1}, nil, ctx)
    {actions, _} = Stormtalon.on_timer(:eye_due, nil, ctx)
    assert {:cast, :self, 39_793, 11} in actions
  end

  test "Normal Charge multiplies the encounter's damage and restores it after Storm or evade" do
    for base <- [0.08, 1.0] do
      check_charge(put_in(pull().args.tuning["normal"].damage_scale, base), base)
    end
  end

  defp check_charge(ctx, base) do
    ctx =
      Enum.reduce(1..5, ctx, fn n, ctx ->
        {[{:set_damage_scale, :self, scale} | casts], s} =
          Stormtalon.on_spell_hit(39_613, [37], ctx)

        assert_in_delta scale, base * (1 + 0.05 * n), 1.0e-9
        assert casts == if(n == 5, do: [{:cast, :self, 39_825, 11}], else: [])
        %{ctx | state: s}
      end)

    assert {[{:set_damage_scale, :self, ^base}], %{stacks: 0}} =
             Stormtalon.on_cast_completed(39_825, [], ctx)

    {actions, s} = Stormtalon.on_evade(ctx)
    assert {:set_damage_scale, :self, base} in actions
    assert s.stacks == 0
  end

  test "a dropped Wave, evade or death cannot manufacture a burst" do
    ctx = pull() |> call() |> channel()

    for {actions, s} <- [
          Stormtalon.on_timer(:wave_guard, nil, ctx),
          Stormtalon.on_evade(ctx),
          Stormtalon.on_death(11, ctx)
        ] do
      refute s.wave
      refute {:cast, :self, 40_014, :self} in actions
      assert :ok = Stormtalon.on_cast_completed(39_681, [], %{ctx | state: s})
    end
  end

  test "Veteran opens the armor window when Wave starts and delays the disorienting Rod" do
    ctx = pull(1)
    {actions, s} = Stormtalon.on_signal("static_wave", nil, ctx)
    assert {:timer, :wave_start, 2_600} in actions

    assert [{:cancel_timer, :wave_start}, {:timer, :wave_window, 1_500}] =
             Stormtalon.on_spell_hit(39_633, [11], %{ctx | state: s})

    {actions, %{wave: true}} = Stormtalon.on_timer(:wave_window, nil, %{ctx | state: s})
    assert {:set_interrupt_armor, :self, 4} in actions
    assert {:timer, :wave_end, 10_300} in actions
    {actions, s} = Stormtalon.on_signal("eye_of_the_storm", nil, ctx)
    assert {:timer, :rod, 5_000} in actions

    assert [{:cast, :self, 39_793, 11}, {:cast, :self, 63_801, 11}] =
             Stormtalon.on_timer(:rod, nil, %{ctx | state: s})
  end
end
