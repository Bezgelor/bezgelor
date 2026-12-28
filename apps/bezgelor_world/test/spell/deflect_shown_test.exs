defmodule BezgelorWorld.Spell.DeflectShownTest do
  @moduledoc """
  A target that deflects every effect of a cast is left out of ServerSpellGo and named in
  ServerSpellMissed (0x07FB) with reason 0, the client's Dodge miss type.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster

  # Stalker Frenzy (Spell4Base 21613, tier spell 36009): its one effect on a target is damage
  # (the other, a proxy, has target flags 1: the caster), so a target that deflects it has nothing left.
  @frenzy 21613
  # Warrior Kick (38017): damage and a stun; only the damage can be deflected.
  @smackdown_hit 15_997
  @player %{
    guid: 0x2000_0001,
    position: {4106.0, -683.9, -5235.0},
    rotation: {1.5, 0.0, 0.0},
    faction: 166,
    level: 3,
    properties: %{35 => 500.0}
  }

  defp mob(n, properties) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position:
        BezgelorCore.Telegraph.point_for_telegraph(
          @player.position,
          1.5 + :math.pi() / 2,
          3.0 + n
        ),
      hit_radius: 1.0,
      faction: 171,
      level: 3,
      health: 250,
      max_health: 250,
      shield: 0,
      max_shield: 0,
      properties: properties,
      alive?: true
    }
  end

  defp frenzy(units), do: cast(@frenzy, units)

  defp cast(base, units) do
    world = %{units_near: fn _, _ -> units end}

    {caster, [_, {:schedule, delay, id} | _]} =
      Caster.cast(Caster.new(), %{spell4_base_id: base}, @player, 0)

    {_caster, actions} = Caster.execute(caster, id, @player, delay, world)
    {id, actions}
  end

  defp misses(payload) do
    r = PacketReader.new(payload)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {entries, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, reason, r} = PacketReader.read_bits(r, 4)
        {:ok, time, r} = PacketReader.read_uint32(r)
        {{unit, reason, time}, r}
      end)

    {cast_id, entries}
  end

  test "a deflected target is named in 0x07FB for the cast, after its Go" do
    # Base deflect chance (property 101) 1.0: every hit on it is deflected.
    {id, actions} = frenzy([mob(1, %{101 => 1.0})])

    names = Enum.map(actions, &elem(&1, 1))
    go = Enum.find_index(names, &(&1 == :server_spell_go))
    missed = Enum.find_index(names, &(&1 == :server_spell_remove))
    assert go != nil and missed != nil and missed > go

    {:to_all, :server_spell_remove, payload} = Enum.at(actions, missed)
    assert misses(payload) == {id, [{0x4000_0001, 0, 0}]}
  end

  test "a target that is hit is not named" do
    {_id, actions} = frenzy([mob(1, %{})])

    assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
    refute Enum.any?(actions, &match?({:to_all, :server_spell_remove, _}, &1))
  end

  test "a target still in the Go is not named, though one of its effects was deflected" do
    # The second effect of Smackdown's hit (29541) lands on the deflecting mob, so the Go lists it and the miss
    # would contradict it. (Kick itself cannot be deflected: DamageCalculator.hit_rules/1.)
    {_id, actions} = cast(@smackdown_hit, [mob(1, %{101 => 1.0})])

    assert Enum.any?(actions, &match?({:to_all, :server_combat_log, _}, &1))
    assert Enum.any?(actions, &match?({:to_all, :server_spell_go, _}, &1))
    refute Enum.any?(actions, &match?({:to_all, :server_spell_remove, _}, &1))
  end
end
