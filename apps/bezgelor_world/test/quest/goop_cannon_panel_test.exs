defmodule BezgelorWorld.Quest.GoopCannonPanelTest do
  @moduledoc "The story panel of a GOOP Cannon hit (\"GOOPed!\" 6975), as `Scripts.GoopCannon` reads it from the recording."
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.GoopCannon
  alias BezgelorWorld.Zone.Creatures

  @clone_text 483_200
  @construct_text 483_186
  @spell 69_964

  test "a clone and a construct have each their text, the site's other targets none" do
    for clone <- [32_789, 32_790, 32_791, 32_792, 33_785, 33_786],
        do: assert(GoopCannon.text([clone]) == @clone_text)

    for construct <- [32_683, 32_684, 33_184, 33_968, 33_969, 61_526],
        do: assert(GoopCannon.text([construct]) == @construct_text)

    for other <- [32_685, 46_643], do: assert(GoopCannon.text([other]) == nil)
    assert GoopCannon.text([32_685, 32_789]) == @clone_text
    assert GoopCannon.text([]) == nil
  end

  test "a player gets no new panel for 45 s; another player does" do
    clone = 0x4000_0001

    assert {[{:packet, 1, %ServerStoryPanelCustomShow{text_id: @clone_text, duration_ms: 5_000}}],
            state} =
             GoopCannon.on_cast(1, @spell, [clone], ctx(clone, %{}, 100_000))

    # 44 s after it: none (the recording's longest gap without one), and the pause does not start again.
    assert {[], ^state} = GoopCannon.on_cast(1, @spell, [clone], ctx(clone, state, 144_000))

    assert {[{:packet, 2, _}], _} =
             GoopCannon.on_cast(2, @spell, [clone], ctx(clone, state, 144_000))

    # 45.3 s after it: one again (the recording's shortest gap with one).
    assert {[{:packet, 1, _}], _} =
             GoopCannon.on_cast(1, @spell, [clone], ctx(clone, state, 145_300))
  end

  test "a shot that hits nothing shows nothing" do
    assert {[], %{}} = GoopCannon.on_cast(1, @spell, [], ctx(0x4000_0001, %{}, 0))
  end

  # A script context in which unit `guid` is an Augmented Explorer Clone (32789).
  defp ctx(guid, state, now) do
    position = {0.0, 0.0, 0.0}

    creature = %{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 32_789,
        position: position,
        rotation: position,
        level: 10,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{},
      ai: AI.new(position)
    }

    zone = %{
      zone_id: 51,
      instance_id: 1,
      zone_creatures: %{Creatures.new(51) | creatures: %{guid => creature}}
    }

    Context.new(zone, {:spell, @spell, GoopCannon}, nil, state, nil, %{}, now)
  end
end
