defmodule BezgelorProtocol.ClientOracle.PublicEventPacketsTest do
  @moduledoc """
  Every public event server message, checked against the client's own parser:
  accepted whole, refused when cut short, and (where the unpacked struct makes
  it easy) the values found where the client stores them.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(packet) do
    module = packet.__struct__
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload), "#{inspect(module)} refused"

    assert {:error, _} = ClientOracle.accepts?(module.opcode(), cut(payload)),
           "#{inspect(module)} accepted cut short"

    {:ok, %{struct: struct}} = ClientOracle.unpack(module.opcode(), payload)
    struct || ""
  end

  defp hex32(n), do: <<n::little-32>> |> Base.encode16(case: :lower)

  # The Dominion Ultrabot (event 154, objective 371) and Kraggar's (169: 506, 507).
  defp objective(id, extra \\ %{}) do
    Map.merge(
      %{
        id: id,
        status: %{status: :active, count: 0, dynamic_max: 0},
        busy: false,
        elapsed_ms: 1_500,
        notification_mode: 0,
        locations: [],
        map_regions: []
      },
      extra
    )
  end

  describe "ServerPublicEventStart" do
    test "one objective" do
      check(%World.ServerPublicEventStart{event_id: 154, team: 1, objectives: [objective(371)]})
    end

    test "several objectives with locations, regions, a health bar, a percent, a depot and thresholds" do
      check(%World.ServerPublicEventStart{
          event_id: 169,
          team: 1,
          elapsed_ms: 65_000,
          busy: false,
          objectives: [
            objective(506, %{
              status: %{status: :active, count: 1_200_000, dynamic_max: 1_500_000},
              locations: [20_146],
              map_regions: [{12, 20_146}]
            }),
            objective(507, %{status: %{status: :succeeded, ratio: 1.0}, notification_mode: 2}),
            objective(4998, %{
              status: %{status: :inactive, data_type: 3, virtual_items: [{36, 12}, {40, 3}]}
            }),
            objective(4997, %{status: %{status: :failed, data_type: 1, team: 4}})
          ],
          locations: [20_146],
          reward_type: 3,
          reward_thresholds: [100, 200, 300],
          world_socket_id: 0
        })

    end

    test "no objectives (busy)" do
      check(%World.ServerPublicEventStart{event_id: 142, busy: true})
    end
  end

  test "ServerPublicEventLeave" do
    for reason <- 0..3, do: check(%World.ServerPublicEventLeave{event_id: 154, reason: reason})
  end

  describe "ServerPublicEventEnd" do
    test "success with stats, a participant, objective statuses and a medal" do
      check(%World.ServerPublicEventEnd{
        event_id: 154,
        reason: 1,
        elapsed_ms: 183_000,
        personal_stats: %{damage: 5_000, kills: 3, deaths: 1, contributions: 40, medal_points: 40},
        team_stats: [%{team: 1, stats: %{damage: 12_000, kills: 9}}],
        participants: [
          %{
            team: 1,
            unit_id: 0x2000_0001,
            realm_id: 1,
            character_id: 77,
            class: 1,
            path: 0,
            stats: %{damage: 5_000, kills: 3}
          },
          %{team: 1, unit_id: 0x2000_0002, character_id: 78, class: 2, path: 3, stats: %{}}
        ],
        objective_statuses: [{371, :succeeded}],
        reward_tier: 2,
        reward_type: 1,
        reward_thresholds: [10, 25, 50]
      })
    end

    test "failure, no stats" do
      check(%World.ServerPublicEventEnd{event_id: 142, reason: 2})
    end

    test "every stat at once" do
      stats = Map.new(World.PublicEventData.stat_names(), &{&1, 7})
      check(%World.ServerPublicEventEnd{event_id: 142, reason: 1, personal_stats: stats})
    end
  end

  test "ServerPublicEventStatsUpdate" do
    check(%World.ServerPublicEventStatsUpdate{
      event_id: 154,
      team_stats: [%{team: 1, stats: %{damage: 10}}, %{team: 4, stats: %{}}],
      participants: [%{team: 1, unit_id: 5, character_id: 9, class: 1, path: 1, stats: %{healed: 3}}]
    })
  end

  test "ServerPublicEventLocationUpdate" do
    check(%World.ServerPublicEventLocationUpdate{object_id: 371, operation: 2, location: 9_200})
  end

  test "ServerPublicEventObjectiveUpdate" do
    struct =
      check(%World.ServerPublicEventObjectiveUpdate{
        objective: objective(774, %{status: %{status: :active, count: 5}, locations: [24_546]})
      })

    # ObjectiveId, then the status: Status 1, Count 5.
    assert struct =~ hex32(774) <> "00000000" <> hex32(1) <> hex32(5)
  end

  test "ServerPublicEventObjectiveUpdate of a capture point objective: the owning team as status data (Halls of the Bloodsworn's round winners)" do
    # Objective 5173 "Rounds 1" owned by Blue (public event team 7), 5174 owned by nobody (0): data type 2, a team u32.
    for team <- [0, 6, 7] do
      struct =
        check(%World.ServerPublicEventObjectiveUpdate{
          objective: objective(5173, %{status: %{status: :active, count: 100, ratio: 1.0, data_type: 2, team: team}})
        })

      assert struct =~ hex32(5173)
    end

    check(%World.ServerPublicEventObjectiveStatusUpdate{
      objective_id: 5174,
      status: %{status: :succeeded, count: 100, data_type: 2, team: 6}
    })

    # the victory points of 5170 "Red Team Points": a count of 1000, set from 0
    struct = check(%World.ServerPublicEventObjectiveUpdate{objective: objective(5170, %{status: %{status: :active, count: 640}})})
    assert struct =~ hex32(5170) <> "00000000" <> hex32(1) <> hex32(640)
  end

  test "ServerPublicEventObjectiveNotificationMode" do
    check(%World.ServerPublicEventObjectiveNotificationMode{objective_id: 773, mode: 1})
  end

  test "ServerPublicEventObjectiveStatusUpdate" do
    check(%World.ServerPublicEventObjectiveStatusUpdate{
      objective_id: 371,
      status: %{status: :succeeded, count: 1}
    })
  end

  test "ServerPublicEventTeamMultiplier" do
    check(%World.ServerPublicEventTeamMultiplier{event_id: 154, multiplier: 2})
  end

  test "ServerPublicEventTimeUpdate" do
    check(%World.ServerPublicEventTimeUpdate{event_id: 154, busy: true, elapsed_ms: 30_000})
  end

  test "ServerPublicEventPersonalStatsUpdate" do
    check(%World.ServerPublicEventPersonalStatsUpdate{event_id: 154, stats: %{damage: 1, kills: 2}})
  end

  test "ServerPublicEventMapRegionUpdate" do
    check(%World.ServerPublicEventMapRegionUpdate{objective_id: 506, operation: 2, region: {3, 20_146}})
  end

  test "ServerPublicEventResetObjectiveState" do
    check(%World.ServerPublicEventResetObjectiveState{event_id: 154, team: 1})
  end

  test "ServerPublicEventPersonalStatUpdate" do
    check(%World.ServerPublicEventPersonalStatUpdate{event_id: 154, stat: :contributions, value: 12})
    check(%World.ServerPublicEventPersonalStatUpdate{event_id: 154, stat: :custom_2, value: 1})
  end

  test "ServerPublicEventVoteInitate" do
    check(%World.ServerPublicEventVoteInitate{event_id: 154, vote_id: 3, team: 1})
  end

  test "ServerPublicEventBombDropped" do
    check(%World.ServerPublicEventBombDropped{carrier_unit_id: 0x2000_0001, unknown: true})
  end

  test "ServerPublicEventBombStatus" do
    check(%World.ServerPublicEventBombStatus{event_id: 154, carrier_unit_id: 9, time_ms: 30_000})
  end

  test "ServerPublicEventObjectiveStart" do
    check(%World.ServerPublicEventObjectiveStart{objective_id: 774})
  end

  test "ServerPublicEventVoteEnd" do
    check(%World.ServerPublicEventVoteEnd{event_id: 154, vote_id: 3, winner: 1})
  end

  test "ServerPublicEventDetailedVoteInitiate" do
    check(%World.ServerPublicEventDetailedVoteInitiate{
      event_id: 154,
      vote_id: 3,
      team: 1,
      tallies: [{0, 2}, {1, 1}],
      can_vote: true,
      elapsed_ms: 4_000
    })

    check(%World.ServerPublicEventDetailedVoteInitiate{event_id: 154, vote_id: 3, can_vote: false})
  end

  test "ServerPublicEventVoteTally" do
    check(%World.ServerPublicEventVoteTally{event_id: 154, vote_id: 3, choice: 1})
  end

  test "ServerPublicEventTriggerUiUpdates" do
    check(%World.ServerPublicEventTriggerUiUpdates{event_id: 154, start: true})
    check(%World.ServerPublicEventTriggerUiUpdates{event_id: 154, start: false})
  end

  test "ServerMapTrackedUnitDisable" do
    check(%World.ServerMapTrackedUnitDisable{unit_id: 0x1000_0001})
  end

  test "ServerMapTrackedUnitUpdate" do
    check(%World.ServerMapTrackedUnitUpdate{
      unit_id: 0x1000_0001,
      position: {4388.0, -699.5, -5131.0},
      objective_id: 371
    })
  end

  test "ServerPublicEventUnitAdd" do
    struct =
      check(%World.ServerPublicEventUnitAdd{unit_id: 0x1000_0451, operations: [{154, 0}, {371, 2}]})

    assert struct =~ hex32(0x1000_0451)
    check(%World.ServerPublicEventUnitAdd{unit_id: 1, operations: []})
  end

  test "ServerUnitRefresh, which follows a change of a unit's memberships" do
    check(%World.ServerUnitRefresh{unit_id: 0x1000_0451})
  end

  test "ServerPublicEventUnitUpdate" do
    for op <- 0..3, do: check(%World.ServerPublicEventUnitUpdate{unit_id: 0x1000_0451, object_id: 371, operation: op})
  end
end
