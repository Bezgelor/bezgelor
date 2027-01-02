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
  alias BezgelorWorld.Spell.{Auras, Caster}
  alias BezgelorWorld.Zone.Hazards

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

  # Every cast the server holds on, `{spell, repeat_ms, aimed at}`: the hazards' of the designed list, then the scripts'
  # (Fragment Zero's beams, an Exanite Shard's blade, the Tethered Organisms' beam to their portal, Gromka's totems, two
  # of Super-Invulnotron's, the Squirg Run's hazard, an opponent's ropes in the Super Brawl).
  defp held_casts do
    hazards =
      for {_creature, %{hold_ms: ms, spell: spell}} <- Hazards.all(), do: {spell, ms, :self}

    hazards ++
      [
        {78_327, 250, :self},
        {51_860, 100, :self},
        {81_640, 1_000, :portal},
        {@flamethrower, 500, nil},
        {78_985, 500, :self},
        {77_081, 2_000, :self},
        {87_325, 500, :self},
        {75_272, 500, :self}
      ]
  end

  @portal %{@totem | guid: 0x4000_0200, position: {4.0, 0.0, 0.0}}
  @held_minutes 3

  # (by then a visual with a time of its own, an Exanite Shard's 300 ms on who it struck, comes and goes evenly)
  @settled_ms 4_000

  # Holds the cast on for some minutes of its own time with a player in its area, and keeps the auras of every unit as
  # the zone does: `{spell, visuals on each unit once it has settled, the same at the end}`.
  defp hold_on({spell, every_ms, aimed_at}) do
    guid = %{self: @totem.guid, portal: @portal.guid, nil: 0}[aimed_at]
    inside = player(0x2000_0001, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 1.0))
    world = world([@totem, @portal, inside])

    request = %{
      spell4_id: spell,
      target_id: guid,
      user_initiated: false,
      repeat_ms: every_ms,
      quiet_repeats: true,
      track: true
    }

    {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id

    hold = {caster, id, every_ms, world}
    early = auras_after(hold, div(@settled_ms, every_ms))
    {spell, early, auras_after(hold, div(@held_minutes * 60_000, every_ms))}
  end

  # How many visuals (Fluff auras) each unit has after `times` executions.
  defp auras_after({caster, id, every_ms, world}, times) do
    {_caster, units} =
      Enum.reduce(1..times, {caster, %{}}, fn n, {caster, units} ->
        now = n * every_ms
        {caster, actions} = Caster.execute(caster, id, @totem, now, world)
        assert {:schedule, every_ms, id} in actions, "not held on after #{n} executions"
        units = Map.new(units, fn {guid, auras} -> {guid, elem(Auras.expire(auras, now), 0)} end)
        landed = for {:apply_aura, guid, aura} <- actions, do: {guid, aura}

        {caster,
         Enum.reduce(landed, units, fn {guid, aura}, units ->
           {auras, _events} = Auras.add(Map.get(units, guid, %{}), aura, now)
           Map.put(units, guid, auras)
         end)}
      end)

    Map.new(units, fn {guid, auras} -> {guid, Enum.count(auras, &(elem(&1, 1).type == 0x11))} end)
  end

  test "every held cast leaves as many visuals after minutes as after seconds" do
    rows = for held <- held_casts(), do: hold_on(held)

    assert [] ==
             for({spell, early, _} <- rows, early |> Map.values() |> Enum.sum() == 0, do: spell),
           "held casts that show nothing here, so they prove nothing"

    grown = for {_, early, late} = row <- rows, early != late, do: row

    assert grown == [],
           "spell, visuals on each unit after #{@settled_ms} ms, and after #{@held_minutes} minutes"
  end

  test "a held cast's endless visual is on its unit once, and again after it was taken off" do
    for {spell, aimed_at} <- [{35_997, :self}, {83_281, :self}, {81_640, :portal}] do
      guid = %{self: @totem.guid, portal: @portal.guid}[aimed_at]

      request = %{
        spell4_id: spell,
        target_id: guid,
        user_initiated: false,
        repeat_ms: 250,
        quiet_repeats: true,
        track: true
      }

      {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
      [id] = for {:schedule, _, id} <- started, do: id
      world = world([@totem, @portal])

      visual = fn caster, now ->
        {caster, actions} = Caster.execute(caster, id, @totem, now, world)
        assert [aura] = for({:apply_aura, ^guid, aura} <- actions, do: aura)
        {caster, aura}
      end

      {caster, first} = visual.(caster, 250)
      {caster, second} = visual.(caster, 500)
      {_caster, third} = visual.(caster, 750)

      assert {on, [{:added, _}]} = Auras.add(%{}, first, 250)
      assert Auras.add(on, second, 500) == {on, []}, "spell #{spell}"

      # (taken off meanwhile, a repeat shows it again)
      {off, [_]} = Auras.remove(on, {:spell4, spell}, :removed)
      assert {again, [{:added, _}]} = Auras.add(off, third, 750)
      assert map_size(again) == 1
    end
  end

  test "only the same endless visual of a held cast is left out: another row, another kind, or a time of its own is put on" do
    held = %{
      effect_unique_id: 1,
      effect_id: 175_000,
      spell4_id: 35_997,
      type: 0x11,
      cc_state: nil,
      caster_guid: @totem.guid,
      cast_id: 7,
      duration: 0xFFFF_FFFF,
      held_on: true
    }

    {on, _} = Auras.add(%{}, held, 0)
    assert Auras.add(on, %{held | effect_unique_id: 2}, 250) == {on, []}

    for other <- [%{effect_id: 175_001}, %{type: 0x04}, %{duration: 300}] do
      again = held |> Map.put(:effect_unique_id, 2) |> Map.merge(other)
      assert {both, [{:added, _}]} = Auras.add(on, again, 250), inspect(other)
      assert map_size(both) == 2
      # (and of two that are not endless visuals, both stay as well)
      if other[:effect_id] == nil do
        {first, _} = Auras.add(%{}, Map.put(again, :effect_unique_id, 3), 0)
        assert first |> Auras.add(again, 250) |> elem(0) |> map_size() == 2, inspect(other)
      end
    end
  end

  # (Darkwitch Gurka's Afflicted Soil and Trogun's fissures: a field ticks by `repeat_ms` too, and ends by its own time)
  test "the auras of a field are not those of a held cast" do
    for spell <- [44_303, 52_014] do
      request = %{spell4_id: spell, target_id: @totem.guid, user_initiated: false, field: true}
      {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
      [{ms, id}] = for {:schedule, ms, id} <- started, do: {ms, id}
      {caster, first} = Caster.execute(caster, id, @totem, ms, world([@totem]))
      assert [{:schedule, tick, ^id}] = for({:schedule, _, ^id} = again <- first, do: again)
      {_caster, second} = Caster.execute(caster, id, @totem, ms + tick, world([@totem]))

      assert [_ | _] = auras = for({:apply_aura, _, aura} <- first ++ second, do: aura)
      refute Enum.any?(auras, &Map.has_key?(&1, :held_on)), "spell #{spell}"
    end
  end

  # (a field that a player lays ticks as it ends, `RestrictorFieldTest`; no log shows that a creature's does)
  test "a creature's field does not tick as it ends" do
    for spell <- [44_303, 87_230] do
      {:ok, %{duration: duration}} = BezgelorData.Store.get(:spells, spell)
      request = %{spell4_id: spell, target_id: @totem.guid, user_initiated: false, field: true}
      {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
      [{ms, id}] = for {:schedule, ms, id} <- started, do: {ms, id}

      ticks =
        Stream.unfold({caster, ms}, fn
          nil ->
            nil

          {caster, now} ->
            {caster, actions} = Caster.execute(caster, id, @totem, now, world([@totem]))
            next = for {:schedule, tick, ^id} <- actions, do: {caster, now + tick}
            {now - ms, List.first(next)}
        end)
        |> Enum.take(1_000)

      tick = Enum.at(ticks, 1)
      assert {spell, rem(duration, tick)} == {spell, 0}
      assert {spell, ticks} == {spell, Enum.to_list(0..(duration - tick)//tick)}
    end
  end

  test "an aura of a cast that is not held on goes on as before" do
    request = %{spell4_id: 35_997, target_id: @totem.guid, user_initiated: false}
    {caster, started} = Caster.cast(Caster.new(), request, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id
    {_caster, actions} = Caster.execute(caster, id, @totem, 0, world([@totem]))
    assert [_ | _] = auras = for({:apply_aura, _, aura} <- actions, do: aura)
    refute Enum.any?(auras, &Map.has_key?(&1, :held_on))

    # (the same row twice in one cast: both are kept)
    [aura | _] = auras
    {on, _} = Auras.add(%{}, aura, 0)

    {both, [{:added, _}]} =
      Auras.add(on, %{aura | effect_unique_id: aura.effect_unique_id + 1}, 250)

    assert map_size(both) == 2
  end

  test "without repeat_ms the cast runs once" do
    {caster, started} = Caster.cast(Caster.new(), %{spell4_id: @flamethrower, target_id: 0, user_initiated: false}, @totem, 0)
    [id] = for {:schedule, _, id} <- started, do: id
    {caster, actions} = Caster.execute(caster, id, @totem, 0, world([@totem]))
    refute Enum.any?(actions, &match?({:schedule, _, ^id}, &1))
    refute Map.has_key?(caster.pending, id)
  end
end
