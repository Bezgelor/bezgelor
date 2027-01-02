defmodule BezgelorWorld.Spell.CarriedStacksTest do
  @moduledoc """
  Stacks through a change of world and a logout (`Spell.CarriedBuffs`): a buff that goes along gives the amount of all its
  stacks on the other side, and one that stays behind takes them all with it. The persistent bit is put on by the test, so
  it says how the stacks travel, not which spells do.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase
  import Bitwise

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorDb.CharacterBuffs
  alias BezgelorWorld.Spell.{Auras, CarriedBuffs}
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  # Holy Roller's buff, Support Power (36) x1.01 a stack, 10 s; Tier 8 Devastator Probes, damage over time that
  # stacks.
  @holy_roller 61_352
  @holy_roller_row 149_377
  @support_power 36
  @probes 52_313
  @probes_row 123_596
  @table :bezgelor_data_spell4_casting

  setup do
    for spell <- [@holy_roller, @probes] do
      before = :ets.lookup(@table, spell)
      row = Store.get_spell4_casting(spell) || %{}
      flags = (row[:propertyFlags] || 0) ||| 0x0800_0000
      :ets.insert(@table, {spell, Map.merge(row, %{ID: spell, propertyFlags: flags})})

      on_exit(fn ->
        :ets.delete(@table, spell)
        :ets.insert(@table, before)
      end)
    end

    :ok
  end

  test "Holy Roller's stacks give their Support Power on the other side of a change of world" do
    id = 906_000 + System.unique_integer([:positive])
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    base = support_power(from, guid)
    stack(from, guid, 4)
    assert_in_delta support_power(from, guid) / base, :math.pow(1.01, 4), 1.0e-6

    {:ok, _, spells, _} = Instance.transfer_out(from, guid, :with_spec, false)
    assert [%{spell4_id: @holy_roller, stacks: 4}] = spells.carried_buffs
    new = change_unit_id(id)
    arrive(to, id, new, spells)
    assert eventually(fn -> buff(to, new) end, 3_000)
    assert buff(to, new).stacks == 4
    assert_in_delta support_power(to, new) / base, :math.pow(1.01, 4), 1.0e-6

    # The next stack counts on from there.
    stack(to, new, 1, 5)
    assert_in_delta support_power(to, new) / base, :math.pow(1.01, 5), 1.0e-6
  end

  test "without the bit the stacks end with the zone, and nothing of their amount stays" do
    :ets.insert(@table, {@holy_roller, %{ID: @holy_roller, propertyFlags: 0}})
    id = 906_000 + System.unique_integer([:positive])
    {from, to} = {start_zone([]), start_zone([])}
    guid = arrive(from, id)
    base = support_power(from, guid)
    stack(from, guid, 3)
    {:ok, _, spells, _} = Instance.transfer_out(from, guid, :with_spec, false)
    assert spells.carried_buffs == []
    new = change_unit_id(id)
    arrive(to, id, new, spells)
    refute eventually(fn -> buff(to, new) end, 600)
    assert support_power(to, new) == base
  end

  test "a logout and a login keep the stacks and their amount" do
    {_account, character} = account_with_character()
    now = now()

    aura = %{
      effect_unique_id: 1,
      effect_id: @holy_roller_row,
      spell4_id: @holy_roller,
      cast_key: {1, 1},
      applied_at: now,
      expires_at: now + 9_000,
      stacks: 6
    }

    :ok = CarriedBuffs.store(character.id, CarriedBuffs.of(%{1 => aura}, now), now)
    kept = CharacterBuffs.get(character.id)
    assert [%{spell4_id: @holy_roller, stacks: 6}] = kept

    zone = start_zone([])
    plain = arrive(zone, character.id + 700_000)
    guid = change_unit_id(character.id)
    arrive(zone, character.id, guid, %{stored_buffs: kept})
    assert eventually(fn -> buff(zone, guid) end, 3_000)
    assert buff(zone, guid).stacks == 6

    assert_in_delta support_power(zone, guid) / support_power(zone, plain),
                    :math.pow(1.01, 6),
                    1.0e-6
  end

  test "two stacks of damage over time go along as two, each with its own end and ticks" do
    now = now()

    probe = fn key, at, ends ->
      %{
        effect_unique_id: key,
        effect_id: @probes_row,
        spell4_id: @probes,
        cast_key: {key, key},
        applied_at: at,
        expires_at: ends,
        next_tick_at: at + 2_000,
        stacks: 1
      }
    end

    auras = %{1 => probe.(1, now, now + 4_000), 2 => probe.(2, now + 500, now + 9_000)}
    {:ok, row} = Store.get(:spell4_effects, @probes_row)
    carried = CarriedBuffs.of(auras, now + 600)
    assert length(carried) == 2

    # On the other side both are the player's own.
    {back, events} =
      carried
      |> Enum.with_index(1)
      |> Enum.reduce({%{}, []}, fn {buff, cast}, {auras, events} ->
        request = CarriedBuffs.request(buff, 7, now + 1_000)

        {auras, more} =
          Auras.add(
            auras,
            CarriedBuffs.mark(
              %{
                effect_unique_id: cast,
                effect_id: row.id,
                spell4_id: @probes,
                type: 8,
                cc_state: nil,
                caster_guid: 7,
                cast_id: cast,
                duration: 14_000,
                periodic: %{tick_ms: 2_000}
              },
              request
            ),
            now + 1_000
          )

        {auras, events ++ more}
      end)

    assert back |> Map.values() |> Enum.map(&(&1.expires_at - now)) |> Enum.sort() == [
             4_000,
             9_000
           ]

    assert back |> Map.values() |> Enum.map(&(&1.next_tick_at - now)) |> Enum.sort() == [
             2_000,
             2_500
           ]

    refute Enum.any?(events, &match?({:extended, _, _}, &1))
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp info({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

  defp buff(zone, guid),
    do:
      zone
      |> info(guid)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.find(&(&1.spell4_id == @holy_roller))

  defp support_power(zone, guid),
    do: (zone |> info(guid) |> PlayerResources.effective_properties())[@support_power]

  defp stack(zone, guid, casts, total \\ nil) do
    first = (total || casts) - casts

    for n <- 1..casts do
      Instance.cast_spell(zone, guid, %{
        spell4_id: @holy_roller,
        target_id: guid,
        user_initiated: false
      })

      assert eventually(
               fn -> match?(%{stacks: s} when s == first + n, buff(zone, guid)) end,
               3_000
             )
    end
  end

  defp arrive(zone, id, guid \\ nil, spells \\ %{}) do
    guid = guid || player_guid(id)

    character = %{
      id: id,
      name: "Traveller",
      race: 1,
      sex: 0,
      class: 1,
      level: 20,
      faction_id: 167,
      world_zone_id: 35,
      login: false
    }

    entity = %Entity{
      guid: guid,
      type: :player,
      name: "Traveller",
      level: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1_000,
      max_health: 1_000
    }

    :ok = Instance.enter(zone, entity, character, connection(), %{}, nil, spells)
    _ = Instance.info(zone)
    guid
  end
end
