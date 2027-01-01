defmodule BezgelorWorld.Combat.TransferenceTickAmountsTest do
  @moduledoc """
  The amounts a tick of a Transference (effect type 5: damage that heals its caster, the Stalker's Nano Virus) tells the
  client: the damage to health, and what the target's shield and absorb took. The client's FloatText adds the shield
  damage to the number it shows, so a raw damage there made a tick of 130 show as 309.

  A tick may go as a Damage entry (type 3) or as a Transference entry (type 15); each is read here in the order the
  client unpacks it (0x14009f280 and 0x14009f6b0).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.Caster

  @player 1
  @creature 2
  # Nano Virus's damage over time.
  @spell4 70_744
  @shield_mitigation_max 175

  test "a tick on a target with no shield and no absorb tells none of either" do
    assert {%{shield: 0, absorption: 0, overkill: 0, glance: 0} = entry, dealt} = tick(victim())
    assert dealt > 0
    assert entry.damage == dealt
  end

  test "a tick on a shielded and absorbing target tells what each took" do
    {_entry, total} = tick(victim())
    shield = div(total, 4)

    target =
      victim(%{
        shield: shield,
        max_shield: shield,
        absorb: 3,
        properties: %{42 => 0.0, @shield_mitigation_max => 1.0}
      })

    assert {%{shield: ^shield, absorption: 3, overkill: 0, glance: 0} = entry, dealt} =
             tick(target)

    assert dealt == total - shield - 3
    assert entry.damage == dealt
  end

  defp victim(attrs \\ %{}) do
    Map.merge(
      %{
        guid: @creature,
        type: :creature,
        level: 20,
        health: 1_000_000,
        max_health: 1_000_000,
        shield: 0,
        max_shield: 0,
        absorb: 0,
        alive?: true,
        properties: %{42 => 0.0}
      },
      attrs
    )
  end

  # One tick on `target`: its combat log entry and the health it took.
  defp tick(target) do
    caster = %{
      guid: @player,
      type: :player,
      level: 20,
      health: 1_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      alive?: true,
      properties: %{}
    }

    effect = %{
      id: 2,
      effectType: 5,
      damageType: 2,
      dataBits02: float_bits(1.0),
      dataBits03: 500,
      dataBits05: float_bits(1.0),
      tickTime: 1_000,
      durationTime: 5_000
    }

    aura = %{
      effect_unique_id: 8,
      caster_guid: @player,
      spell4_id: @spell4,
      periodic: %{effect: effect, spell4: %{id: @spell4}, caster: caster, tick_ms: 1_000}
    }

    actions = Caster.periodic_tick(aura, target, random: fn _low, high -> high - 1 end)
    [entry] = for {:to_all, :server_combat_log, bin} <- actions, entry = amounts(bin), do: entry
    {entry, Enum.sum(for {:damage, @creature, n, _source} <- actions, do: n)}
  end

  defp float_bits(f), do: :binary.decode_unsigned(<<f::float-32>>)

  defp amounts(bin) do
    {:ok, type, r} = PacketReader.read_bits(PacketReader.new(bin), 6)

    case type do
      3 ->
        fields(r, damage: 32, raw: 32, shield: 32, absorption: 32, overkill: 32, glance: 32)

      15 ->
        fields(r,
          damage: 32,
          damage_type: 3,
          shield: 32,
          absorption: 32,
          overkill: 32,
          glance: 32
        )

      _ ->
        nil
    end
  end

  defp fields(reader, layout) do
    {fields, _reader} =
      Enum.map_reduce(layout, reader, fn {name, bits}, reader ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {{name, value}, reader}
      end)

    Map.new(fields)
  end
end
