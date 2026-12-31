defmodule BezgelorProtocol.ClientOracle.PathPacketsTest do
  @moduledoc """
  Path (Soldier/Settler/Scientist/Explorer) server packets checked against the
  real client's parser (see `BezgelorProtocol.ClientOracle`): each is accepted
  whole and rejected when its last byte is cut off. Skipped unless the client
  binary is present.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerPathChangeResult,
    ServerPathEpisodeProgress,
    ServerPathInitialise,
    ServerPathMissionActivate,
    ServerPathMissionAdvanced,
    ServerPathMissionUpdate,
    ServerPathRefresh,
    ServerPathSetCurrentEpisode,
    ServerPathUnlockResult,
    ServerPathUpdateXp,
    ServerSetUnitPathType
  }

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload)

    if byte_size(payload) > 0,
      do: assert({:error, _} = ClientOracle.accepts?(module.opcode(), cut(payload)))

    payload
  end

  @mission %{
    path_mission_id: 33,
    completed: false,
    objective_completion_flags: 0,
    state_flags: 0
  }

  describe "ServerPathInitialise (0x06BC)" do
    test "soldier, only soldier unlocked, cooldown over" do
      payload =
        check(ServerPathInitialise, %ServerPathInitialise{
          active_path: 0,
          path_progress: [1_234, 0, 0, 0],
          path_unlocked_mask: 0b0001,
          time_since_last_activate: -30.0
        })

      # 3 + 4 x 32 + 4 + 32 bits = 167 -> 21 bytes, no padding in between.
      assert byte_size(payload) == 21

      # The verdict alone can't see a byte flush before the float (it still
      # rounds to the same size), so check the value the client decoded: the
      # float is the last 4 bytes of the 28-byte struct.
      {:ok, %{struct: hex}} = ClientOracle.unpack(:server_path_initialise, payload)
      <<_::binary-size(24), t::little-float-32>> = Base.decode16!(hex, case: :mixed)
      assert t == -30.0
    end

    test "explorer, every path unlocked, large xp" do
      check(ServerPathInitialise, %ServerPathInitialise{
        active_path: 3,
        path_progress: [49_470, 0xFFFF_FFFF, 7, 0],
        path_unlocked_mask: 0b1111,
        time_since_last_activate: 0.5
      })
    end
  end

  test "ServerSetUnitPathType (0x08B8)" do
    for path <- 0..3,
        do: check(ServerSetUnitPathType, %ServerSetUnitPathType{unit_id: 0x0100_0001, path: path})
  end

  test "ServerPathUpdateXP (0x01AA)" do
    check(ServerPathUpdateXp, %ServerPathUpdateXp{total_xp: 270})
  end

  test "ServerPathChangeResult (0x06B3)" do
    for result <- [0x00, 0xA5, 0xA6, 0xA7],
        do: check(ServerPathChangeResult, %ServerPathChangeResult{result: result})
  end

  test "ServerPathUnlockResult (0x06BE): the mask is 4 bits, not NexusForever's 32" do
    payload =
      check(ServerPathUnlockResult, %ServerPathUnlockResult{result: 0, unlocked_path_mask: 0b0101})

    assert byte_size(payload) == 2
  end

  describe "ServerPathEpisodeProgress (0x06B5)" do
    test "an episode with missions in progress and done" do
      check(ServerPathEpisodeProgress, %ServerPathEpisodeProgress{
        episode_id: 8,
        missions: [
          @mission,
          %{@mission | path_mission_id: 34, completed: true, objective_completion_flags: 3},
          %{@mission | path_mission_id: 0x7FFF, state_flags: 1}
        ]
      })
    end

    test "an episode with no missions" do
      check(ServerPathEpisodeProgress, %ServerPathEpisodeProgress{episode_id: 0x3FFF, missions: []})
    end
  end

  test "ServerPathSetCurrentEpisode (0x06BF)" do
    check(ServerPathSetCurrentEpisode, %ServerPathSetCurrentEpisode{episode_id: 8})
    check(ServerPathSetCurrentEpisode, %ServerPathSetCurrentEpisode{unused: 0x7FFF, episode_id: 0})
  end

  test "ServerPathMissionActivate (0x06BA)" do
    check(ServerPathMissionActivate, %ServerPathMissionActivate{
      missions: [
        Map.merge(@mission, %{state: 1, giver_unit_id: 0}),
        Map.merge(@mission, %{path_mission_id: 156, state: 6, giver_unit_id: 0x0200_0010})
      ]
    })

    check(ServerPathMissionActivate, %ServerPathMissionActivate{missions: []})
  end

  test "ServerPathMissionUpdate (0x06BB)" do
    check(ServerPathMissionUpdate, struct(ServerPathMissionUpdate, @mission))

    check(ServerPathMissionUpdate, %ServerPathMissionUpdate{
      path_mission_id: 0x7FFF,
      completed: true,
      objective_completion_flags: 0xFFFF_FFFF,
      state_flags: 0xFFFF_FFFF
    })
  end

  test "ServerPathMissionAdvanced (0x00F4)" do
    check(ServerPathMissionAdvanced, %ServerPathMissionAdvanced{
      path_explorer_power_map_id: 0x3FFF
    })
  end

  test "ServerPathRefresh (0x06B4) has no fields" do
    assert <<>> = check(ServerPathRefresh, %ServerPathRefresh{})
  end
end
