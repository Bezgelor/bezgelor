defmodule BezgelorWorld.Zone.CreatureCatchUpTest do
  @moduledoc """
  GitHub #1039: what a client that is given a creature back is told of its fight and its effects
  (`CreatureCombat.catch_up/2` and `catch_up_after/3`, `AuraPackets.running/3`, `Creatures.armor_catch_up/1`).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.ServerMessages
  alias BezgelorWorld.Spell.AuraPackets
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @guid 77
  @tank EntityId.player(1)
  @healer EntityId.player(2)
  @now 100_000

  defp creature(state \\ :combat) do
    %{
      entity: %Entity{
        guid: @guid,
        type: :creature,
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0}
      },
      ai: %{AI.new({0.0, 0.0, 0.0}) | state: state, threat_table: %{@tank => 900, @healer => 20}},
      spawn_def: %{entity_type: 0},
      announced_target: @tank,
      threat_shown: MapSet.new([@tank, @healer])
    }
  end

  defp names(packets), do: Enum.map(packets, &elem(&1, 0))

  defp commands(packets) do
    case List.keyfind(packets, :server_entity_command, 0) do
      {name, data} -> ServerMessages.decode(name, data)
      nil -> nil
    end
  end

  defp aura(id, cast, extra \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: 1_000 + id,
        spell4_id: 45_211,
        cast_id: cast,
        caster_guid: @tank,
        expires_at: @now + 4_000
      },
      extra
    )
  end

  defp auras(list), do: Map.new(list, &{&1.effect_unique_id, &1})

  test "of one that fights: that it does, its target, the others on its list, whom it faces; its casts later" do
    packets = CreatureCombat.catch_up(creature(), @now)

    assert CreatureCombat.catch_up_after(creature(), [<<1, 2, 3>>], @now) == [
             {:server_spell_start, <<1, 2, 3>>}
           ]

    assert names(packets) == [
             :server_unit_entered_combat,
             :server_entity_stand_state,
             :server_entity_stat_update_integer,
             :server_entity_target_unit,
             :server_entity_threat_update,
             :server_entity_command
           ]

    {_, target} = List.keyfind(packets, :server_entity_target_unit, 0)

    assert %{unit_id: @guid, target_id: @tank} =
             ServerMessages.decode(:server_entity_target_unit, target)

    {_, threat} = List.keyfind(packets, :server_entity_threat_update, 0)
    assert <<@guid::little-32, @healer::little-32, 20::little-32>> = threat
  end

  test "the interrupt armor it has left, when that is not what its create says" do
    armored = Map.put(creature(), :spawn_def, %{entity_type: 0, stat_overrides: [%{stat_id: 21, value: 2.0}]})
    told = fn c -> for {name, data} <- Creatures.armor_catch_up(c), do: {name, ServerMessages.decode(name, data)} end

    assert told.(armored) == []
    assert told.(Map.put(armored, :interrupt_armor, 2)) == []

    assert [{:server_entity_stat_update_integer, %{unit_id: @guid, stat: 21, value: 0}}] =
             told.(Map.put(armored, :interrupt_armor, 0))

    # One more from a lasting effect (ModifyInterruptArmor).
    shielded = Map.put(armored, :auras, auras([aura(1, 5, %{interrupt_armor: 1})]))
    assert [{_, %{stat: 21, value: 3}}] = told.(shielded)
    assert told.(%{Map.put(armored, :interrupt_armor, 0) | ai: %{armored.ai | state: :dead}}) == []
  end

  test "of one that does not fight: nothing but its control states; of a dead one nothing" do
    held = auras([aura(1, 5, %{cc_state: 9})])
    calm = Map.put(creature(:idle), :auras, held)
    assert CreatureCombat.catch_up(calm, @now) == []
    assert names(CreatureCombat.catch_up_after(calm, [], @now)) == [:server_entity_cc_state_set]
    dead = Map.put(creature(:dead), :auras, held)
    assert CreatureCombat.catch_up(dead, @now) == []
    assert CreatureCombat.catch_up_after(dead, [<<1>>], @now) == []
  end

  # (the rest of its way comes with its create, `BezgelorProtocol.CreatureView`: a turn after it would stop it)
  test "one on its way is not turned to its target; one that has arrived is" do
    leg = %{from: {0.0, 0.0, 0.0}, to: {10.0, 0.0, 0.0}, started_at: @now - 1_000, arrives_at: @now + 3_000, mode: 0}

    on_its_way = CreatureCombat.catch_up(Map.put(creature(), :move, leg), @now)
    refute commands(on_its_way)
    assert :server_entity_target_unit in names(on_its_way)
    assert commands(CreatureCombat.catch_up(Map.put(creature(), :move, %{leg | arrives_at: @now - 1}), @now))
  end

  test "a turret and one whose script fixed its facing are not turned" do
    turret = %{creature() | spawn_def: %{entity_type: 13}}
    refute commands(CreatureCombat.catch_up(turret, @now))
    fixed = Map.put(creature(), :script_flags, %{fixed_facing: true})
    refute commands(CreatureCombat.catch_up(fixed, @now))
  end

  # What a client is told of the effects of `holders`, of all their casts.
  defp told(holders) do
    casts =
      for {_, auras} <- holders,
          cast <- AuraPackets.running_casts(auras, @now),
          into: MapSet.new(),
          do: cast

    case AuraPackets.running(holders, casts, @now) do
      [] -> []
      [{:server_spell_list, list}] -> SpellPacketDecode.spell_list(list)
    end
  end

  test "effects go by cast, with the time they have left; one that is over or that no cast brought does not" do
    auras =
      auras([
        aura(1, 5),
        aura(2, 5, %{expires_at: nil}),
        aura(3, 6, %{caster_guid: @healer, cc_state: 9, stacks: 3}),
        aura(4, 7, %{expires_at: @now}),
        aura(5, 0)
      ])

    assert [
             %{
               server_unique_id: 5,
               caster_id: @tank,
               target_id: @guid,
               targets: [%{unit_id: @guid, effects: two}]
             },
             %{
               server_unique_id: 6,
               caster_id: @healer,
               target_id: @guid,
               targets: [%{unit_id: @guid, effects: [_]}]
             }
           ] = told([{@guid, auras}])

    assert length(two) == 2
    assert [{:server_entity_cc_state_set, _}] = AuraPackets.control_states(@guid, auras, @now)
    assert told([{@guid, auras([aura(4, 7, %{expires_at: @now}), aura(5, 0)])}]) == []
  end

  test "one cast on several units is told once, with every unit that holds it" do
    # (a client that is told of a cast ends its lasting looks on the units the message leaves out)
    holders = [
      {@guid, auras([aura(1, 5), aura(2, 6)])},
      {@guid + 1, auras([aura(3, 5)])},
      {@healer, auras([aura(4, 5), aura(5, 8)])},
      {@guid + 2, %{}}
    ]

    units = &Enum.map(&1.targets, fn target -> target.unit_id end)
    assert [five, six, eight] = told(holders)
    assert {five.server_unique_id, units.(five)} == {5, [@guid, @guid + 1, @healer]}
    assert {six.server_unique_id, units.(six)} == {6, [@guid]}
    assert {eight.server_unique_id, units.(eight)} == {8, [@healer]}

    # Only the casts that were asked for.
    assert [{:server_spell_list, list}] = AuraPackets.running(holders, MapSet.new([6]), @now)
    assert [%{server_unique_id: 6}] = SpellPacketDecode.spell_list(list)
  end
end
