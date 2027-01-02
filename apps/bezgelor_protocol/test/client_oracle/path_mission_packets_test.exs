defmodule BezgelorProtocol.ClientOracle.PathMissionPacketsTest do
  @moduledoc """
  The path mission messages (holdouts, scans, hunts, power maps, settler
  builds) checked against the real client's parser: each accepted whole and
  rejected with its last byte cut off; values the client decoded are compared
  where its unpacked struct shows them. Client messages are read back from
  bytes laid out as the client's pack functions write them.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World, as: W

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload), inspect(module)

    if byte_size(payload) > 0,
      do:
        assert(
          {:error, _} = ClientOracle.accepts?(module.opcode(), cut(payload)),
          inspect(module)
        )

    payload
  end

  defp struct_bytes(module, payload) do
    {:ok, %{struct: hex}} = ClientOracle.unpack(module.opcode(), payload)
    Base.decode16!(hex, case: :mixed)
  end

  describe "Soldier holdouts" do
    test "ServerPathSoldierHoldoutStatus with defend units, values as the client reads them" do
      payload =
        check(W.ServerPathSoldierHoldoutStatus, %W.ServerPathSoldierHoldoutStatus{
          path_soldier_event_id: 12,
          units: [%{unit_id: 0x0200_0011, value: 0}, %{unit_id: 0x0200_0012, value: 0}],
          unit_id: 0x0200_0001,
          is_boss: 1,
          mode: 3,
          delay_time: 45_000,
          wave_index: 2,
          max_defend_health: 300.0,
          max_auxiliary_health: 0.0,
          start_time_offset: 12_345
        })

      # struct: event 14 bits at +0, count +4, (list ptr +8), unit +0x10, boss
      # +0x14, mode +0x18, delay +0x1c, wave +0x20, floats +0x24/+0x28, offset +0x2c
      <<event::little-32, count::little-32, _ptr::binary-size(8), unit::little-32,
        boss::little-32, mode::little-32, delay::little-32, wave::little-32,
        defend::little-float-32, _aux::little-float-32, offset::little-32, _::binary>> =
        struct_bytes(W.ServerPathSoldierHoldoutStatus, payload)

      assert {event, count, unit, boss, mode, delay, wave, defend, offset} ==
               {12, 2, 0x0200_0001, 1, 3, 45_000, 2, 300.0, 12_345}
    end

    test "a holdout without defend units" do
      check(W.ServerPathSoldierHoldoutStatus, %W.ServerPathSoldierHoldoutStatus{
        path_soldier_event_id: 0x3FFF,
        mode: 2,
        delay_time: 10_000
      })
    end

    test "a SWAT beacon starts its mission: the update, the tool shortcut, the beacon's orders" do
      # What PlayerPaths.start_mission/3 sends for 3181 at beacon unit 0x4000_1234, in order.
      update =
        check(W.ServerPathMissionUpdate, %W.ServerPathMissionUpdate{
          path_mission_id: 3181,
          completed: false,
          objective_completion_flags: 0,
          state_flags: 1
        })

      # The client's struct: id, completed, objective flags, state flags (bit 0 = started).
      assert <<3181::little-32, 0::little-32, 0::little-32, 1::little-32, _::binary>> =
               struct_bytes(W.ServerPathMissionUpdate, update)

      tool =
        check(W.ServerQuestSpellShortcut, %W.ServerQuestSpellShortcut{
          spell4_id: 58_012,
          reason: 0,
          source_id: 3181,
          add: true
        })

      assert <<58_012::little-32, 0::little-32, 3181::little-32, 1::little-32, _::binary>> =
               struct_bytes(W.ServerQuestSpellShortcut, tool)

      orders =
        check(W.ServerPathSoldierTriggerOrdersTextOnUnit, %W.ServerPathSoldierTriggerOrdersTextOnUnit{
          path_mission_id: 3181,
          unit_id: 0x4000_1234
        })

      assert <<3181::little-32, 0x4000_1234::little-32, _::binary>> =
               struct_bytes(W.ServerPathSoldierTriggerOrdersTextOnUnit, orders)
    end

    test "ServerPathSoldierHoldOutNextWave, HoldoutEnd and HoldoutDeath" do
      payload =
        check(W.ServerPathSoldierHoldOutNextWave, %W.ServerPathSoldierHoldOutNextWave{
          path_soldier_event_id: 13,
          wave_index: 4,
          is_boss: 1
        })

      assert <<13::little-32, 4::little-32, 1::little-32, _::binary>> =
               struct_bytes(W.ServerPathSoldierHoldOutNextWave, payload)

      for reason <- [0, 1, 2, 5, 6, 9] do
        payload =
          check(W.ServerPathSoldierHoldoutEnd, %W.ServerPathSoldierHoldoutEnd{
            path_soldier_event_id: 2,
            reason: reason
          })

        assert <<2::little-32, ^reason::little-32, _::binary>> =
                 struct_bytes(W.ServerPathSoldierHoldoutEnd, payload)
      end

      check(W.ServerPathSoldierHoldoutDeath, %W.ServerPathSoldierHoldoutDeath{
        path_soldier_event_id: 183
      })
    end

    test "a holdout's units one by one: an item in its place, a thief with one, and out again" do
      payload =
        check(W.ServerPathSoldierTowerDefenseUnitUpdate, %W.ServerPathSoldierTowerDefenseUnitUpdate{
          path_soldier_event_id: 388,
          unit_id: 0x0200_0011,
          value: 1,
          max_health: 3.0
        })

      assert <<388::little-32, 0x0200_0011::little-32, 1::little-32, 3.0::little-float-32, _::binary>> =
               struct_bytes(W.ServerPathSoldierTowerDefenseUnitUpdate, payload)

      payload =
        check(W.ServerPathSoldierTowerDefenseUnitRemove, %W.ServerPathSoldierTowerDefenseUnitRemove{
          path_soldier_event_id: 388,
          unit_id: 0x0200_0011,
          value: 2
        })

      assert <<388::little-32, 0x0200_0011::little-32, 2::little-32, _::binary>> =
               struct_bytes(W.ServerPathSoldierTowerDefenseUnitRemove, payload)
    end
  end

  describe "Scientist" do
    test "scanbot state, creature info, specimen survey, field study, experimentation" do
      check(W.ServerPathScientistScanbotState, %W.ServerPathScientistScanbotState{
        scanbot_unit_id: 0x0200_0099,
        scanbot_cooldown_ms: 5_000
      })

      check(W.ServerPathScientistScanbotState, %W.ServerPathScientistScanbotState{})

      payload =
        check(
          W.ServerPathScientistAddCreatureInfoToCreature,
          %W.ServerPathScientistAddCreatureInfoToCreature{
            unit_id: 0x0200_0042,
            path_scientist_creature_info_id: 130
          }
        )

      assert <<0x0200_0042::little-32, 130::little-32, _::binary>> =
               struct_bytes(W.ServerPathScientistAddCreatureInfoToCreature, payload)

      check(
        W.ServerPathScientistAddSpecimenSurveyToCreature,
        %W.ServerPathScientistAddSpecimenSurveyToCreature{
          unit_id: 0x0200_0042,
          path_scientist_specimen_survey_id: 9,
          objective_index: 3
        }
      )

      check(
        W.ServerPathScientistAddFieldStudyToCreature,
        %W.ServerPathScientistAddFieldStudyToCreature{
          unit_id: 0x0200_0042,
          path_scientist_field_study_id: 4
        }
      )

      check(
        W.ServerPathScientistExperimentationInvoke,
        %W.ServerPathScientistExperimentationInvoke{
          unit_id: 0x0200_0042,
          current_pattern: <<1, 2, 3, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0>>
        }
      )
    end
  end

  describe "Explorer" do
    test "scavenger hunt clues and power maps" do
      payload =
        check(
          W.ServerPathExplorerScavengerHuntClueAddWorldLocation,
          %W.ServerPathExplorerScavengerHuntClueAddWorldLocation{
            world_location2_id: 0x1_2345,
            path_explorer_scavenger_clue_id: 77
          }
        )

      assert <<0x1_2345::little-32, 77::little-32, _::binary>> =
               struct_bytes(W.ServerPathExplorerScavengerHuntClueAddWorldLocation, payload)

      check(
        W.ServerPathExplorerScavengerHuntClueAddUnitList,
        %W.ServerPathExplorerScavengerHuntClueAddUnitList{
          path_explorer_scavenger_clue_id: 77,
          unit_ids: [0x0200_0001, 0x0200_0002, 0x0200_0003]
        }
      )

      check(
        W.ServerPathExplorerScavengerHuntClueAddUnitList,
        %W.ServerPathExplorerScavengerHuntClueAddUnitList{
          path_explorer_scavenger_clue_id: 1
        }
      )

      check(
        W.ServerPathExplorerScavengerHuntClueRemoveByClueId,
        %W.ServerPathExplorerScavengerHuntClueRemoveByClueId{
          path_explorer_scavenger_clue_id: 77
        }
      )

      check(W.ServerPathExplorerPowerMapStarted, %W.ServerPathExplorerPowerMapStarted{
        path_explorer_power_map_id: 1234,
        unit_id: 0x0200_0005
      })

      for module <- [
            W.ServerPathExplorerPowerMapEntered,
            W.ServerPathExplorerPowerMapExited,
            W.ServerPathExplorerPowerMapFailed,
            W.ServerPathExplorerPowerMapWaiting
          ],
          do: check(module, struct(module, path_explorer_power_map_id: 1234))
    end
  end

  describe "Settler" do
    @status %{
      path_settler_improvement_group_id: 11,
      tier: 0,
      remaining_time_ms: 300_000,
      bundle_count: 1
    }

    test "build window, result, status and list" do
      check(W.ServerPathSettlerBuildInvoke, %W.ServerPathSettlerBuildInvoke{
        settler_hub_unit_id: 0x0200_0007,
        path_settler_improvement_group_ids: [11, 12, 13, 2618]
      })

      payload =
        check(W.ServerPathSettlerBuildResult, %W.ServerPathSettlerBuildResult{
          result: 0,
          path_settler_improvement_group_id: 2618
        })

      assert <<0::little-32, 0::little-32, 2618::little-32, _::binary>> =
               struct_bytes(W.ServerPathSettlerBuildResult, payload)

      payload =
        check(
          W.ServerPathSettlerBuildStatus,
          struct(W.ServerPathSettlerBuildStatus, Map.put(@status, :path_settler_hub_id, 46))
        )

      assert <<46::little-32, 11::little-32, 0::little-32, 300_000::little-32, 1::little-32,
               _::binary>> =
               struct_bytes(W.ServerPathSettlerBuildStatus, payload)

      check(W.ServerPathSettlerBuildStatusList, %W.ServerPathSettlerBuildStatusList{
        path_settler_hub_id: 46,
        statuses: [@status, %{@status | path_settler_improvement_group_id: 12, bundle_count: 3}]
      })

      check(W.ServerPathSettlerHubReward, %W.ServerPathSettlerHubReward{path_settler_hub_id: 46})
    end

    # Issue #3080. The handler (0x140611eb0) copies the three values to the hub's economy, security and
    # quality of life, in this order (hub object +0x60, +0x64, +0x68).
    test "a hub's avenues: the hub, then economy, security and quality of life" do
      payload =
        check(W.ServerPathSettlerHubUpdate, %W.ServerPathSettlerHubUpdate{
          path_settler_hub_id: 21,
          avenue_economy: 9,
          avenue_security: 300,
          avenue_quality_of_life: 49
        })

      assert <<21::little-32, 9::little-32, 300::little-32, 49::little-32, _::binary>> =
               struct_bytes(W.ServerPathSettlerHubUpdate, payload)
    end

    test "improvement info on a depot, with owners and improvement names" do
      check(
        W.ServerPathSettlerAddImprovementInfoToUnit,
        %W.ServerPathSettlerAddImprovementInfoToUnit{
          unit_id: 0x0200_0007,
          path_settler_improvement_group_id: 11,
          remaining_time: 299_000,
          owners: [%{owner: "Tester"}, %{owner: "Ünïcode Pioneer"}],
          improvements: [%{name: "Medical Station Health Booster", tier: 0}]
        }
      )

      check(
        W.ServerPathSettlerAddImprovementInfoToUnit,
        %W.ServerPathSettlerAddImprovementInfoToUnit{unit_id: 1}
      )
    end

    test "infrastructure started, updated, complete" do
      check(W.ServerPathSettlerInfrastructureStarted, %W.ServerPathSettlerInfrastructureStarted{})

      payload =
        check(W.ServerPathSettlerInfrastructureUpdated, %W.ServerPathSettlerInfrastructureUpdated{
          path_settler_infrastructure_id: 50,
          state: 1,
          percent_complete: 33.5
        })

      assert <<50::little-32, 1::little-32, f::little-float-32, _::binary>> =
               struct_bytes(W.ServerPathSettlerInfrastructureUpdated, payload)

      assert f == 33.5

      check(
        W.ServerPathSettlerInfrastructureComplete,
        %W.ServerPathSettlerInfrastructureComplete{}
      )
    end
  end

  describe "client messages read from the client's layout" do
    defp bits(fields) do
      fields
      |> Enum.reduce(PacketWriter.new(), fn {v, n}, w -> PacketWriter.write_bits(w, v, n) end)
      |> PacketWriter.to_binary()
    end

    test "ClientPathExplorerProgressReport: mission 15 bits, node index 32" do
      data = bits([{1264, 15}, {0, 32}])

      assert {:ok,
              %W.ClientPathExplorerProgressReport{path_mission_id: 1264, explorer_node_index: 0},
              _} =
               W.ClientPathExplorerProgressReport.read(PacketReader.new(data))
    end

    test "ClientCastPathExplorerSearching, PowerMapProgress, RequestScanbot, BuildTier" do
      assert {:ok,
              %{
                client_spell_cast_unique_id: 7,
                search_radius_band: 2,
                path_explorer_scavenger_clue_id: 33
              }, _} =
               W.ClientCastPathExplorerSearching.read(
                 PacketReader.new(bits([{7, 32}, {2, 2}, {33, 14}]))
               )

      assert {:ok, %{path_explorer_power_map_id: 99}, _} =
               W.ClientPathExplorerPowerMapProgress.read(PacketReader.new(bits([{99, 14}])))

      assert {:ok, %{scanbot_profile: 1, is_game_command: 1}, _} =
               W.ClientPathScientistRequestScanbot.read(PacketReader.new(bits([{1, 32}, {1, 1}])))

      assert {:ok, %{path_settler_improvement_group_id: 2618, build_tier: 0}, _} =
               W.ClientPathSettlerImprovementBuildTier.read(
                 PacketReader.new(bits([{2618, 14}, {0, 32}]))
               )

      assert {:ok, %{choices: <<1, 2, _::binary-size(14)>>}, _} =
               W.ClientPathMissionAttemptScientistExperimentation.read(
                 PacketReader.new(<<1, 2>> <> :binary.copy(<<0>>, 14))
               )

      assert {:ok, %W.ClientPathScientistDismissScanbot{}, _} =
               W.ClientPathScientistDismissScanbot.read(PacketReader.new(<<>>))
    end
  end
end
