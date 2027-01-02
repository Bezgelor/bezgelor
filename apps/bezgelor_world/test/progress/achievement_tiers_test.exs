defmodule BezgelorWorld.Progress.AchievementTiersTest do
  @moduledoc """
  The client is told about the current tier of a tiered achievement only (#2170).

  `Entry` follows the client's Achievements.lua (`UpdateAchievementEntry`): an open category has one
  entry per tier chain, which holds the tier it shows, with a small item per tier inside. An update
  for a tier looks for the entry first and for the tier's item second. A higher tier's item makes
  the entry show that tier. The first tier has no tier below it, so its item is handled as if it were
  an entry, and "attempt to index a nil value" is raised in `BuildSimpleAchievement`.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerAchievementUpdate
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, Engine, MemoryStore}

  @character_id 7170
  @now ~U[2026-12-14 12:00:00Z]

  # "Credit Where Credit is Due": 10, 50 and 200 platinum (CurrencyType 1)
  @credits [4260, 4276, 4277]

  defmodule Entry do
    @moduledoc false
    # `shown`: the tier the chain's entry holds
    def update([first | _] = chain, shown, id) do
      cond do
        id not in chain -> shown
        id == shown -> shown
        id == first -> raise "attempt to index a nil value (BuildSimpleAchievement, tier #{id})"
        true -> id
      end
    end
  end

  defp character(id \\ @character_id),
    do: %{
      id: id,
      name: "Tiers",
      level: 23,
      race: 1,
      class: 3,
      faction_id: 167,
      active_path: 0,
      world_id: 51,
      world_zone_id: 0
    }

  defp engine(rows \\ []) do
    Engine.new(1, "Tiers", character(1), %{
      achievements:
        for(
          {id, data0, done} <- rows,
          do: %{achievement_id: id, data0: data0, data1: 0, date_completed: done}
        ),
      titles: [],
      active_title: 0,
      reputations: %{}
    })
  end

  defp told(effects),
    do:
      for(
        {:send, %ServerAchievementUpdate{achievements: rows}} <- effects,
        row <- rows,
        do: row.achievement_id
      )

  defp saved(effects),
    do: for({:save_achievements, rows} <- effects, row <- rows, do: row.achievement_id)

  describe "a character's quest money, as the client gets it" do
    setup do
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        Progress.stop(@character_id)
        MemoryStore.reset(@character_id)
      end)

      test = self()
      conn = spawn_link(fn -> forward(test) end)
      {:ok, _} = Progress.start_tracker(conn, character())
      :ok
    end

    test "two quests handed in with the General achievements open raise no error" do
      hand_in(4021, 500)
      hand_in(4022, 400)

      ids = update_ids()
      assert 4260 in ids
      assert 4260 == Enum.reduce(ids, 4260, &Entry.update(@credits, &2, &1))
    end

    test "the list at login has the current tier only" do
      hand_in(4021, 500)

      # A relog: the list goes out once per connection, so the one a new connection gets is the one that counts
      # (the first connection's list went out ahead of the hand-in, #2211).
      Progress.stop(@character_id)
      drop_lists()
      test = self()
      relog = spawn_link(fn -> forward(test) end)
      {:ok, _} = Progress.start_tracker(relog, character())
      Progress.send_initial(@character_id)
      assert_receive {:sent, :server_achievement_list, data}, 1_000
      assert [4260] == data |> PacketReader.new() |> row_ids() |> Enum.filter(&(&1 in @credits))
    end
  end

  test "every tier keeps its own count in the database" do
    {state, effects} = Engine.handle(engine(), {:currency, 1, 500}, @now)
    assert @credits -- saved(effects) == []
    assert for(id <- @credits, do: state.achievements.rows[id].data0) == [500, 500, 500]
  end

  test "completing a tier tells it first, then the next one with its count" do
    state = engine(for id <- @credits, do: {id, 9_999_000, nil})
    {state, effects} = Engine.handle(state, {:currency, 1, 2_000}, @now)
    assert Achievements.completed?(state.achievements, 4260)
    assert [4260, 4276] == told(effects)

    {_, effects} = Engine.handle(state, {:currency, 1, 2_000}, @now)
    assert [4276] == told(effects)
  end

  test "several tiers completed at once are told from the lowest up, whatever their ids" do
    # Welcome All Challenges: 80 (5317), 150 (5316), 220 (5139) gold medals
    state = engine([{5317, 79, nil}, {5316, 79, nil}, {5139, 79, nil}])
    {_, effects} = Engine.handle(state, {:challenge, 0, [], true}, @now)
    # (and 4390, which counts every completed challenge and has no tiers)
    assert [5317, 5316] == told(effects) -- [4390]
    assert 4390 in told(effects)
  end

  test "a higher tier completed by a grant is told" do
    {_, _, effects} = Engine.command(engine([{4260, 500, nil}]), {:grant_achievement, 4276}, @now)
    assert 4276 in told(effects)
  end

  test "a tier whose lower tier never counted for the character is told" do
    # Genetic Superiority: the first tier (2033) is for Exiles only, the next (2034) has no condition
    rows = %{2034 => %{data0: 2, data1: 0, completed_at: nil}}
    assert [%{achievement_id: 2034}] = Achievements.client_entries(%{rows: rows})
  end

  # What Progress.Feed publishes when a quest is handed in and its money paid.
  defp hand_in(quest_id, money) do
    Progress.publish(@character_id, {:quest_complete, quest_id})
    Progress.publish(@character_id, {:currency, 1, money})
    Progress.state(@character_id)
  end

  defp drop_lists do
    receive do
      {:sent, :server_achievement_list, _} -> drop_lists()
    after
      100 -> :ok
    end
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
    end

    forward(test)
  end

  defp update_ids do
    receive do
      {:sent, :server_achievement_update, data} ->
        {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 1)
        row_ids(reader) ++ update_ids()
    after
      200 -> []
    end
  end

  defp row_ids(reader) do
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)

    {ids, _} =
      Enum.map_reduce(List.duplicate(nil, count), reader, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 15)
        {:ok, _data0, r} = PacketReader.read_bits(r, 32)
        {:ok, _data1, r} = PacketReader.read_bits(r, 32)
        {:ok, _date, r} = PacketReader.read_bits(r, 64)
        {id, r}
      end)

    ids
  end
end
