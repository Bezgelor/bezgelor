defmodule BezgelorWorld.Spell.StartCasterPositionTest do
  @moduledoc """
  The ServerSpellStart and ServerSpellConfirmCast of a pressed Telekinetic Strike name the caster's
  InitialPosition as primary target (0x2), not as caster (0x1) (`Caster.start_initial_positions/2`).

  The client draws a TelegraphDamage row with 0x1000 (not 0x4000) at each InitialPosition whose
  TargetFlags share a bit with the row's targetTypeFlags, fixed there, and its other caster rows on
  the caster (WildStar64.exe 0x140546e60). The Esper's Telekinetic Strike draws row 125 on the
  caster and row 133 (0x1000) at the caster's InitialPosition: with 0x1 in the start, a player who
  moved during the 1.25 s cast saw 133 stay where the cast began beside 125 following them.
  """
  # The switch that restores the old flags is application config.
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Test.SpellPacketDecode

  # Esper Telekinetic Strike, Spell4 32893 (Spell4Base 19102): Normal cast, 1250 ms.
  @telekinetic_strike 32_893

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

  defp start(unit, request) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    {caster, actions}
  end

  # The packet the caster's own client starts the cast from (ConfirmCast for a pressed ability,
  # ServerSpellStart otherwise), decoded.
  defp own_start(actions) do
    case for({:to_caster, :server_spell_confirm_cast, bin} <- actions, do: bin) do
      [bin] -> SpellPacketDecode.confirm(bin)
      [] -> SpellPacketDecode.start(hd(for {_, :server_spell_start, bin} <- actions, do: bin))
    end
  end

  # The telegraph rows the client pins at a fixed InitialPosition while the spell is casting
  # (spell state 2: displayFlags 0x4), as 0x140546e60 matches them.
  defp pinned_while_casting(spell4_id, initial_positions) do
    for td <- Store.get_spell4_telegraphs(spell4_id),
        flags = Map.get(td, :telegraphDamageFlags, 0),
        band(flags, 0x140) == 0,
        band(Map.get(td, :displayFlags, 0), 0x4) != 0,
        band(flags, 0x1000) != 0 and band(flags, 0x4000) == 0,
        target_type = Map.get(td, :targetTypeFlags, 0),
        Enum.any?(initial_positions, fn p ->
          band(p.flags, target_type) != 0 or (target_type == 0 and band(p.flags, 0x2) != 0)
        end),
        do: td.id
  end

  test "Telekinetic Strike has a row on the caster and a 0x1000 row of the same shape" do
    rows = Map.new(Store.get_spell4_telegraphs(@telekinetic_strike), &{&1.id, &1})
    assert band(rows[125].telegraphDamageFlags, 0x1000) == 0 and rows[125].targetTypeFlags == 1
    assert band(rows[133].telegraphDamageFlags, 0x1000) != 0 and rows[133].targetTypeFlags == 1
  end

  test "a player's Telekinetic Strike start pins no telegraph where the cast began" do
    {_caster, actions} = start(@player, %{spell4_id: @telekinetic_strike})
    packet = own_start(actions)

    assert [%{unit_id: 0x2000_0001, flags: 0x2, position: position}] = packet.initial_positions
    assert position == @pos
    assert pinned_while_casting(@telekinetic_strike, packet.initial_positions) == []
  end

  test "a pressed Telekinetic Strike's ConfirmCast pins none either" do
    request = %{spell4_id: @telekinetic_strike, client_cast_id: 7, confirm_cast: true}
    {_caster, actions} = start(@player, request)
    packet = own_start(actions)

    assert packet.client_cast_id == 7
    assert pinned_while_casting(@telekinetic_strike, packet.initial_positions) == []

    [others] = for {:to_others, :server_spell_start, bin} <- actions, do: bin
    assert pinned_while_casting(@telekinetic_strike, SpellPacketDecode.start(others).initial_positions) == []
  end

  test "the Go names the caster as caster again, where the strike went off" do
    {caster, actions} = start(@player, %{spell4_id: @telekinetic_strike})
    {:schedule, delay, id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
    moved = %{@player | position: {110.0, 0.0, 104.0}}
    {_caster, actions} = Caster.execute(caster, id, moved, delay, world())
    [go] = for {_, :server_spell_go, bin} <- actions, do: SpellPacketDecode.go(bin)

    assert [%{flags: 0x3, position: position}] = go.initial_positions
    assert position == moved.position
  end

  test "a creature's start keeps both bits" do
    {_caster, actions} = start(@creature, %{spell4_id: @telekinetic_strike})
    [bin] = for {_, :server_spell_start, bin} <- actions, do: bin
    assert [%{flags: 0x3}] = SpellPacketDecode.start(bin).initial_positions
  end
end
