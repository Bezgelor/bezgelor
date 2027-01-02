defmodule BezgelorProtocol.ClientOracle.ActionSetProgressionPacketsTest do
  @moduledoc """
  The packets of the Limited Action Set progression (specs, stance, AMPs, tiers),
  checked against the client's own parser: accepted whole, rejected when cut short.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.{AbilityPackets, ClientOracle}

  alias BezgelorProtocol.Packets.World.{
    ServerActionSet,
    ServerActionSetClearCache,
    ServerAmpList,
    ServerAmpPowerUpdate,
    ServerAmpRespecResult,
    ServerSpecChanged,
    ServerSpellUpdate,
    ServerStanceChanged,
    ServerUnlockedAmps
  }

  defp whole_and_cut(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)
    assert {:error, _} = ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
    payload
  end

  test "ServerSpecChanged (35 bits)" do
    for error <- [0, 3, 5] do
      payload =
        whole_and_cut(:server_spec_changed, ServerSpecChanged, %ServerSpecChanged{action_set_index: 2, spec_error: error})

      assert byte_size(payload) == 5
    end
  end

  test "ServerStanceChanged (2 bits)" do
    for index <- 0..3 do
      assert :ok =
               ClientOracle.accepts?(
                 :server_stance_changed,
                 ClientOracle.encode(ServerStanceChanged, %ServerStanceChanged{innate_index: index})
               )
    end
  end

  test "ServerAmpPowerUpdate (16 bits)" do
    for power <- [0, 3, 40] do
      payload = whole_and_cut(:server_amp_power_update, ServerAmpPowerUpdate, %ServerAmpPowerUpdate{bonus_power: power})
      assert byte_size(payload) == 2
    end
  end

  test "ServerAmpRespecResult (7 bits, then a byte per spec and per result)" do
    for results <- [[{0, 1}], [{0, 1}, {1, 1}, {3, 0x21}]] do
      whole_and_cut(:server_amp_respec_result, ServerAmpRespecResult, %ServerAmpRespecResult{results: results})
    end
  end

  test "ServerActionSetClearCache (1 bit)" do
    for flag <- [false, true] do
      assert :ok =
               ClientOracle.accepts?(
                 :server_action_set_clear_cache,
                 ClientOracle.encode(ServerActionSetClearCache, %ServerActionSetClearCache{
                   generate_chat_log_message: flag
                 })
               )
    end
  end

  test "ServerUnlockedAmps (7 bits, then 16 bits each)" do
    for amps <- [[], [20], [20, 197, 226, 230]] do
      assert :ok =
               ClientOracle.accepts?(
                 :server_unlocked_amps,
                 ClientOracle.encode(ServerUnlockedAmps, %ServerUnlockedAmps{amps: amps})
               )
    end

    whole_and_cut(:server_unlocked_amps, ServerUnlockedAmps, %ServerUnlockedAmps{amps: [20, 197]})
  end

  test "ServerAmpList with AMPs, cut short" do
    whole_and_cut(:server_amp_list, ServerAmpList, %ServerAmpList{spec_index: 1, amps: [23, 24, 25]})
  end

  test "ServerSpellUpdate for a tier change in a set" do
    whole_and_cut(
      :server_spell_update,
      ServerSpellUpdate,
      %ServerSpellUpdate{spell4_base_id: 18309, tier_index: 5, spec_index: 2, activated: true}
    )
  end

  test "ServerActionSet with abilities and shortcuts, and several result codes" do
    for result <- [1, 0x02, 0x1E, 0x21] do
      packet = %ServerActionSet{
        spec_index: 1,
        unlocked: 1,
        result: result,
        spells: %{0 => 18309, 3 => 38017},
        shortcuts: %{8 => {3, 0}, 12 => {3, 26}, 13 => {1, 1234}, 47 => {2, 9}}
      }

      whole_and_cut(:server_action_set, ServerActionSet, packet)
    end
  end

  test "every packet a character with sets, tiers, AMPs and a stance enters with" do
    state = %{
      ActionSets.new_state()
      | active: 1,
        innate: 1,
        unlocked_specs: [0, 1, 2],
        bonus_power: 2,
        bonus_tier_points: 1,
        unlocked_amps: [20, 197],
        sets: %{
          0 => %{ActionSets.empty_set() | slots: %{0 => 18309}, tiers: %{18309 => 4}, amps: [23, 24]},
          1 => %{ActionSets.empty_set() | shortcuts: %{12 => {3, 26}}}
        }
    }

    for {opcode, payload} <- AbilityPackets.initial_packets(%{id: 1, class: 1, level: 25}, %{}, state) do
      assert {^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)}
    end
  end
end
