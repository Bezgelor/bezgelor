defmodule BezgelorWorld.Spell.GroundTargetTest do
  @moduledoc """
  Ground-targeted casts (Spell4TargetMechanics targetType 4): the client sends the point the player
  placed (ClientMoveToCast, ClientCastObjectiveAbility, ClientItemUse) and draws the spell's
  target-placed telegraphs at the cast's field position. Real client data: Fear Fetish Mojo (34610,
  quest 6667, a 5 m circle, Spell4Telegraph 11182 and 4790, targetTypeFlags 0x2), GOOP Cannon
  (36528, quest 6975, a Proxy aimed at the primary target), Kick (Spell4Base 38017, aimed at a unit).
  See docs/research/2026-10-21-ground-targeted-casts.md.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @fear_fetish_mojo 34_610
  @goop_cannon 36_528
  @goop_proxy 69_964
  @kick 38_017

  @unit %{
    guid: 0x2000_0001,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    type: :player
  }
  # 12 m from the caster: within the Fetish's 20 m range.
  @point {112.0, 0.5, 100.0}
  defp world, do: %{units_near: fn _, _ -> [] end, unit: fn _ -> nil end}

  defp cast_id(actions), do: hd(for {:schedule, _, id} <- actions, do: id)

  defp packet(actions, op), do: hd(for {_, ^op, bin} <- actions, do: bin)

  test "the spells are ground-targeted by their target mechanic; Kick is not" do
    {:ok, fetish} = Store.get(:spells, @fear_fetish_mojo)
    {:ok, goop} = Store.get(:spells, @goop_cannon)
    {:ok, kick} = Store.get_spell4_for_tier(@kick, 1)

    assert Store.spell4_target_type(fetish) == 4
    assert Store.spell4_target_type(goop) == 4
    refute Store.spell4_target_type(kick) == 4
  end

  test "34610 placed 12 m away: the start's field position, the go's destination and both circles are at the point" do
    request = %{spell4_id: @fear_fetish_mojo, client_cast_id: 7, ground_position: @point}
    {caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)

    start = Decode.start(packet(actions, :server_spell_start))
    assert start.spell4_id == @fear_fetish_mojo
    assert start.field_position == @point

    {_caster, actions} = Caster.execute(caster, cast_id(actions), @unit, 1_000, world())
    go = Decode.go(packet(actions, :server_spell_go))

    assert go.primary_destination == @point
    assert Enum.sort(Enum.map(go.telegraphs, & &1.telegraph_id)) == [4790, 11_182]
    assert Enum.all?(go.telegraphs, &(&1.position == @point))
  end

  test "the player's own press (confirm_cast) is confirmed at the point; the others' start too" do
    request = %{
      spell4_id: @fear_fetish_mojo,
      client_cast_id: 7,
      confirm_cast: true,
      ground_position: @point
    }

    {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)

    # (After the field unit it is aimed at: FieldUnitTest.)
    assert [
             {:spawn_field_unit, _field},
             {:to_caster, :server_spell_confirm_cast, confirm},
             {:to_others, :server_spell_start, start} | _
           ] = actions

    assert %{client_cast_id: 7, position: @point} = Decode.confirm(confirm)
    assert Decode.start(start).field_position == @point
  end

  test "without a point (or with one for a spell aimed at a unit) the cast stays at the caster" do
    for request <- [
          %{spell4_id: @fear_fetish_mojo, client_cast_id: 7},
          %{spell4_base_id: @kick, client_cast_id: 7, ground_position: @point}
        ] do
      {caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)

      assert Decode.start(packet(actions, :server_spell_start)).field_position == @unit.position,
             inspect(request)

      {_caster, actions} = Caster.execute(caster, cast_id(actions), @unit, 1_000, world())
      go = Decode.go(packet(actions, :server_spell_go))
      assert go.primary_destination == @unit.position
      assert Enum.all?(go.telegraphs, &(&1.position == @unit.position))
    end
  end

  test "a point farther than the spell's range and 5 m is pulled back onto that circle" do
    request = %{
      spell4_id: @fear_fetish_mojo,
      client_cast_id: 7,
      ground_position: {160.0, 3.0, 100.0}
    }

    {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)

    # Range 20 m + 5 m, along the line to the point; the point's height is kept.
    assert {x, 3.0, z} = Decode.start(packet(actions, :server_spell_start)).field_position
    assert_in_delta x, 125.0, 0.001
    assert_in_delta z, 100.0, 0.001
  end

  test "a proxied cast does not need the point checked again: it inherits its parent's" do
    # (A cast with no `user_initiated: false` would be checked against its own target mechanic.)
    request = %{spell4_id: @goop_proxy, ground_position: @point, user_initiated: false}
    {_caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)
    assert Decode.start(packet(actions, :server_spell_start)).field_position == @point
  end

  test "GOOP Cannon at no unit: its Proxy aimed at the primary target casts 69964 once, at the point" do
    request = %{spell4_id: @goop_cannon, client_cast_id: 7, ground_position: @point}
    {caster, actions} = Caster.cast(Caster.new(), request, @unit, 1_000)
    id = cast_id(actions)

    # Multiphase: run its executions until the Proxy's phase has run.
    {proxied, _} =
      Enum.reduce_while(1..8, {[], caster}, fn _, {_, caster} ->
        {caster, actions} = Caster.execute(caster, id, @unit, 5_000, world())

        delayed = for {:delayed_cast, _, %{spell4_id: @goop_proxy} = r} <- actions, do: r

        started =
          for {_, :server_spell_start, bin} <- actions,
              s = Decode.start(bin),
              s.spell4_id == @goop_proxy,
              do: s

        if delayed != [] or started != [],
          do: {:halt, {{delayed, started}, caster}},
          else: {:cont, {[], caster}}
      end)

    assert {delayed, started} = proxied

    case {delayed, started} do
      # (Later, as the goop lands: at the unit placed at the point.)
      {[r], []} -> assert r.ground_position == @point and r.target_id == r.field_unit.guid
      {[], [s]} -> assert s.field_position == @point
    end
  end
end
