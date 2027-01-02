defmodule BezgelorWorld.Spell.CasterStateTest do
  @moduledoc """
  The caster's own state refuses a cast a player starts (Spell4Conditions and
  Spell4CCConditions), with the client's CastResult for it. The rows used here
  are made up: ids high enough not to meet a client row.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.Caster

  @conditions :bezgelor_data_spell4_conditions
  @cc :bezgelor_data_spell4_cc_conditions
  @row 4_000_000_001
  # Charging (Spell4 86978): any real spell to hang the two rows on.
  @spell 86_978

  @unit %{guid: 0x4000_0001, type: :player, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, alive?: true}

  setup do
    {:ok, spell4} = Store.get(:spells, @spell)
    table = :bezgelor_data_spells

    # Must be alive and in combat; every CC state blocks.
    :ets.insert(@conditions, {@row, %{id: @row, conditionMask: 0x03, conditionValue: 0x02}})
    :ets.insert(@cc, {@row, %{id: @row, ccStateMask: 0x0FFF_FFFF}})
    changed = Map.merge(spell4, %{caster_conditions_id: @row, caster_cc_conditions_id: @row})
    :ets.insert(table, {@spell, changed})

    on_exit(fn ->
      :ets.delete(@conditions, @row)
      :ets.delete(@cc, @row)
      :ets.insert(table, {@spell, spell4})
    end)

    :ok
  end

  # The refusal's CastResult, found by writing each candidate the same way.
  defp result(unit, request \\ %{}) do
    request = Map.merge(%{spell4_id: @spell, target_id: unit.guid, user_initiated: true, client_cast_id: 1}, request)
    {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0)

    Enum.find_value(actions, fn
      {:to_caster, :server_spell_cast_result, payload} -> Enum.find(1..320, &(payload == encoded(&1)))
      _ -> nil
    end)
  end

  defp encoded(result) do
    packet = %ServerSpellCastResult{client_spell_cast_unique_id: 1, spell4_id: @spell, cast_result: result}
    {:ok, writer} = ServerSpellCastResult.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp fighting(states), do: Map.merge(@unit, %{in_combat?: true, cc_states: states})

  test "each crowd control state answers with the client's code for it" do
    codes = [73, 75, 77, 79, 81, 200, 85, 204, 158, 159, 159, 208, 212, 216, 220, 224, 228, 232, 236, 240, 244, 248, 260, 266, 271, 292, 297, 302]

    for {code, state} <- Enum.with_index(codes) do
      assert result(fighting([state])) == code, "CCState #{state}"
    end
  end

  test "with two blocking states the lowest is reported" do
    assert result(fighting([4, 0])) == 73
    assert result(fighting([21, 3])) == 79
  end

  test "the conditions are checked before crowd control" do
    assert result(Map.merge(@unit, %{in_combat?: false, cc_states: [0]})) == 60
    assert result(Map.merge(fighting([0]), %{alive?: false})) == 57
  end

  # Rows 1 and 43 are the client's: 43 is row 1 with 0x400 added.
  test "an ability of row 43 is refused in a combat sprint, one of row 1 is not" do
    sprinting = Map.put(@unit, :combat_sprinting?, true)
    {:ok, spell4} = Store.get(:spells, @spell)
    on_row = &:ets.insert(:bezgelor_data_spells, {@spell, %{spell4 | caster_conditions_id: &1}})

    on_row.(43)
    assert result(sprinting) == 314, "CasterCannotBeSprinting expected in a combat sprint"
    refute result(@unit) == 314
    refute result(sprinting, %{user_initiated: false}) == 314
    assert result(%{sprinting | alive?: false}) == 57

    on_row.(1)
    refute result(sprinting) == 314
  end

  test "a row that asks for the sprint is refused without it" do
    :ets.insert(@conditions, {@row, %{id: @row, conditionMask: 0x400, conditionValue: 0x400}})
    assert result(@unit) == 313
    refute result(Map.put(@unit, :combat_sprinting?, true)) in [313, 314]
  end

  test "a state the row does not name blocks nothing, and a proxied cast is not checked" do
    :ets.insert(@cc, {@row, %{id: @row, ccStateMask: 1}})
    refute result(fighting([8])) in [158, 73]
    refute result(fighting([0]), %{user_initiated: false}) == 73
  end
end
