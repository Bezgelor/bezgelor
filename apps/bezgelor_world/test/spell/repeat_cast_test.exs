defmodule BezgelorWorld.Spell.RepeatCastTest do
  @moduledoc """
  A cast with `repeat_ms` (a script's) runs its last execution again every `repeat_ms` and is never finished
  while it lasts: one ServerSpellStart, a ServerSpellGo with its hits each time, no ServerSpellFinish. A still
  Fire Totem of Gromka's holds its Flamethrower (Spell4 76209: a 22 m cone, damage every 0.5 s, an endless
  spell) on so; cast again each tick, the client drew the cone afresh each time, a flicker.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Spell.Caster

  @flamethrower 76_209
  @pos {0.0, 0.0, 0.0}
  @totem %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: @pos,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 1322,
    difficulty: 0,
    level: 10,
    health: 40_000,
    max_health: 40_000,
    shield: 0,
    max_shield: 0,
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  defp player(guid, position) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 10,
      health: 50_000,
      max_health: 50_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end
    }
  end

  defp kinds(actions, kind), do: for({:to_all, ^kind, _} <- actions, do: kind)

  test "a repeating cast hits every repeat_ms in the one cast and is never finished" do
    inside = player(0x2000_0001, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 8.0))
    world = world([@totem, inside])

    {caster, started} = Caster.cast(Caster.new(), %{spell4_id: @flamethrower, target_id: 0, user_initiated: false, repeat_ms: 500}, @totem, 0)
    assert length(kinds(started, :server_spell_start)) == 1
    [id] = for {:schedule, _, id} <- started, do: id

    {caster, runs} =
      Enum.reduce(1..4, {caster, []}, fn n, {caster, runs} ->
        {caster, actions} = Caster.execute(caster, id, @totem, n * 500, world)
        {caster, runs ++ [actions]}
      end)

    for actions <- runs do
      assert kinds(actions, :server_spell_go) == [:server_spell_go]
      assert kinds(actions, :server_spell_finish) == []
      assert kinds(actions, :server_spell_start) == []
      assert {:schedule, 500, id} in actions
      assert Enum.any?(actions, &match?({:damage, 0x2000_0001, _, _}, &1)), "no hit: #{inspect(actions, limit: 5)}"
      # (each execution reports its hits: the challenges a hit loses, Gromka's Dodge This)
      assert {:spell_success, @flamethrower, [0x2000_0001]} in actions
    end

    assert Map.has_key?(caster.pending, id)
  end

  test "who comes into view later is sent the held cast's start and its first Go, without the hits of that Go" do
    inside = player(0x2000_0001, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 8.0))
    request = %{spell4_id: @flamethrower, target_id: 0, user_initiated: false, repeat_ms: 500}
    {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
    [start] = for {:to_all, :server_spell_start, data} <- started, do: data
    [id] = for {:schedule, _, id} <- started, do: id
    assert [{:server_spell_start, held}] = Caster.held_view(caster)
    assert encode(held) == start

    {caster, first} = Caster.execute(caster, id, @totem, 500, world([@totem, inside]))
    [struck] = for {:to_all, :server_spell_go, data} <- first, do: data
    assert [{:server_spell_start, ^held}, {:server_spell_go, go}] = Caster.held_view(caster)
    assert go.target_infos == []
    assert byte_size(encode(go)) < byte_size(struck)

    # (as it was after the first: a repeat adds nothing)
    {caster, _} = Caster.execute(caster, id, @totem, 1_000, world([@totem, inside]))
    assert [{:server_spell_start, ^held}, {:server_spell_go, ^go}] = Caster.held_view(caster)

    {caster, _} = Caster.interrupt(caster, 0x06, @totem, 1_200)
    assert Caster.held_view(caster) == []

    # (and a cast that isn't held shows a latecomer nothing)
    {caster, _} = Caster.cast(Caster.new(), Map.delete(request, :repeat_ms), @totem, 0)
    assert Caster.held_view(caster) == []
  end

  test "who comes into view later is sent a held cast where its caster has got to, not where it began" do
    request = %{spell4_id: @flamethrower, target_id: 0, user_initiated: false, repeat_ms: 500}
    {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id

    {caster, places} =
      Enum.reduce(1..3, {caster, []}, fn n, {caster, places} ->
        moved = %{@totem | position: {n * 5.0, 1.0, 2.0}, rotation: {n / 2, 0.0, 0.0}}
        {caster, _} = Caster.execute(caster, id, moved, n * 500, world([moved]))
        {caster, places ++ [{moved.position, held_places(caster)}]}
      end)

    for {{x, y, z} = position, held} <- places, {place, yaw, shapes} <- held do
      assert place == position
      assert yaw == x / 10
      # (the cone starts at the caster: its rows have no offset of more than a few metres)
      assert shapes != []
      for shape <- shapes, do: assert(Telegraph.distance(shape, {x, y, z}) < 5.0)
    end
  end

  # `{the caster's place, its yaw, the places of the shapes}` of each packet a latecomer is sent.
  defp held_places(caster) do
    for {_, %{initial_positions: [%{position: at, yaw: yaw}], telegraph_positions: shapes}} <- Caster.held_view(caster),
        do: {at, yaw, Enum.map(shapes, & &1.position)}
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "a repeating cast's cone is placed where its caster faces at each execution" do
    ahead = player(0x2000_0001, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 8.0))
    behind = player(0x2000_0002, Telegraph.point_for_telegraph(@pos, -:math.pi() / 2, 8.0))
    world = world([@totem, ahead, behind])

    {caster, started} = Caster.cast(Caster.new(), %{spell4_id: @flamethrower, target_id: 0, user_initiated: false, repeat_ms: 500}, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id
    {caster, first} = Caster.execute(caster, id, @totem, 500, world)
    assert Enum.any?(first, &match?({:damage, 0x2000_0001, _, _}, &1))
    refute Enum.any?(first, &match?({:damage, 0x2000_0002, _, _}, &1))

    # (turned half round meanwhile, as a Fire Totem does in a stage it spins)
    {_caster, second} = Caster.execute(caster, id, %{@totem | rotation: {:math.pi(), 0.0, 0.0}}, 1_000, world)
    assert Enum.any?(second, &match?({:damage, 0x2000_0002, _, _}, &1))
    refute Enum.any?(second, &match?({:damage, 0x2000_0001, _, _}, &1))
  end

  # (`hold_facing: true`, a script's: Gromka's Shield and Destroy, 76201, a cast on herself with no telegraph, holds
  # the facing she has instead of turning after the players; a tester on the client, 2026-12-07)
  test "a cast with hold_facing holds its caster's facing though it has no telegraph" do
    unit = %{@totem | rotation: {1.25, 0.0, 0.0}}
    request = %{spell4_id: 76_201, target_id: unit.guid, user_initiated: false}
    {_caster, plain} = Caster.cast(Caster.new(), request, unit, 0)
    refute Enum.any?(plain, &match?({:hold_facing, _}, &1))

    {_caster, held} = Caster.cast(Caster.new(), Map.put(request, :hold_facing, true), unit, 0)
    assert {:hold_facing, 1.25} in held

    # (a point: it turns to look at it, Gromka at the middle of her room wherever her Teleport left her)
    {_caster, toward} = Caster.cast(Caster.new(), Map.put(request, :hold_facing, {10.0, 0.0, 0.0}), unit, 0)
    assert [{:hold_facing, yaw}] = for({:hold_facing, _} = a <- toward, do: a)
    assert_in_delta yaw, Telegraph.angle_to(@pos, {10.0, 0.0, 0.0}), 0.0001
    refute_in_delta yaw, 1.25, 0.1
  end

  # (`quiet_repeats: true`, a script's: a Botherbot holds Smashy on every 250 ms as it runs; each Go is a new execution
  # on the client, which started the spell's visuals on it again: a tester, 2026-12-10)
  test "with quiet_repeats a repeat that strikes nobody sends no Go; the first execution and a repeat that strikes do" do
    inside = player(0x2000_0001, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 8.0))
    request = %{spell4_id: @flamethrower, target_id: 0, user_initiated: false, repeat_ms: 500, quiet_repeats: true}
    {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id

    {caster, first} = Caster.execute(caster, id, @totem, 500, world([@totem]))
    assert kinds(first, :server_spell_go) == [:server_spell_go], "the first execution sends its Go"

    {caster, empty} = Caster.execute(caster, id, @totem, 1_000, world([@totem]))
    assert kinds(empty, :server_spell_go) == []
    assert {:schedule, 500, id} in empty

    {_caster, struck} = Caster.execute(caster, id, @totem, 1_500, world([@totem, inside]))
    assert kinds(struck, :server_spell_go) == [:server_spell_go]
    assert Enum.any?(struck, &match?({:damage, 0x2000_0001, _, _}, &1))

    # (without it, every repeat sends its Go)
    {caster, started} = Caster.cast(Caster.new(), Map.delete(request, :quiet_repeats), @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id
    {caster, _} = Caster.execute(caster, id, @totem, 500, world([@totem]))
    {_caster, loud} = Caster.execute(caster, id, @totem, 1_000, world([@totem]))
    assert kinds(loud, :server_spell_go) == [:server_spell_go]
  end

  test "without repeat_ms the cast runs once" do
    {caster, started} = Caster.cast(Caster.new(), %{spell4_id: @flamethrower, target_id: 0, user_initiated: false}, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id
    {caster, actions} = Caster.execute(caster, id, @totem, 0, world([@totem]))
    refute Enum.any?(actions, &match?({:schedule, _, ^id}, &1))
    refute Map.has_key?(caster.pending, id)
  end
end
