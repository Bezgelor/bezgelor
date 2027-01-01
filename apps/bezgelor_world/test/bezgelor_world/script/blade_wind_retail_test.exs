defmodule BezgelorWorld.Script.BladeWindRetailTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.StormtalonsLair.{BladeWind, Channeler, StaticWisp}
  alias BezgelorWorld.Zone.Creatures

  @moduletag :no_client_data

  defp room(difficulty \\ 0, prime \\ 0) do
    posts =
      BladeWind.posts()
      |> Enum.with_index(1)
      |> Map.new(fn {p, guid} ->
        id = if difficulty == 0, do: 17_173, else: 34_702
        e = %Entity{guid: guid, creature_id: id, position: p, health: 70_956, max_health: 70_956}
        move = %{from: p, to: p, started_at: 0, arrives_at: 0}
        {guid, %{entity: e, ai: %{state: :idle}, move: move}}
      end)

    z = %{
      zone_data: %{instance: %{difficulty: difficulty, prime_level: prime}},
      zone_creatures: %Creatures{creatures: posts},
      player_info: %{},
      entities: %{}
    }

    s = %{
      phase: 2,
      transfer: nil,
      strike: nil,
      waiting: [],
      down: 0,
      remaining: nil,
      entered: MapSet.new([1, 2]),
      engaged_at: 0
    }

    args = %{
      name: "Blade-Wind",
      creature_id: 17_160,
      events: false,
      abilities: [],
      phases: [%{id: 3, on_enter: []}],
      interrupt_armor: 2,
      auto_attack: [38_818]
    }

    %Context{zone: {382, 1}, world_id: 382, owner: 100, state: s, args: args, now: 10, z: z}
  end

  defp release(ctx) do
    {_, s} = BladeWind.on_signal("channel_phase", nil, ctx)
    {_, s} = BladeWind.on_cast_completed(36_601, [], %{ctx | state: s})
    %{ctx | state: s}
  end

  test "Normal pauses autos but allows overshoot until Sonic Barrier completes, then releases all four before Field" do
    ctx = room()
    {actions, s} = BladeWind.on_signal("channel_phase", nil, ctx)
    assert {:auto_attack, :self, false} in actions
    assert {:timer, :sonic_barrier, 1_585} in actions
    refute {:set_flags, :self, %{invulnerable: true}} in actions
    refute {:cast, :self, 26_633, :self} in actions
    ctx = %{ctx | state: s}
    assert [{:cast, :self, 36_601, :self}] = BladeWind.on_timer(:sonic_barrier, nil, ctx)
    assert :ok == BladeWind.on_signal(:channeler_down, 1, ctx)
    assert {[], pending} = BladeWind.on_timer({:ability, 0}, nil, ctx)
    {actions, s} = BladeWind.on_cast_completed(36_601, [], %{ctx | state: pending})
    assert {:set_flags, :self, %{invulnerable: true}} in actions
    assert {:set_flags, :self, %{counters: %{13_638 => 4}}} in actions
    for guid <- 1..4, do: assert({:signal, {:creature, guid}, :release, nil} in actions)
    assert {:timer, {:ability, 0}, 0} in actions
    assert {:timer, :static_field, 2_000} in actions
    refute {:cast, :self, 40_598, :self} in actions

    assert [{:cast, :self, 40_598, :self}] =
             BladeWind.on_timer(:static_field, nil, %{ctx | state: s})

    assert :ok == BladeWind.on_cast_completed(36_601, [], %{ctx | state: s})
  end

  test "ordinary damage is enabled independently of Strike and reset restores the post" do
    ctx = %{room() | owner: 1}
    {load, s} = Channeler.on_load(ctx)
    assert {:set_max_health, :self, 70_956} in load
    assert :ok == Channeler.on_signal(:struck, 100, %{ctx | state: s})
    {release, s} = Channeler.on_signal(:release, nil, %{ctx | state: s})
    assert {:set_flags, :self, %{invulnerable: false}} in release
    assert {:remove_aura, :self, 26_613} in release
    ctx = %{ctx | state: s}

    assert [{:apply_aura, :self, 63_171}, {:hurt, :self, 7_096, 100}] ==
             Channeler.on_signal(:struck, 100, ctx)

    assert :ok == Channeler.on_timer(:barrier, nil, ctx)
    {reset, s} = Channeler.on_signal(:reset, nil, ctx)
    assert {:set_health, :self, {:pct, 100}} in reset
    assert {:set_flags, :self, %{invulnerable: true}} in reset
    assert :ok == Channeler.on_signal(:struck, 100, %{ctx | state: s})
  end

  test "a single execution locks the marked position and only the five metre disk reaches the post" do
    ctx = release(room())
    [{x, y, z} | _] = BladeWind.posts()
    point = {x + 5.0, y, z}
    player = %Entity{guid: 8, position: point, health: 100, max_health: 100}

    ctx = %{
      ctx
      | state: %{ctx.state | strike: 8},
        z: %{ctx.z | entities: %{8 => player}, player_info: %{8 => %{}}}
    }

    assert {[{:timer, :strike_land, 1_500, ^point}], s} = BladeWind.on_spell_hit(38_751, [8], ctx)
    assert :ok == BladeWind.on_spell_hit(38_751, [8], %{ctx | state: s})

    assert [{:signal, {:creature, 1}, :struck, 100}] ==
             BladeWind.on_timer(:strike_land, point, ctx)

    assert [{:signal, :map, :strike_missed, nil}] ==
             BladeWind.on_timer(:strike_land, {x + 5.01, y, z}, ctx)

    {_, interrupted} = BladeWind.on_interrupted([38_751], ctx)
    assert :ok == BladeWind.on_spell_hit(38_751, [8], %{ctx | state: interrupted})
  end

  test "only distinct released posts lower Shock and the fourth restores the boss once" do
    ctx = release(room())
    assert :ok == BladeWind.on_signal(:channeler_down, 999, ctx)

    final =
      Enum.reduce(1..4, ctx, fn guid, ctx ->
        {actions, s} = BladeWind.on_signal(:channeler_down, guid, ctx)
        assert {:set_flags, :self, %{counters: %{13_638 => 4 - guid}}} in actions
        assert s.down == guid
        assert :ok == BladeWind.on_signal(:channeler_down, guid, %{ctx | state: s})

        if guid == 4 do
          assert {:remove_aura, :self, 36_601} in actions
          assert {:remove_aura, :self, 40_598} in actions
          assert {:set_interrupt_armor, :self, 2} in actions
          assert {:auto_attack, :self, [38_818]} in actions
          refute {:cast, :self, 26_633, :self} in actions
        else
          assert s.phase == 2
        end

        %{ctx | state: s}
      end)

    assert final.state.phase == 3
    assert :ok == BladeWind.on_timer(:static_field, nil, final)
    assert :ok == BladeWind.on_timer(:strike_land, hd(BladeWind.posts()), final)
  end

  test "Veteran and Prime keep immediate shield activation and the timed shield break" do
    for prime <- [0, 13] do
      ctx = room(1, prime)
      {actions, _} = BladeWind.on_signal("channel_phase", nil, ctx)
      assert {:signal, {:creature, 1}, :barrier_up, nil} in actions
      refute {:signal, {:creature, 1}, :release, nil} in actions
      ctx = %{ctx | owner: 1}
      {load, s} = Channeler.on_load(ctx)
      refute {:set_max_health, :self, 70_956} in load
      assert {:timer, :barrier, 8_500} in Channeler.on_signal(:struck, 100, %{ctx | state: s})
      assert {:apply_aura, :self, 26_613} in Channeler.on_timer(:barrier, nil, ctx)
    end
  end

  test "Normal Jolt accepts the first contact on either clock origin and respects Grounded and reentry" do
    for t <- [-576_460_751_212, 1_000] do
      ctx = %{room() | state: %{}, now: t}
      p = %{guid: 8, alive?: true}
      assert {[{:cast, :self, 39_916, 8, [direct: true]}], s} = StaticWisp.on_enter_range(p, ctx)
      assert :ok == StaticWisp.on_enter_range(p, %{ctx | state: s, now: t + 2_999})
      assert {[_], _} = StaticWisp.on_enter_range(%{p | guid: 9}, %{ctx | state: s})
      assert {[_], _} = StaticWisp.on_enter_range(p, %{ctx | state: s, now: t + 3_000})
      grounded = put_in(ctx.z.player_info[8], %{auras: %{1 => %{spell4_id: 39_946}}})
      assert :ok == StaticWisp.on_enter_range(p, grounded)
    end
  end
end
