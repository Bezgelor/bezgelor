defmodule BezgelorWorld.Zone.PetSearchCostTest do
  @moduledoc """
  On a creature tick an Aggressive pet can look over the creatures around it, a Defensive one over those that
  are fighting, and both at their owner's target. Whether a creature can be attacked is read from a few of its fields: no whole spell
  unit (every property of its level) is built for it.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Entity
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Pets}

  import BezgelorWorld.Test.CallCount

  @owner 0x2000_0001
  # Artillerybot (Exile).
  @artillerybot_summon 42814
  @artillerybot 59846
  @defensive 8
  @aggressive 16

  test "an Aggressive pet with creatures around it and a target builds no unit" do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    spec = %{
      effect: %{dataBits00: @artillerybot, durationTime: 0},
      spell4_id: @artillerybot_summon,
      cast_root: 1
    }

    state = Pets.summon(state, @owner, spec)

    {zone_creatures, guids} =
      Enum.map_reduce(1..20, state.zone_creatures, fn i, cs ->
        {{:ok, guid}, cs} = Creatures.spawn(cs, 2, {100.0 + i / 10, 0.0, 96.0})
        {guid, cs}
      end)
      |> then(fn {guids, cs} -> {cs, guids} end)

    state = %{state | zone_creatures: zone_creatures}
    state = put_in(state.player_info[@owner][:target], hd(guids))
    now = System.monotonic_time(:millisecond)
    state = Pets.order(state, @owner, {:stance, 0, @aggressive}, now)

    {_result, built} = calls({Unit, :from_creature, 1}, fn -> Pets.tick(state, now + 250) end)

    assert built == 0
  end

  test "an Aggressive pet leaves a foe alone that is there for another player" do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    spec = %{
      effect: %{dataBits00: @artillerybot, durationTime: 0},
      spell4_id: @artillerybot_summon,
      cast_root: 1
    }

    state = Pets.summon(state, @owner, spec)
    [pet] = Map.keys(state.player_info[@owner].pets)
    {{:ok, foe}, cs} = Creatures.spawn(state.zone_creatures, 2, {100.0, 0.0, 96.0})
    cs = Creatures.update(cs, foe, &%{&1 | entity: %{&1.entity | faction: 171}})
    now = System.monotonic_time(:millisecond)

    follows = fn only_for ->
      cs =
        Creatures.update(
          cs,
          foe,
          &Map.put(&1, :spawn_def, Map.put(&1[:spawn_def] || %{}, :only_for, only_for))
        )

      state = Pets.order(%{state | zone_creatures: cs}, @owner, {:stance, 0, @aggressive}, now)
      {state, _casts} = Pets.tick(state, now + 250)
      match?({^foe, _, _, _}, state.zone_creatures.creatures[pet][:target_seen])
    end

    assert follows.(@owner)
    refute follows.(@owner + 1)
  end

  test "a Defensive pet with nothing fighting its owner asks no range query" do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    spec = %{
      effect: %{dataBits00: @artillerybot, durationTime: 0},
      spell4_id: @artillerybot_summon,
      cast_root: 1
    }

    state = Pets.summon(state, @owner, spec)
    now = System.monotonic_time(:millisecond)
    state = Pets.order(state, @owner, {:stance, 0, @defensive}, now)

    {_result, asked} = calls({Creatures, :in_range, 5}, fn -> Pets.tick(state, now + 250) end)

    assert asked == 0
  end
end
