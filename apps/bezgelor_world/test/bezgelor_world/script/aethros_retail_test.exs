defmodule BezgelorWorld.Script.AethrosRetailTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.StormtalonsLair.{Aethros, Gust, Twister}
  alias BezgelorWorld.Zone.Creatures

  defp context(phase, difficulty \\ 0, prime \\ 0) do
    id = if difficulty == 0, do: 17_166, else: 32_703
    [{Aethros, spec}] = Registry.lookup(:creature, id)
    entity = %Entity{guid: 1, creature_id: id, health: 34}
    boss = %{entity: entity, ai: AI.new(entity.position, [])}

    z = %{
      zone_id: 382,
      instance_id: 1,
      zone_creatures: %Creatures{creatures: %{1 => boss}},
      zone_data: %{instance: %{difficulty: difficulty, prime_level: prime}},
      player_info: %{2 => %{}, 3 => %{}, 4 => %{}},
      entities: %{
        2 => %Entity{guid: 2},
        3 => %Entity{guid: 3, position: {20.0, 0.0, 0.0}},
        4 => %Entity{guid: 4, health: 0}
      }
    }

    ctx = Context.new(z, nil, 1, nil, spec, %{}, -100_000)
    {_, state} = Aethros.on_load(ctx)
    %{ctx | state: %{state | phase: phase, entered: MapSet.new([1, phase])}}
  end

  test "Normal splits on completion and the last Gust schedules a single delayed pull" do
    ctx = context(2)
    assert {:set_max_health, :self, 60_759} in Gust.on_load(ctx)
    {actions, shifting} = Aethros.on_signal("air_shift", nil, ctx)
    assert {:cast, :self, 26_621, :self} in actions
    refute Enum.any?(actions, &match?({:spawn, _, _, _}, &1))
    {actions, gusts} = Aethros.on_cast_completed(26_621, [], %{ctx | state: shifting})
    assert {:hide_from, :players, :self} in actions
    assert Enum.any?(actions, &match?({:spawn, 17_316, _, %{count: 3, tag: {:gusts, 2}}}, &1))
    ctx = %{ctx | state: gusts, spawned: %{{:gusts, 2} => [5, 6, 7]}}
    assert :ok == Aethros.on_signal(:gust_down, 8, ctx)
    {actions, pulling} = Aethros.on_signal(:gust_down, 7, ctx)
    assert [{:signal, :map, :gusts_cleared, nil}, {:timer, :pull, 1_000}] = actions
    assert :ok == Aethros.on_signal(:gust_down, 7, %{ctx | state: pulling})
  end

  test "both runs cross the room, stop grid strikes on break and retain only final crossings" do
    for phase <- [2, 4] do
      ctx = context(phase)
      {actions, tempest} = Aethros.on_timer(:pull, nil, put_in(ctx.state.stage, :pull))
      assert {:push, _, {-124.84, -38.85, 224.48}} = List.keyfind(actions, :push, 0)
      assert {:put, :self, {-14.54, -49.13, 203.36}} in actions
      assert {:set_interrupt_armor, :self, 2} in actions
      assert {:cast, :self, 39_682, :self, around: 300.0, around_players: true} in actions
      assert {:timer, {:bolt, 28_403}, 11_028} in actions
      patrols = for {:patrol, {:spawned, tag}, points, opts} <- actions, do: {tag, points, opts}
      assert [{tag, points, opts} | _] = patrols
      assert length(points) == 6
      assert opts == [speed: 10.0, mode: :back_and_forth]
      assert Enum.any?(actions, &match?({:spawn, 31_592, _, %{tag: ^tag}}, &1))

      bolt = {:bolt, 28_403}
      ctx = %{ctx | state: tempest, spawned: %{tag => [8], bolt => [9]}}

      assert [{:spawn, _, {-43.39, -48.1, 208.71}, _} | _] =
               strike = Aethros.on_timer(bolt, nil, ctx)

      assert {:cast, {:spawned, bolt}, 39_662, {:spawned, bolt}} in strike
      assert :ok == Aethros.on_damaged(2, 1, ctx)
      assert :ok == Aethros.on_interrupted([63_114], ctx)
      {actions, fight} = Aethros.on_interrupted([39_682], ctx)
      assert fight.phase == phase + 1
      assert {:set_interrupt_armor, :self, -1} in actions
      assert {:cancel_timer, bolt} in actions
      assert {:despawn, {:spawned, bolt}} in actions
      assert {:despawn, {:spawned, tag}} in actions == (phase == 2)
      assert :ok == Aethros.on_timer(bolt, nil, %{ctx | state: fight})
      {reset, _} = Aethros.on_evade(ctx)
      assert {:despawn, {:spawned, tag}} in reset
      assert {:cancel_timers} in reset
    end
  end

  test "a burst through both gates cannot go backwards; completion adds no scripted damage" do
    ctx = context(1)
    {_, split} = Aethros.on_damaged(2, 66, ctx)
    assert split.phase == 4
    ctx = %{ctx | state: %{split | stage: :tempest}}
    assert :ok == Aethros.on_timer(:tempest_end, nil, ctx)
    {actions, final} = Aethros.on_cast_completed(39_682, [2, 3], ctx)
    refute Enum.any?(actions, &match?({:hurt, _, _, _}, &1))
    assert final.phase == 5
    assert :ok == Aethros.on_damaged(2, 1, %{ctx | state: final})
  end

  test "Torrent schedules simultaneous proxies for live players only" do
    ctx = context(3)
    torrent = Enum.find(ctx.args.abilities, &(&1.spell4_id == 36_028))
    {actions, _} = Aethros.on_timer({:ability, torrent.index}, nil, ctx)
    assert {:cast, :self, 36_028, :target, skip_proxies: [36_042]} in actions
    assert Enum.sort(for {:cast, :self, 36_042, guid} <- actions, do: guid) == [2, 3]
  end

  test "negative clocks allow first contact and continuous overlap shares the cooldown" do
    ctx = context(2)
    {actions, hits} = Twister.on_load(ctx)
    assert {:timer, :pulse, 1_000} in actions
    player = %{guid: 2, alive?: true}
    {[{:cast, :self, 39_648, 2}], hits} = Twister.on_enter_range(player, %{ctx | state: hits})
    ctx = %{ctx | state: hits}
    assert :ok == Twister.on_enter_range(player, ctx)
    assert {[{:timer, :pulse, 500}], _} = Twister.on_timer(:pulse, nil, ctx)

    assert {[{:cast, :self, 39_648, 2} | _], _} =
             Twister.on_timer(:pulse, nil, %{ctx | now: ctx.now + 2_000})
  end

  test "Veteran and Prime keep their original Gust and Tempest paths" do
    for prime <- [0, 13] do
      ctx = context(2, 1, prime)
      assert :ok == Gust.on_load(ctx)
      {actions, gusts} = Aethros.on_signal("air_shift", nil, ctx)
      assert Enum.any?(actions, &match?({:spawn, 34_707, _, %{tag: :gusts}}, &1))
      {actions, _} = Aethros.on_signal(:gust_down, 7, %{ctx | state: gusts})
      assert {:set_interrupt_armor, :self, 3} in actions
      assert {:cast, :self, 63_114, :self} in actions
      assert {:timer, :tempest_end, 15_300} in actions
      refute Enum.any?(actions, &match?({:put, _, _}, &1))
    end
  end
end
