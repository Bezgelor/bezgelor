defmodule BezgelorWorld.Spell.DrawTelegraphsTest do
  @moduledoc """
  A cast with `draw_telegraphs: false` names no TelegraphPositions in its ServerSpellStart or ServerSpellGo, so the
  client draws none of the rows it places only there (telegraphDamageFlags 0x4000); its telegraphs still select
  whom it hits. A Bomb-O-Tron's Explosion (Spell4 76342, TelegraphDamage 14112: a 200 m circle, flags 0x105000) is
  the case: players go to the bomb to kill it, so the circle must not tell them to run.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode

  @explosion 76_342

  @pos {100.0, 0.0, 100.0}
  @bomb %{
    guid: 0x4000_0001,
    type: :creature,
    entity_type: 0,
    position: @pos,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 233,
    level: 10,
    health: 5_000,
    max_health: 5_000,
    alive?: true,
    properties: %{}
  }
  @player %{
    @bomb
    | guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {110.0, 0.0, 100.0},
      faction: 166,
      health: 300,
      max_health: 300,
      properties: %{35 => 1_000.0}
  }

  defp world do
    %{
      units_near: fn _position, _radius -> [@player] end,
      unit: fn
        guid when guid == @player.guid -> @player
        _ -> nil
      end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end,
      effect_id: fn -> 1 end
    }
  end

  # The cast's ServerSpellStart and the first ServerSpellGo of its execution.
  defp cast(request) do
    {caster, actions} =
      Caster.cast(Caster.new(), Map.put(request, :spell4_id, @explosion), @bomb, 0)

    [start] = for {_, :server_spell_start, bin} <- actions, do: SpellPacketDecode.start(bin)
    {:schedule, delay, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
    {_caster, actions} = Caster.execute(caster, id, @bomb, delay, world())
    [go | _] = for {_, :server_spell_go, bin} <- actions, do: SpellPacketDecode.go(bin)
    {start, go}
  end

  test "the Explosion's circle is placed only where the server says (0x4000), so a creature's cast names it" do
    {start, go} = cast(%{})
    assert [%{telegraph_id: 14_112}] = start.telegraphs
    assert [%{telegraph_id: 14_112}] = go.telegraphs
  end

  test "with draw_telegraphs: false neither its Start nor its Go names a telegraph, and it still hits the player" do
    {start, go} = cast(%{draw_telegraphs: false})
    assert start.telegraphs == []
    assert go.telegraphs == []
    assert @player.guid in go.target_ids, "the circle no longer selects its targets"
  end

  test "a scripted Jolt hits the player touching the wisp, without projecting the offset ring again" do
    near = %{@player | position: {101.0, 0.0, 100.0}}
    far = %{@player | guid: @player.guid + 1, position: {135.0, 0.0, 100.0}}

    world = %{
      world()
      | units_near: fn _, _ -> [near, far] end,
        unit: &Map.get(%{near.guid => near, far.guid => far}, &1)
    }

    wisp = Map.put(@bomb, :difficulty, 0)

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: 39_916, target_id: near.guid, direct: true}, wisp, 0)

    {:schedule, delay, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
    {_, actions} = Caster.execute(caster, id, wisp, delay, world)
    [go | _] = for {_, :server_spell_go, bin} <- actions, do: SpellPacketDecode.go(bin)
    assert near.guid in go.target_ids
    refute far.guid in go.target_ids
    assert go.telegraphs == []
  end

  test "Normal Rod's first ring after five seconds follows its carrier to the new safe area" do
    boss = Map.put(@bomb, :difficulty, 0)
    carrier = %{@player | position: {130.0, 0.0, 100.0}}
    inside = %{@player | guid: @player.guid + 1, position: {142.0, 0.0, 100.0}}
    outside = %{@player | guid: @player.guid + 2, position: {109.0, 0.0, 100.0}}
    players = [carrier, inside, outside]

    world = %{
      world()
      | units_near: fn _, _ -> players end,
        unit: fn id -> Enum.find(players, &(&1.guid == id)) end
    }

    request = %{
      spell4_id: 39_796,
      target_id: carrier.guid,
      target_position: @pos,
      follow_target: true
    }

    {caster, actions} = Caster.cast(Caster.new(), request, boss, 0)
    assert {:schedule, 5_000, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
    {_, actions} = Caster.execute(caster, id, boss, 5_000, world)
    assert [outside.guid] == for({:damage, guid, _, _} <- actions, do: guid)
  end

  test "Tempest reaches the west entrance when the zone filters lightweight units" do
    boss = Map.put(@bomb, :difficulty, 0)
    player = %{@player | position: {212.0, 0.0, 100.0}}

    world =
      Map.merge(world(), %{
        players: fn -> [player] end,
        units_near_where: fn _, _, keep? ->
          if keep?.(BezgelorWorld.Spell.Unit.light_from_player(player)), do: [player], else: []
        end
      })

    request = %{spell4_id: 39_682, target_id: boss.guid, around: 300.0, around_players: true}
    {caster, actions} = Caster.cast(Caster.new(), request, boss, 0)

    {_, actions, time} =
      Enum.reduce(0..6, {caster, actions, 0}, fn _, {caster, actions, now} ->
        {:schedule, ms, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
        {caster, actions} = Caster.execute(caster, id, boss, now + ms, world)
        {caster, actions, now + ms}
      end)

    assert time == 30_000
    assert [player.guid] == for({:damage, guid, _, _} <- actions, do: guid)
  end
end
