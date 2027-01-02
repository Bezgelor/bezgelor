defmodule BezgelorWorld.Spell.ChannelGoTelegraphTest do
  @moduledoc """
  A player's channeled cast sends no TelegraphPositions in its ServerSpellGo: the client draws
  the channel's telegraph on the caster, and a position in the Go left a second, fixed copy
  where the channel began (`Caster.go_telegraph_positions/3`). Creatures' casts and a
  player's other casts keep them. (Annihilation's channel names its field's in its start:
  annihilation_field_test.exs.)
  """
  # The switch that restores the positions is application config.
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode

  # Spell4 25537 (Spell4Base 12126): a Channeled cast (3 s cast, 5 s channel) with one telegraph.
  @channel 25_537
  # Warrior Kick (Spell4Base 38017): a Normal cast with telegraph 168 (spell_damage_test.exs).
  @kick 38_017

  @pos {100.0, 0.0, 100.0}
  @player %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    position: @pos,
    rotation: {1.5, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 3,
    health: 300,
    max_health: 300,
    properties: %{35 => 1_000.0}
  }
  @creature %{@player | guid: 0x4000_0001, type: :creature, entity_type: 0, faction: 171, properties: %{}}

  defp world do
    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end,
      effect_id: fn -> 1 end
    }
  end

  # The telegraphs of the first ServerSpellGo of a cast's first execution.
  defp go_telegraphs(unit, request) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    {:schedule, delay, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
    {_caster, actions} = Caster.execute(caster, id, unit, delay, world())
    [go] = for {_, :server_spell_go, bin} <- actions, do: bin
    SpellPacketDecode.go(go).telegraphs
  end

  test "a player's channeled cast has no telegraph positions in its Go" do
    assert go_telegraphs(@player, %{spell4_id: @channel}) == []
  end

  test "a creature's channeled cast keeps them" do
    assert [_ | _] = go_telegraphs(@creature, %{spell4_id: @channel})
  end

  test "a player's cast that is not a channel keeps them" do
    assert [%{telegraph_id: 168}] = go_telegraphs(@player, %{spell4_base_id: @kick})
  end
end
