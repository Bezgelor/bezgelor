defmodule BezgelorWorld.Spell.PeriodicTickAnnounceTest do
  @moduledoc """
  A damage-over-time tick goes to the clients as ServerSpellEffectResultAnnounce (the client makes
  the floating number and the combat log line from it) when the client can attach it to the cast:
  an aura of a single cast, a damage effect type, a caster still in the zone. Any other tick keeps
  its combat log entry, marked periodic. Atomic Surge's damage over time (Spell4 38514, effect
  82888: Damage every second for 4 s) on a creature.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @atomic_surge_dot 38_514
  @dot_effect 82_888

  defp warrior do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 6,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: 1,
      vitals: %{15 => 1000.0, 6 => 100.0},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp creature do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: BezgelorCore.Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 3.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 3,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{},
      interrupt_armor: 0
    }
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      # No deflect, no critical hit.
      random: fn
        1, 10_000 -> 9_999
        low, _high -> low
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # The DoT aura Atomic Surge's damage over time puts on the creature, as the caster ran it.
  defp dot_aura do
    unit = warrior()
    mob = creature()
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @atomic_surge_dot, target_id: mob.guid}, unit, 0)
    [{:schedule, delay, id}] = for {:schedule, _, _} = a <- actions, do: a
    {_caster, actions} = Caster.execute(caster, id, unit, delay, world([unit, mob]))
    [aura] = for {:apply_aura, guid, aura} <- actions, guid == mob.guid, do: aura
    aura
  end

  defp tick(aura, opts), do: Caster.periodic_tick(aura, creature(), opts ++ [random: world([]).random])

  defp sent(actions), do: for({:to_all, opcode, bin} <- actions, do: {opcode, bin})

  # ServerCombatLog's damage entry: type (6 bits), six uint32, then vulnerable, killed, periodic.
  defp periodic_bit(log) do
    {:ok, 3, reader} = PacketReader.read_bits(PacketReader.new(log), 6)
    reader = Enum.reduce(1..6, reader, fn _, r -> elem(PacketReader.read_uint32(r), 2) end)
    {:ok, _vulnerable, reader} = PacketReader.read_bits(reader, 1)
    {:ok, _killed, reader} = PacketReader.read_bits(reader, 1)
    {:ok, periodic, _reader} = PacketReader.read_bits(reader, 1)
    periodic
  end

  test "the DoT aura names its single cast and its Damage effect" do
    aura = dot_aura()
    assert aura.cast_id > 0
    assert aura.single_cast
    assert aura.periodic.effect.id == @dot_effect
    assert aura.periodic.effect.effectType == 8
  end

  test "a tick of a single cast's DoT, its caster in the zone, is announced in place of its log" do
    aura = dot_aura()
    actions = tick(aura, caster_present: true)

    assert [{:server_spell_effect_result_announce, bin}] = sent(actions)
    assert [{:damage, 0x4000_0001, dealt, _source}] = for({:damage, _, _, _} = d <- actions, do: d)
    assert dealt > 0

    # The cast, the 19-bit effect id (not 0: the client looks the effect up by it), the unit, one result.
    {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(bin))
    {:ok, effect_id, reader} = PacketReader.read_bits(reader, 19)
    {:ok, unit, reader} = PacketReader.read_uint32(reader)
    {:ok, count, _reader} = PacketReader.read_bits(reader, 8)
    assert {cast_id, effect_id, unit, count} == {aura.cast_id, @dot_effect, 0x4000_0001, 1}

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_spell_effect_result_announce, bin))
  end

  test "the client could not attach it: the tick keeps its combat log entry, marked periodic" do
    aura = dot_aura()

    for {why, aura, opts} <- [
          {"caster gone", aura, []},
          {"caster gone (said)", aura, [caster_present: false]},
          {"a channel or multiphase cast", %{aura | single_cast: false}, [caster_present: true]},
          {"no cast id", Map.delete(aura, :cast_id), [caster_present: true]}
        ] do
      actions = tick(aura, opts)
      assert [{:server_combat_log, log}] = sent(actions), why
      assert periodic_bit(log) == 1, why
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_combat_log, log))
    end
  end
end
