defmodule BezgelorWorld.Spell.MaxHealthRestoreTest do
  @moduledoc """
  A VitalModifier row that gives Health (vital 1) as a share of the caster's maximum health (parameter
  type 8). Amplification Spike (Stalker, Spell4Base 23955) raises Maximum Health for 5 s and, 1 ms
  later in the same cast, runs such a row; its tooltip (text 326784) says "restore health equal to the
  amount gained".
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @amplification_spike 23_955
  @caster %{guid: 1}

  defp run(row, caster \\ @caster, target_guid \\ 1) do
    target = %{unit: %{guid: target_guid}, flags: 1, effects: []}

    {_targets, actions, []} =
      Caster.run_effect(row, %{id: row.spellId}, caster, {[target], [], []})

    actions
  end

  defp row(spell4_id, effect_id),
    do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.id == effect_id))

  for tier <- 1..9 do
    test "Amplification Spike rank #{tier}: the share of the raised maximum is the health gained" do
      {:ok, spell4} = Store.get_spell4_for_tier(@amplification_spike, unquote(tier))
      rows = Store.get_spell4_effects(spell4.id)

      boost = Enum.find_index(rows, &(&1.effectType == 11 and &1.dataBits00 == 7))
      restore = Enum.find_index(rows, &(&1.effectType == 1))
      assert boost < restore

      <<multiplier::float-32>> = <<Enum.at(rows, boost).dataBits02::32>>
      assert [{:sap_vital, 1, 1, share}] = run(Enum.at(rows, restore))
      assert_in_delta share * multiplier, multiplier - 1, 0.0001
    end
  end

  test "the row is not read as the caster's share when it lands on another unit" do
    assert [{:modify_vital, 2, 1, 0}] = run(row(39_642, 221_542), @caster, 2)
  end

  test "a fixed amount stays a fixed amount" do
    fixed = Map.put(row(39_642, 221_542), :dataBits01, 25)
    assert [{:modify_vital, 1, 1, 25}] = run(fixed)
  end

  test "a row with a second parameter is not read as a plain share" do
    mixed = Map.merge(row(39_642, 221_542), %{parameterType01: 13, parameterValue01: 1.0})
    assert [{:modify_vital, 1, 1, 0}] = run(mixed)
  end

  test "Health given by another parameter type is not read as a share of maximum health" do
    # 13 Support Power, 18 the level budget (248.4 would be 248 times the maximum).
    for {spell, effect, type} <- [{39_489, 86_547, 13}, {52_578, 221_157, 18}] do
      assert %{parameterType00: ^type, dataBits00: 1} = row = row(spell, effect)
      assert [{:modify_vital, 1, 1, 0}] = run(row)
    end
  end

  test "a row that ticks stays an aura" do
    assert %{parameterType00: 8, tickTime: 2_500, flags: flags} = row = row(57_393, 154_827)
    assert (flags &&& 2) == 2
    assert [{:apply_aura, 1, %{periodic: %{kind: :vital}}}] = run(row)
  end
end

defmodule BezgelorWorld.Spell.MaxHealthRestoreZoneTest do
  @moduledoc "Amplification Spike pressed in a zone: the health it restores, and that it does so once."
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  @character_id 77_934
  @amplification_spike 23_955
  @amp 938
  # +5% Maximum Health for an hour, with no row that restores health.
  @max_health_only 63_543
  @base_health 7
  # CastResult SpellCooldown.
  @on_cooldown 0x0F

  setup do
    on_exit(fn -> Persistence.reset(@character_id) end)
  end

  for {name, rank, base, gain} <- [
        {"T0", 1, 10_000, 2_000},
        {"T0 at half the maximum", 1, 5_000, 1_000},
        {"T4", 5, 10_000, 2_500},
        {"T8", 9, 10_000, 3_000}
      ] do
    test "#{name}: the press restores the maximum health gained, once" do
      base = unquote(base)
      gain = unquote(gain)
      {zone, guid} = stalker(unquote(rank), base, div(base, 2))

      cast(zone, guid, @amplification_spike)
      eventually(fn -> player(zone, guid).max_health == base + gain end)

      # Pressed again while the Boost is up, it is on cooldown.
      cast(zone, guid, @amplification_spike, 0, 2)

      # Past the Boost's end, when the maximum falls back.
      packets = collect(6_000, @character_id)
      assert player(zone, guid).max_health == base
      assert jumps(packets, div(base, 2)) == [gain]
      assert refusals(packets) == [{2, @on_cooldown}]
    end
  end

  test "another change of the maximum while the Boost is up restores nothing more" do
    {zone, guid} = stalker(1, 10_000, 5_000)
    cast(zone, guid, @amplification_spike)
    eventually(fn -> player(zone, guid).max_health == 12_000 end)
    trigger(zone, guid, @max_health_only)
    eventually(fn -> player(zone, guid).max_health > 12_000 end)
    assert jumps(collect(1_000, @character_id), 5_000) == [2_000]
  end

  test "a raised maximum alone restores no health" do
    {zone, guid} = stalker(1, 10_000, 5_000)
    trigger(zone, guid, @max_health_only)
    eventually(fn -> player(zone, guid).max_health == 10_500 end)
    assert jumps(collect(1_000, @character_id), 5_000) == []
  end

  test "health is restored up to the raised maximum" do
    {zone, guid} = stalker(1, 10_000, 10_000)
    cast(zone, guid, @amplification_spike)
    eventually(fn -> player(zone, guid).max_health == 12_000 end)
    eventually(fn -> player(zone, guid).health == 12_000 end, 1_000)
  end

  defp stalker(rank, max_health, health) do
    set = %{
      ActionSets.empty_set()
      | slots: %{0 => @amplification_spike},
        tiers: %{@amplification_spike => rank},
        amps: [@amp]
    }

    :ok = Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => set}})
    {{world, instance} = zone, _} = start_zone()
    guid = enter_player(zone, @character_id, class: 5, level: 50)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      state = put_in(state.player_info[guid].properties[@base_health], max_health / 1)
      update_in(state.entities[guid], &%{&1 | health: health, max_health: max_health})
    end)

    flush_sent()
    {zone, guid}
  end

  defp trigger(zone, guid, spell4_id),
    do:
      Instance.cast_spell(zone, guid, %{
        spell4_id: spell4_id,
        target_id: guid,
        user_initiated: false
      })

  # The refused presses: {client cast id, CastResult}.
  defp refusals(packets) do
    for {:server_spell_cast_result, payload} <- packets do
      {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      {:ok, _spell4_id, reader} = PacketReader.read_bits(reader, 18)
      {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
      {cast_id, result}
    end
  end

  # The rises of the player's health, as its client is told them, that are more than a tick of
  # out-of-combat regeneration (a 200th of the maximum, 65 at most here).
  defp jumps(packets, from) do
    packets
    |> Enum.flat_map(fn
      {:server_player_health_update, <<_unit::little-32, health::little-32, _::binary>>} ->
        [health]

      _ ->
        []
    end)
    |> Enum.map_reduce(from, &{&1 - &2, &1})
    |> elem(0)
    |> Enum.filter(&(&1 > 100))
  end
end
