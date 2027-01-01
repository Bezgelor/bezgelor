defmodule BezgelorWorld.Modules.ProgressEventsTest do
  @moduledoc """
  What the server modules hear from a character's progress tracker: entering the world, levels, quests, maps and
  reputations (`BezgelorWorld.Progress.ModuleEvents`).
  """
  use BezgelorDb.DataCase

  alias Bezgelor.Hooks.{
    CharacterLevelUp,
    PlayerLogin,
    QuestCompleted,
    ReputationChanged,
    ZoneExplored
  }

  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.MemoryStore
  alias BezgelorWorld.Test.ModuleStub

  @id 7_102
  # Northern Wilds (MapZone), and a faction of the reputation window.
  @map 1
  @faction 260

  setup do
    MemoryStore.reset(@id)

    on_exit(fn ->
      Progress.stop(@id)
      MemoryStore.reset(@id)
    end)

    ModuleStub.install(
      event: [
        :player_login,
        :character_level_up,
        :quest_completed,
        :zone_explored,
        :reputation_changed
      ]
    )

    enter()
    :ok
  end

  defp enter do
    client = spawn(fn -> Process.sleep(:infinity) end)

    {:ok, _} =
      Progress.start_tracker(client, %{
        id: @id,
        name: "Heard",
        level: 3,
        race: 1,
        class: 1,
        faction_id: 167,
        active_path: 0,
        world_id: 426,
        world_zone_id: 35,
        account_id: 9
      })
  end

  # The tracker has handled everything sent to it before.
  defp settled, do: {:ok, _} = Progress.state(@id)

  test "a login once for each client, not for each world it enters" do
    Progress.send_initial(@id)
    Progress.send_initial(@id)
    settled()

    assert_received {:bezgelor_event, :player_login,
                     %PlayerLogin{character_id: @id, account_id: 9, name: "Heard", level: 3}}

    refute_received {:bezgelor_event, :player_login, _}

    enter()
    Progress.send_initial(@id)
    settled()
    assert_received {:bezgelor_event, :player_login, _}
  end

  test "a level when it is higher than the last one" do
    Progress.publish(@id, {:level, 3})
    Progress.publish(@id, {:level, 6})
    Progress.publish(@id, {:level, 6})
    settled()

    assert_received {:bezgelor_event, :character_level_up,
                     %CharacterLevelUp{character_id: @id, from: 3, level: 6}}

    refute_received {:bezgelor_event, :character_level_up, _}
  end

  test "a completed quest" do
    Progress.publish(@id, {:quest_complete, 6_167})
    settled()

    assert_received {:bezgelor_event, :quest_completed,
                     %QuestCompleted{character_id: @id, quest_id: 6_167, level: 3}}
  end

  test "a map when its last piece is uncovered" do
    :ok = Progress.command(@id, {:reveal_map, @map})

    assert_received {:bezgelor_event, :zone_explored,
                     %ZoneExplored{character_id: @id, map_zone_id: @map}}

    :ok = Progress.command(@id, {:reveal_map, @map})
    refute_received {:bezgelor_event, :zone_explored, _}
  end

  test "a reputation with its standing before and after" do
    Progress.publish(@id, {:reputation_gain, @faction, 1_500.0, :quest})
    Progress.publish(@id, {:reputation_gain, @faction, 31_000.0, :quest})
    settled()

    assert_received {:bezgelor_event, :reputation_changed,
                     %ReputationChanged{faction_id: @faction, amount: 1_500.0, standing: 5}}

    assert_received {:bezgelor_event, :reputation_changed,
                     %ReputationChanged{faction_id: @faction, standing: 10, from: 5}}

    refute_received {:bezgelor_event, :reputation_changed, _}
  end
end
