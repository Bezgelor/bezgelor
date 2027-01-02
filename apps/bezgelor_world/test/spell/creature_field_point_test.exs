defmodule BezgelorWorld.Spell.CreatureFieldPointTest do
  @moduledoc """
  A creature's spell for a point (Spell4TargetMechanics targetType 4, 7 or 8) is drawn by the client at the cast's field
  position (WildStar64.exe 0x140541130, docs/research/2026-10-21-ground-targeted-casts.md). The server tested the hit where
  the creature's target had stood and named the creature's own place as the field position, so the Elderoot Tendril of the
  Everstar Grove (52367, Spell4 54518) showed its circle round itself and struck a player outside it (GitHub #4981).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Hazards

  @tendril 52_367
  @strike 54_518
  @home {0.0, 0.0, 0.0}
  @creature 0x4000_0100
  @player 0x2000_0001

  @unit %{
    guid: @creature,
    type: :creature,
    entity_type: 0,
    position: @home,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 218,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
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

  defp player(position) do
    %{
      guid: @player,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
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
        _low, high -> high
      end
    }
  end

  # What the zone casts for a tendril that a player comes near to.
  defp strike_at(position) do
    tendril = %{
      entity: %Entity{
        guid: @creature,
        type: :creature,
        creature_id: @tendril,
        position: @home,
        health: 100,
        max_health: 100
      },
      ai: AI.new(@home, wander_enabled: false)
    }

    near = %{@player => %{position: position, alive?: true, hit_radius: 1.0, faction: 167}}
    assert {_, [{@creature, %{spell4_id: @strike} = request}]} = Hazards.cast(tendril, near, 0)
    request
  end

  defp aimed(spell4_id, position),
    do: %{
      spell4_id: spell4_id,
      target_id: @player,
      target_position: position,
      user_initiated: false
    }

  # The cast of `request` with the player at `later` from its first execution on: its start, how often it hit the player,
  # and where it moved its caster (nil: nowhere).
  defp run(request, later) do
    {caster, actions} = Caster.cast(Caster.new(), request, @unit, 0)
    [start | _] = for {_, :server_spell_start, bin} <- actions, do: Decode.start(bin)
    {actions, unit} = steps(caster, @unit, player(later), 0, [])
    {start, hits(actions), if(unit.position != @home, do: unit.position)}
  end

  defp steps(caster, unit, player, now, done) do
    [id | _] = Map.keys(caster.pending)
    {caster, actions} = Caster.execute(caster, id, unit, now, world([unit, player]))

    unit =
      case for({:forced_move, @creature, place} <- actions, do: place) do
        [place | _] -> %{unit | position: place}
        [] -> unit
      end

    case for({:schedule, delay, ^id} <- actions, do: delay) do
      [delay | _] -> steps(caster, unit, player, now + delay, done ++ actions)
      [] -> {done ++ actions, unit}
    end
  end

  defp hits(actions) do
    Enum.sum(
      for action <- actions do
        case action do
          {:damage, @player, _, _} -> 1
          {:impact, _ms, @player, landed, _} -> hits(landed)
          _ -> 0
        end
      end
    )
  end

  test "the tendril's spell is one for a point, its circle at the field position" do
    {:ok, spell4} = Store.get(:spells, @strike)
    assert Store.spell4_target_type(spell4) == 4
    assert [%{targetTypeFlags: 0x8, param00: 6.0}] = Store.get_spell4_telegraphs(@strike)
  end

  test "the tendril strikes who stands in the circle it shows, and nobody outside it" do
    request = strike_at({5.0, 0.0, 0.0})

    struck =
      for x <- [-9.0, -3.0, 0.0, 5.0, 10.0, 13.0, 20.0] do
        {start, hits, _} = run(request, {x, 0.0, 0.0})
        # (a player is in a circle that half their hit radius reaches into)
        inside? = Telegraph.distance(start.field_position, {x, 0.0, 0.0}) <= 6.5

        assert hits > 0 == inside?,
               "#{hits} hits at #{x} m, the circle is at #{inspect(start.field_position)}"

        hits > 0
      end

    assert true in struck and false in struck
  end

  test "the tendril comes up in its circle, not beside a player who has left it" do
    {start, 0, place} = run(strike_at({5.0, 0.0, 0.0}), {20.0, 0.0, 0.0})
    assert place, "it did not move"
    assert_in_delta Telegraph.distance(place, start.field_position), 1.5, 0.01
  end

  # An ordinary creature's: the Skug's Deep Bore (38993, a 5 m circle at its target, targetType 4).
  test "so does a creature in a fight: Deep Bore" do
    from = {12.0, 0.0, 0.0}
    {start, hits, place} = run(aimed(38_993, from), from)
    assert start.field_position == from
    assert hits > 0
    assert_in_delta Telegraph.distance(place, from), 1.5, 0.01

    {start, hits, place} = run(aimed(38_993, from), {12.0, 0.0, 12.0})
    assert start.field_position == from
    assert hits == 0
    assert_in_delta Telegraph.distance(place, from), 1.5, 0.01
  end

  # Laser Barrage (41187, targetType 3): a spell for a unit.
  test "a spell for a unit keeps its creature's place as the field position" do
    {start, _, _} = run(aimed(41_187, {10.0, 0.0, 0.0}), {10.0, 0.0, 0.0})
    assert start.field_position == @home
  end

  test "so does a spell for a point that is not aimed at another unit, or is placed again from its creature" do
    at = {12.0, 0.0, 0.0}

    for request <- [
          %{spell4_id: 38_993, target_id: @creature, user_initiated: false},
          Map.put(aimed(38_993, at), :track, true),
          Map.put(aimed(38_993, at), :turning, true),
          Map.put(aimed(38_993, at), :repeat_ms, 500)
        ] do
      {_, actions} = Caster.cast(Caster.new(), request, @unit, 0)
      [start] = for {_, :server_spell_start, bin} <- actions, do: Decode.start(bin)
      assert start.field_position == @home, inspect(request)
    end
  end
end
