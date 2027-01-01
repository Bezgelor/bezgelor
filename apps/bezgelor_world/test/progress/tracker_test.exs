defmodule BezgelorWorld.Progress.TrackerTest do
  @moduledoc """
  The per-player tracker process: it persists as it goes (a fresh tracker
  after a relog has it all), survives a bad event, ends with its connection,
  counts down timed titles, and works for offline characters too.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, MemoryStore, Titles}

  @character_id 7001

  defp character(overrides \\ %{}) do
    Map.merge(
      %{id: @character_id, name: "Tracked", level: 3, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426, world_zone_id: 0},
      overrides
    )
  end

  defp fake_connection do
    test = self()

    spawn(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  setup do
    # Starting a tracker reads the character's tradeskills: on this test's own connection, not one
    # another test is about to close.
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      MemoryStore.reset(@character_id)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  test "everything is written as it happens and a new tracker starts from it" do
    conn = fake_connection()
    {:ok, pid} = Progress.start_tracker(conn, character())
    assert Progress.whereis(@character_id) == pid
    # starting again finds the same one
    assert {:ok, ^pid} = Progress.start_tracker(conn, character())

    Progress.publish(@character_id, {:quest_complete, 6167})
    Progress.publish(@character_id, {:reputation_gain, 260, 300.0, :quest})
    assert {:ok, state} = Progress.state(@character_id)
    assert Achievements.completed?(state.achievements, 1720)
    assert Titles.owned?(state.titles, 71)

    Progress.stop(@character_id)
    assert Progress.whereis(@character_id) == nil

    # relog
    {:ok, _} = Progress.start_tracker(conn, character())
    {:ok, state} = Progress.state(@character_id)
    assert Achievements.completed?(state.achievements, 1720)
    assert Titles.owned?(state.titles, 71)
    assert state.reputation == %{260 => 300.0}
  end

  describe "a Realm First" do
    # 5846 "Realm First: System Daemons" is for the first completion of System Reboot (5770).
    @other_id 7002

    setup do
      MemoryStore.reset(@other_id)
      on_exit(fn -> MemoryStore.reset(@other_id) end)
    end

    defp other_completed(seconds_ago) do
      done = DateTime.utc_now() |> DateTime.add(-seconds_ago, :second) |> DateTime.truncate(:second)
      MemoryStore.save_achievements(@other_id, [%{achievement_id: 5770, data0: 1, data1: 0, date_completed: done}])
    end

    defp realm_first? do
      {:ok, _} = Progress.start_tracker(fake_connection(), character())
      Progress.publish(@character_id, {:scripted_grant, 5770})
      # The tracker sends itself the grant while it handles the event: the second answer is after it.
      {:ok, _} = Progress.state(@character_id)
      {:ok, state} = Progress.state(@character_id)
      assert Achievements.completed?(state.achievements, 5770)
      Achievements.completed?(state.achievements, 5846)
    end

    test "goes to the first character of the realm to do it" do
      assert realm_first?()
    end

    test "goes to everybody of the group that did it first" do
      other_completed(3)
      assert realm_first?()
    end

    test "does not go to a later one" do
      other_completed(3600)
      refute realm_first?()
    end
  end

  test "an amount above 32,000 survives login, events and relog as it was stored" do
    MemoryStore.save_reputation(@character_id, 260, 35_529.0)
    conn = fake_connection()

    {:ok, _} = Progress.start_tracker(conn, character())
    Progress.publish(@character_id, {:reputation_gain, 260, 300.0, :quest})
    Progress.publish(@character_id, {:kill, 1, 797, {51, 13}})
    assert {:ok, %{reputation: %{260 => 35_529.0}}} = Progress.state(@character_id)
    assert MemoryStore.load(@character_id).reputations == %{260 => 35_529.0}

    # the GM command that adds is a gain like the others, and says so
    assert BezgelorWorld.Progress.Commands.run("reputation", ["add", "260", "100"], @character_id) =~
             "only gained up to 32000"

    # a loss is saved from the real amount
    Progress.publish(@character_id, {:reputation_gain, 260, -29.0, :spell})
    assert {:ok, %{reputation: %{260 => 35_500.0}}} = Progress.state(@character_id)

    Progress.stop(@character_id)
    {:ok, _} = Progress.start_tracker(conn, character())
    assert {:ok, %{reputation: %{260 => 35_500.0}}} = Progress.state(@character_id)
  end

  test "the client gets its list at login" do
    conn = fake_connection()
    {:ok, _} = Progress.start_tracker(conn, character())
    Progress.publish(@character_id, {:quest_complete, 6167})
    Progress.state(@character_id)
    assert_receive {:sent, :server_achievement_list, _}, 1_000

    # relog: a new connection gets the list, with what was earned
    Progress.stop(@character_id)
    {:ok, _} = Progress.start_tracker(fake_connection(), character())
    Progress.send_initial(@character_id)
    assert_receive {:sent, :server_achievement_list, data}, 1_000
    assert {:ok, count, _} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 32)
    assert count >= 1
  end

  test "a character already past a level is given its level achievements when the tracker starts" do
    conn = fake_connection()
    {:ok, _} = Progress.start_tracker(conn, character(%{level: 25}))
    {:ok, state} = Progress.state(@character_id)
    # Level Up 10 and 20 (Exile): 4238, 4239
    assert Achievements.completed?(state.achievements, 4238)
    assert Achievements.completed?(state.achievements, 4239)
    refute Achievements.completed?(state.achievements, 4240)
  end

  test "a bad event is logged and dropped, the next one is handled" do
    conn = fake_connection()
    {:ok, pid} = Progress.start_tracker(conn, character())

    ExUnit.CaptureLog.capture_log(fn ->
      send(pid, {:progress, {:reputation_gain, 260, "oops", :test}})
      Progress.state(@character_id)
    end)

    assert Process.alive?(pid)
    Progress.publish(@character_id, {:quest_complete, 6167})
    {:ok, state} = Progress.state(@character_id)
    assert Achievements.completed?(state.achievements, 1720)
  end

  test "the tracker ends with its connection" do
    conn = fake_connection()
    {:ok, pid} = Progress.start_tracker(conn, character())
    ref = Process.monitor(pid)
    Process.exit(conn, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 1_000
    assert Progress.whereis(@character_id) == nil
  end

  test "timed titles are revoked when they run out" do
    conn = fake_connection()
    {:ok, pid} = Progress.start_tracker(conn, character())
    # CharacterTitle 6 lasts 10 seconds
    assert :ok = Progress.command(@character_id, {:grant_title, 6})
    assert_receive {:sent, :server_title_update, _}, 1_000

    # a minute passes (the tracker's countdown, brought forward)
    :sys.replace_state(pid, fn s -> %{s | ticked_at: System.monotonic_time(:second) - 60} end)
    send(pid, :title_tick)
    assert_receive {:sent, :server_title_update, data}, 1_000
    assert {:ok, 6, r} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 14)
    assert {:ok, 0, r} = BezgelorProtocol.PacketReader.read_bits(r, 1)
    assert {:ok, 1, _} = BezgelorProtocol.PacketReader.read_bits(r, 1)

    {:ok, state} = Progress.state(@character_id)
    refute Titles.owned?(state.titles, 6)
    assert [%{title_id: 6, revoked: true}] = MemoryStore.load(@character_id).titles
  end

  test "the reputation cache follows the tracker (the zones' faction checks read it)" do
    alias BezgelorWorld.Progress.ReputationCache

    {:ok, pid} = Progress.start_tracker(fake_connection(), character())
    assert ReputationCache.get(@character_id) == %{}

    Progress.publish(@character_id, {:reputation_gain, 260, 300.0, :quest})
    assert {:ok, _} = Progress.state(@character_id)
    assert %{260 => amount} = ReputationCache.get(@character_id)
    assert amount > 0

    unit = BezgelorWorld.Spell.Unit.from_player(%{guid: 1, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, level: 3, health: 100, max_health: 100}, character())
    assert unit.reputation == ReputationCache.get(@character_id)

    ref = Process.monitor(pid)
    Progress.stop(@character_id)
    assert_receive {:DOWN, ^ref, _, _, _}, 2_000
    assert ReputationCache.get(@character_id) == %{}
  end

  test "events for a character with no tracker are dropped" do
    assert :ok = Progress.publish(@character_id, {:quest_complete, 6167})
    assert MemoryStore.load(@character_id).achievements == []
  end
end
