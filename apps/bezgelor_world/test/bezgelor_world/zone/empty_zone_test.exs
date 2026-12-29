defmodule BezgelorWorld.Zone.EmptyZoneTest do
  @moduledoc """
  A zone with nobody in it and nothing under way rests between its once-a-second ticks
  (`Zone.EmptyZone`): zone 1061/1 on production ticked 22,500 creatures four times a second with no
  player, at about a fifth of a core. Everything that runs without players keeps it ticking.
  """
  # Not async: one test turns the rule off in the application environment.
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.Zone.{Creatures, EmptyZone, Scripts}

  defp creature(guid, ai_state) do
    %{entity: %{guid: guid, position: {0.0, 0.0, 0.0}}, ai: %{AI.new({0.0, 0.0, 0.0}) | state: ai_state}}
  end

  defp zone(opts \\ []) do
    creatures =
      Map.new(Keyword.get(opts, :creatures, [creature(1, :idle), creature(2, :patrol)]), &{&1.entity.guid, &1})

    %{
      players: MapSet.new(Keyword.get(opts, :players, [])),
      zone_creatures: %{Creatures.new(1061) | creatures: creatures}
    }
  end

  # The zone after an idle tick (n divisible by 4) has looked at it.
  defp looked(state), do: EmptyZone.looked(state)

  test "an empty, quiet zone rests on the ticks between its idle ticks, never on an idle tick" do
    state = looked(zone())

    for n <- [1, 2, 3, 5, 6, 7], do: assert(EmptyZone.rest?(state, n), "tick #{n}")
    for n <- [0, 4, 8], do: refute(EmptyZone.rest?(state, n), "idle tick #{n}")
  end

  test "a zone nobody has looked at yet ticks" do
    refute EmptyZone.rest?(zone(), 1)
  end

  test "a player in the zone keeps it ticking, even if it was quiet a moment ago" do
    state = looked(zone())
    refute EmptyZone.rest?(%{state | players: MapSet.new([42])}, 1)
    refute EmptyZone.rest?(looked(zone(players: [42])), 1)
  end

  test "a creature fighting, or running home from a fight, keeps it ticking" do
    for ai_state <- [:combat, :evade] do
      refute EmptyZone.rest?(looked(zone(creatures: [creature(1, :idle), creature(2, ai_state)])), 1), "#{ai_state}"
    end
  end

  test "a creature with a lasting effect (periodic damage, an aura that ends) keeps it ticking" do
    state = looked(zone())
    state = put_in(state.zone_creatures.aura_holders, MapSet.new([1]))
    refute EmptyZone.rest?(state, 1)
  end

  test "summoned creatures and traps (they expire on the tick) keep it ticking" do
    state = looked(zone())
    refute EmptyZone.rest?(Map.put(state, :summons, %{9 => %{expires_at: 0, owner: 1}}), 1)
    refute EmptyZone.rest?(Map.put(state, :traps, %{9 => %{expires_at: 0}}), 1)
  end

  test "a script that runs on every tick keeps it ticking; one that does not, does not" do
    state = looked(zone())

    updating = %Scripts{instances: %{{:zone, 1} => %{update?: true, disabled: false, key: {:zone, 1}}}}
    refute EmptyZone.rest?(Map.put(state, :scripts, updating), 1)

    disabled = %Scripts{instances: %{{:zone, 1} => %{update?: true, disabled: true, key: {:zone, 1}}}}
    assert EmptyZone.rest?(Map.put(state, :scripts, disabled), 1)

    quiet = %Scripts{instances: %{{:zone, 1} => %{update?: false, disabled: false, key: {:zone, 1}}}}
    assert EmptyZone.rest?(Map.put(state, :scripts, quiet), 1)
  end

  test "no map script of Malgrave's world runs on every tick (its 22,500 creatures rest while nobody is there)" do
    scripts = for {module, _args} <- BezgelorWorld.Script.Registry.lookup(:map, 1061), do: module
    assert BezgelorWorld.Scripts.WhatGoesUp in scripts

    assert for(module <- scripts, Code.ensure_loaded?(module) and function_exported?(module, :update, 2), do: module) == []
  end
end
