defmodule BezgelorProtocol.ClientOracle.QuestPacketsTest do
  @moduledoc """
  Quest, experience and currency server packets checked against the real
  client's parser (see `BezgelorProtocol.ClientOracle`). Skipped unless the
  client binary is present.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerCombatReward,
    ServerCommunicatorMessage,
    ServerDialogStart,
    ServerEntityStatUpdateInteger,
    ServerExperienceGained,
    ServerQuestList,
    ServerQuestObjectiveUpdate,
    ServerQuestSpellShortcut,
    ServerQuestStateChange
  }

  defp accepts(module, packet),
    do: assert(:ok = ClientOracle.accepts?(module.opcode(), ClientOracle.encode(module, packet)))

  test "ServerDialogStart (0x0357)" do
    accepts(ServerDialogStart, %ServerDialogStart{dialog_unit_id: 0x4000_1234})
    accepts(ServerDialogStart, %ServerDialogStart{dialog_unit_id: 0xFFFF_FFFF, unused: true})
  end

  describe "ServerQuestSpellShortcut (0x0176)" do
    test "a quest ability added to and removed from an objective" do
      for add <- [true, false] do
        accepts(ServerQuestSpellShortcut, %ServerQuestSpellShortcut{
          spell4_id: 34448,
          reason: ServerQuestSpellShortcut.reason_objective(),
          source_id: 10349,
          add: add
        })
      end
    end

    test "a SWAT mission's tool spell on the path tracker (reason 0, source = mission)" do
      for add <- [true, false] do
        payload =
          ClientOracle.encode(ServerQuestSpellShortcut, %ServerQuestSpellShortcut{
            spell4_id: 58_012,
            reason: ServerQuestSpellShortcut.reason_path(),
            source_id: 3181,
            add: add
          })

        assert :ok = ClientOracle.accepts?(:server_quest_spell_shortcut, payload)
        assert {:error, _} = ClientOracle.accepts?(:server_quest_spell_shortcut, binary_part(payload, 0, 3))
      end
    end

    test "a challenge's spell on the challenge tracker (reason 4, source = challenge)" do
      for add <- [true, false] do
        accepts(ServerQuestSpellShortcut, %ServerQuestSpellShortcut{
          spell4_id: 35_155,
          reason: ServerQuestSpellShortcut.reason_challenge(),
          source_id: 457,
          add: add
        })
      end
    end

    test "quest and path reasons, the largest Spell4 id" do
      accepts(ServerQuestSpellShortcut, %ServerQuestSpellShortcut{spell4_id: 0x3FFFF, reason: 1, source_id: 0xFFFF_FFFF})
      accepts(ServerQuestSpellShortcut, %ServerQuestSpellShortcut{spell4_id: 1, reason: 0, source_id: 1, add: false})
    end
  end

  describe "ServerQuestStateChange (0x035C)" do
    for state <- [1, 2, 3, 6] do
      test "state #{state}" do
        accepts(ServerQuestStateChange, %ServerQuestStateChange{
          quest_id: 3480,
          state: unquote(state)
        })
      end
    end

    test "largest quest id" do
      accepts(ServerQuestStateChange, %ServerQuestStateChange{
        quest_id: 0x7FFF,
        state: 2,
        quest_objective_id: 4565
      })
    end
  end

  describe "ServerQuestObjectiveUpdate (0x0361)" do
    test "per mille progress of a dynamic kill objective" do
      accepts(ServerQuestObjectiveUpdate, %ServerQuestObjectiveUpdate{
        quest_id: 3480,
        objective_index: 1,
        completed: 125
      })
    end

    test "count progress" do
      accepts(ServerQuestObjectiveUpdate, %ServerQuestObjectiveUpdate{
        quest_id: 4527,
        objective_index: 0,
        completed: 3
      })
    end
  end

  test "ServerExperienceGained (0x01AC)" do
    accepts(ServerExperienceGained, %ServerExperienceGained{total_xp_gained: 152, reason: 3})

    accepts(ServerExperienceGained, %ServerExperienceGained{
      total_xp_gained: 150,
      rest_xp_amount: 50,
      signature_xp_amount: 0,
      reason: 2,
      unit_target: 0x4000_0001
    })
  end

  test "ServerCombatReward (0x0919) credits" do
    accepts(ServerCombatReward, %ServerCombatReward{stat: 0, new_value: 83})
    accepts(ServerCombatReward, %ServerCombatReward{stat: 31, new_value: 0xFFFF_FFFF_FFFF})
  end

  test "ServerEntityStatUpdateInteger (0x0938) level" do
    accepts(ServerEntityStatUpdateInteger, %ServerEntityStatUpdateInteger{
      unit_id: 0x2000_0001,
      stat: 10,
      value: 4
    })
  end

  test "ServerQuestInit (0x035F) with inactive quests, flags and completed today" do
    accepts(ServerQuestList, %ServerQuestList{
      completed: [
        %{quest_id: 9071, completed_today: false},
        %{quest_id: 3479, completed_today: true}
      ],
      inactive: [%{quest_id: 3670, state: 4}, %{quest_id: 3671, state: 5}],
      active: [
        %{quest_id: 3480, state: 1, flags: 0x02, objectives: [0, 375], timer: 0},
        %{quest_id: 4527, state: 2, flags: 0x02, objectives: [1000], timer: 60_000},
        # a work order with its drawn row
        %{
          quest_id: 10_348,
          state: 1,
          quest_objective_id: 20_279,
          flags: 0x02,
          objectives: [3],
          timer: 0
        }
      ],
      daily_random_seed: 0
    })
  end

  describe "ServerCommunicatorMessage (0x0757)" do
    test "accepted whole and rejected when cut short" do
      packet = %ServerCommunicatorMessage{communicator_messages_id: 7057, check_conditions: true}
      accepts(ServerCommunicatorMessage, packet)
      accepts(ServerCommunicatorMessage, %{packet | communicator_messages_id: 0x7FFF, check_conditions: false})

      payload = ClientOracle.encode(ServerCommunicatorMessage, packet)
      assert {:error, _} = ClientOracle.accepts?(:server_communicator_message, binary_part(payload, 0, 1))
    end
  end

  test "ServerQuestStateChange Mentioned (5)" do
    accepts(ServerQuestStateChange, %ServerQuestStateChange{quest_id: 3480, state: 5})
  end
end
