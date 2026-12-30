defmodule BezgelorWorld.Zone.UnreadCharacterTest do
  @moduledoc """
  What a zone reads of a player from the database in its own process, while the database is away (`Zone.Stored`): an
  arrival, the count of a quest's items, the bonus of an event; and what a login reads in its tracker. The zone and
  everyone in it go on, what was not read is not taken for "nothing" and not written, and all is there once the
  database is back.

  With the database there and a saved quest that cannot be read, the character plays without that quest.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Inventory, Paths, Quests, Repo, Reputations, WriteBehind}
  alias BezgelorWorld.{AwayDatabase, Progress, SupplySatchel}
  alias BezgelorWorld.Path.DbStore, as: PathStore
  alias BezgelorWorld.Quest.DbStore
  alias BezgelorWorld.Rewards.Rotations
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, Stored}

  @moduletag :capture_log

  # The mining work order "5 Iron Chunks"; talking and equipping are done.
  @quest 9058
  @ore 81_821
  # A quest whose only step asks for 10 of an item kept in the bags, and that is no work order.
  @collect 5297
  @collected 12_542
  # The Exiles
  @reputation 167
  @pos {1000.0, -800.0, 1000.0}

  setup do
    stores = for key <- [:quest_store, :path_store], do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    Application.put_env(:bezgelor_world, :path_store, PathStore)

    world_id = 975_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      for {key, value} <- stores, do: Application.put_env(:bezgelor_world, key, value)
      Application.delete_env(:bezgelor_world, :database_retry_ms)
    end)

    {account, character} = account_with_character()
    :ok = DbStore.save_quest(character.id, %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil})
    :ok = PathStore.save_entry(character.id, %{path: 0, unlocked: true, total_xp: 75, level_rewarded: 0})
    :ok = WriteBehind.flush(character.id)

    away = AwayDatabase.options()
    start_supervised!({Repo, away})

    {:ok, zone: {world_id, 1}, pid: pid, away: away[:name], account: account, character: character}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # From a process of its own: the call ends with the zone.
  defp enter(ctx, character) do
    conn = connection()

    task =
      Task.async(fn ->
        try do
          arrive(ctx, character, conn)
        catch
          :exit, reason -> {:zone_ended, reason}
        end
      end)

    Task.await(task, 60_000)
  end

  defp arrive(ctx, character, conn) do
    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 10, total_xp: 0, faction_id: 167, active_path: 0}

    Instance.enter(ctx.zone, player, char, conn)
  end

  defp info(ctx, character), do: :sys.get_state(ctx.pid).player_info[EntityId.player(character.id)]
  defp saved(cid), do: {Quests.get_active_quests(cid), Paths.entries(cid, 0)}
  defp retry_after(ms), do: Application.put_env(:bezgelor_world, :database_retry_ms, ms)

  defp eventually(fun) do
    Enum.find_value(1..100, false, fn _ -> fun.() || (Process.sleep(50) && nil) end)
  end

  test "an arrival is refused and nothing is written; once the database is back the player has all of it", ctx do
    {_, other} = account_with_character()
    assert :ok = enter(ctx, other)
    before = saved(ctx.character.id)

    AwayDatabase.set(ctx.pid, ctx.away)
    assert {:error, :progress_unread} = enter(ctx, ctx.character)
    assert Process.alive?(ctx.pid)
    assert info(ctx, other), "the one who was there stays"
    refute info(ctx, ctx.character)
    refute Map.has_key?(:sys.get_state(ctx.pid).entities, EntityId.player(ctx.character.id))

    AwayDatabase.set(ctx.pid, Repo)
    retry_after(0)
    :ok = WriteBehind.flush(ctx.character.id)
    assert saved(ctx.character.id) == before

    assert :ok = enter(ctx, ctx.character)
    assert %{quests: log, path: path} = info(ctx, ctx.character)
    assert %{objectives: [1, 1, 0]} = log.quests[@quest]
    assert path.entries[0].total_xp == 75
  end

  test "a player who comes in again while the database is away is refused; the unit there goes with its own connection",
       ctx do
    views = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, [])
    on_exit(fn -> Application.put_env(:bezgelor_world, :player_view, views) end)

    guid = EntityId.player(ctx.character.id)
    {_, other} = account_with_character()
    assert :ok = enter(ctx, other)
    assert :ok = enter(ctx, ctx.character)
    %{connection: first} = info(ctx, ctx.character)
    before = saved(ctx.character.id)

    AwayDatabase.set(ctx.pid, ctx.away)
    assert {:error, :progress_unread} = enter(ctx, ctx.character)
    assert %{connection: ^first} = info(ctx, ctx.character)
    refute_received {:sent, :server_entity_destroy, <<^guid::little-32, _::binary>>}

    # The other player sees the unit go once its connection ends.
    Process.unlink(first)
    Process.exit(first, :kill)
    assert_receive {:sent, :server_entity_destroy, <<^guid::little-32, _::binary>>}, 5_000
    refute info(ctx, ctx.character)

    AwayDatabase.set(ctx.pid, Repo)
    retry_after(0)
    assert :ok = enter(ctx, ctx.character)
    assert %{objectives: [1, 1, 0]} = info(ctx, ctx.character).quests.quests[@quest]
    :ok = WriteBehind.flush(ctx.character.id)
    assert saved(ctx.character.id) == before
  end

  test "a quest's items are not counted as none while the bags cannot be read, and are counted later", ctx do
    assert :ok = enter(ctx, ctx.character)
    cid = ctx.character.id
    guid = EntityId.player(cid)

    satchel = SupplySatchel.load(cid)
    {some, 3, 0} = SupplySatchel.add(satchel, @ore, 3)
    SupplySatchel.save(cid, satchel, some)
    Instance.items_changed(ctx.zone, guid, [@ore])
    assert %{objectives: [1, 1, 3]} = info(ctx, ctx.character).quests.quests[@quest]

    {four, 1, 0} = SupplySatchel.add(some, @ore, 1)
    SupplySatchel.save(cid, some, four)
    retry_after(300)
    AwayDatabase.set(ctx.pid, ctx.away)
    Instance.items_changed(ctx.zone, guid, [@ore])
    assert %{objectives: [1, 1, 3]} = info(ctx, ctx.character).quests.quests[@quest]

    AwayDatabase.set(ctx.pid, Repo)
    assert eventually(fn -> match?([1, 1, 4], info(ctx, ctx.character).quests.quests[@quest].objectives) end)
  end

  test "a count that waits for the database is made at the next arrival when the player leaves before it", ctx do
    cid = ctx.character.id
    guid = EntityId.player(cid)
    :ok = DbStore.save_quest(cid, %{id: @collect, state: 1, flags: 2, objectives: [0], reset: nil})
    :ok = WriteBehind.flush(cid)
    assert :ok = enter(ctx, ctx.character)

    {:ok, [_]} = Inventory.add_item(cid, @collected, 1, %{max_stack: 250})
    AwayDatabase.set(ctx.pid, ctx.away)
    Instance.items_changed(ctx.zone, guid, [@collected])
    assert %{objectives: [0]} = info(ctx, ctx.character).quests.quests[@collect]
    Instance.leave(ctx.zone, guid)

    AwayDatabase.set(ctx.pid, Repo)
    retry_after(0)
    assert :ok = enter(ctx, ctx.character)
    assert %{objectives: [1]} = info(ctx, ctx.character).quests.quests[@collect]
  end

  # The rows as they stand: the schema cannot read a broken one.
  defp rows(cid) do
    Repo.all(
      from q in "quests",
        where: q.character_id == ^cid,
        order_by: q.quest_id,
        select: {q.quest_id, q.state, q.progress}
    )
  end

  defp change(cid, quest_id, set),
    do: Repo.query!("UPDATE quests SET #{set} WHERE character_id = $1 AND quest_id = $2", [cid, quest_id])

  # Every way a quest gets into the log or a change of it into the database.
  defp try_all(ctx, quest_id) do
    guid = EntityId.player(ctx.character.id)
    Instance.quest_accept(ctx.zone, guid, quest_id)
    Instance.communicator_action(ctx.zone, guid, quest_id, true)
    Instance.quest_ignore(ctx.zone, guid, quest_id, true)
    Instance.quest_abandon(ctx.zone, guid, quest_id)
    assert {:ok, {:error, :not_loaded}} = Instance.quest_command(ctx.zone, guid, {:add, quest_id})
    Instance.quest_command(ctx.zone, guid, {:prep, quest_id})
    refute Map.has_key?(info(ctx, ctx.character).quests.quests, quest_id)
    :ok = WriteBehind.flush(ctx.character.id)
  end

  test "a player with a saved quest that cannot be read comes in without it, and its row stays as it is", ctx do
    cid = ctx.character.id
    # One with progress of a wrong form, one in a state nobody knows.
    [form, state] = [5960, 5867]

    for id <- [form, state],
        do: :ok = DbStore.save_quest(cid, %{id: id, state: 1, flags: 2, objectives: [0], reset: nil})

    :ok = WriteBehind.flush(cid)
    change(cid, form, ~s(progress = '{"objectives": "lost"}'))
    change(cid, state, "state = 'lost'")
    broken = Enum.reject(rows(cid), &(elem(&1, 0) == @quest))
    assert length(broken) == 2

    log = capture_log(fn -> assert :ok = enter(ctx, ctx.character) end)
    assert [_, line] = String.split(log, "ALARM"), "one line: #{log}"
    for part <- ["character #{cid} ", "#{form} (", "#{state} ("], do: assert(line =~ part)

    assert %{objectives: [1, 1, 0]} = info(ctx, ctx.character).quests.quests[@quest]
    for id <- [form, state], do: try_all(ctx, id)
    assert Enum.reject(rows(cid), &(elem(&1, 0) == @quest)) == broken

    # The others go on and are saved.
    guid = EntityId.player(cid)
    satchel = SupplySatchel.load(cid)
    {some, 3, 0} = SupplySatchel.add(satchel, @ore, 3)
    SupplySatchel.save(cid, satchel, some)
    Instance.items_changed(ctx.zone, guid, [@ore])
    assert %{objectives: [1, 1, 3]} = info(ctx, ctx.character).quests.quests[@quest]
    :ok = WriteBehind.flush(cid)
    assert {@quest, "accepted", %{"objectives" => [_, _, %{"current" => 3}]}} = List.keyfind(rows(cid), @quest, 0)

    # Once repaired it is there again.
    change(cid, state, "state = 'accepted'")
    assert :ok = enter(ctx, ctx.character)
    assert %{state: 1} = info(ctx, ctx.character).quests.quests[state]
    refute Map.has_key?(info(ctx, ctx.character).quests.quests, form)
  end

  test "a player whose whole quest log cannot be read comes in without quests, and nothing of it is written", ctx do
    cid = ctx.character.id
    before = rows(cid)
    Repo.query!("ALTER TABLE quests RENAME COLUMN progress TO progress_away")

    log = capture_log(fn -> assert :ok = enter(ctx, ctx.character) end)
    assert [_, line] = String.split(log, "ALARM"), "one line: #{log}"
    assert line =~ "character #{cid} "
    assert line =~ "the whole log"

    assert info(ctx, ctx.character).quests.quests == %{}
    for id <- [@quest, 5960], do: try_all(ctx, id)

    Repo.query!("ALTER TABLE quests RENAME COLUMN progress_away TO progress")
    assert rows(cid) == before
    assert :ok = enter(ctx, ctx.character)
    assert %{objectives: [1, 1, 0]} = info(ctx, ctx.character).quests.quests[@quest]
  end

  # An arrival asks from its connection's process, here the test's or a task's.
  describe "an arrival asks the database first" do
    setup do
      on_exit(fn -> Application.delete_env(:bezgelor_world, :database_ask_for_ms) end)
      {:ok, calls: :counters.new(2, [])}
    end

    defp counted(calls, i, answer) do
      fn ->
        :counters.add(calls, i, 1)
        answer.(:counters.get(calls, i))
      end
    end

    test "one that finds no database does not go to the zone", ctx do
      Application.put_env(:bezgelor_world, :database_ask_for_ms, 1_500)
      enter = counted(ctx.calls, 1, fn _ -> :ok end)
      Repo.put_dynamic_repo(ctx.away)
      assert {:error, :unavailable} = Stored.arrive(enter)
      assert :counters.get(ctx.calls, 1) == 0

      Repo.put_dynamic_repo(Repo)
      assert :ok = Stored.arrive(enter)
    end

    test "an entry that could not read is made once more, and any other refusal stands at once", ctx do
      hiccup = counted(ctx.calls, 1, &if(&1 == 1, do: {:error, :progress_unread}, else: :ok))
      assert :ok = Stored.arrive(hiccup)
      assert :counters.get(ctx.calls, 1) == 2

      other = counted(ctx.calls, 2, fn _ -> {:error, :login_cancelled} end)
      assert {:error, :login_cancelled} = Stored.arrive(other)
      assert :counters.get(ctx.calls, 2) == 1

      unread = counted(ctx.calls, 2, fn _ -> {:error, :unavailable} end)
      assert {:error, :unavailable} = Stored.arrive(unread)
      assert :counters.get(ctx.calls, 2) == 3
    end

    test "30 players arrive in an outage of five seconds: the zone goes on, and all come in with what is saved", ctx do
      {_, there} = account_with_character()
      assert :ok = enter(ctx, there)

      players =
        for _ <- 1..30 do
          {_, character} = account_with_character()
          quest = %{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil}
          :ok = DbStore.save_quest(character.id, quest)
          :ok = WriteBehind.flush(character.id)
          {character, connection()}
        end

      before = for {character, _} <- players, do: saved(character.id)
      back = :atomics.new(1, [])

      # The database of one arriving connection: away until `back`.
      ask = fn ->
        Repo.put_dynamic_repo(if :atomics.get(back, 1) == 1, do: Repo, else: ctx.away)
        Stored.answers?()
      end

      AwayDatabase.set(ctx.pid, ctx.away)

      arrivals =
        for {character, conn} <- players do
          Task.async(fn -> Stored.arrive(fn -> arrive(ctx, character, conn) end, ask) end)
        end

      # The zone answers at once all the while.
      waits =
        for _ <- 1..50 do
          Process.sleep(100)
          {micros, 1} = :timer.tc(fn -> Instance.player_count(ctx.zone) end)
          div(micros, 1_000)
        end

      assert Enum.max(waits) < 1_000, "the zone was busy: #{inspect(waits)}"
      AwayDatabase.set(ctx.pid, Repo)
      :atomics.put(back, 1, 1)

      assert Enum.uniq(Task.await_many(arrivals, 60_000)) == [:ok]

      for {character, _} <- players do
        assert %{objectives: [1, 1, 0]} = info(ctx, character).quests.quests[@quest]
        :ok = WriteBehind.flush(character.id)
      end

      assert for({character, _} <- players, do: saved(character.id)) == before
    end

    # The test's one connection to the database is busy: whoever asks waits, and is answered.
    test "a database that answers slowly delays an arrival and refuses nobody", ctx do
      slow_ms = Application.get_env(:bezgelor_world, :database_slow_ms)
      Application.put_env(:bezgelor_world, :database_slow_ms, 250)
      on_exit(fn -> Application.put_env(:bezgelor_world, :database_slow_ms, slow_ms) end)
      test = self()

      slow =
        Task.async(fn ->
          Repo.checkout(fn ->
            send(test, :busy)
            Repo.query!("SELECT pg_sleep(3)")
          end)
        end)

      assert_receive :busy, 5_000
      conn = connection()
      {micros, answer} = :timer.tc(fn -> Stored.arrive(fn -> arrive(ctx, ctx.character, conn) end) end)
      assert answer == :ok
      assert micros > 2_000_000, "the database was not slow"
      assert %{objectives: [1, 1, 0]} = info(ctx, ctx.character).quests.quests[@quest]
      Task.await(slow)
    end
  end

  # The zone would ask some fifteen times for each, one after the other, and everyone in it would wait.
  test "a database that is slow for long lets nobody in, and the zone goes on", ctx do
    Application.put_env(:bezgelor_world, :database_ask_for_ms, 4_000)
    slow_ms = Application.get_env(:bezgelor_world, :database_slow_ms)
    Application.put_env(:bezgelor_world, :database_slow_ms, 250)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :database_ask_for_ms)
      Application.put_env(:bezgelor_world, :database_slow_ms, slow_ms)
    end)

    AwayDatabase.slow(ctx.pid, 1_000)

    arrivals =
      for _ <- 1..3 do
        {_, character} = account_with_character()
        conn = connection()

        Task.async(fn ->
          AwayDatabase.slow(self(), 1_000)
          Stored.arrive(fn -> arrive(ctx, character, conn) end)
        end)
      end

    waits =
      for _ <- 1..30 do
        Process.sleep(100)
        {micros, 0} = :timer.tc(fn -> Instance.player_count(ctx.zone) end)
        div(micros, 1_000)
      end

    assert Enum.max(waits) < 1_000, "the zone was busy: #{inspect(waits)}"
    assert Enum.uniq(Task.await_many(arrivals, 60_000)) == [{:error, :unavailable}]

    AwayDatabase.slow(ctx.pid, 0)
    conn = connection()
    assert :ok = Stored.arrive(fn -> arrive(ctx, ctx.character, conn) end)
  end

  test "a player whose connection ended while their entry waited in the zone's queue is not let in", ctx do
    gone = spawn(fn -> :ok end)
    down = Process.monitor(gone)
    assert_receive {:DOWN, ^down, _, _, _}
    assert {:error, :login_cancelled} = arrive(ctx, ctx.character, gone)
    assert Instance.player_count(ctx.zone) == 0
  end

  test "each try of an arrival reads the player's buffs again", ctx do
    test = self()
    conn = connection()
    character = %{id: ctx.character.id, class: 1, race: 1, level: 10, total_xp: 0, faction_id: 167, active_path: 0}
    player = %Entity{guid: EntityId.player(ctx.character.id), type: :player, name: "Again", level: 10, position: @pos, health: 1, max_health: 1}
    read = fn -> send(test, :buffs_read) && %{} end

    AwayDatabase.set(ctx.pid, ctx.away)
    assert {:error, :progress_unread} = Instance.arrive(ctx.zone, player, character, conn, %{}, nil, read)
    assert_received :buffs_read
    assert_received :buffs_read
    refute_received :buffs_read
  end

  # At login, in the character's tracker (`Progress.Store`).
  test "a login whose progress cannot be read has no tracker, and nothing is written over what is saved", ctx do
    store = Application.get_env(:bezgelor_world, :progress_store)
    Application.put_env(:bezgelor_world, :progress_store, Progress.DbStore)
    on_exit(fn -> Application.put_env(:bezgelor_world, :progress_store, store) end)

    cid = ctx.character.id
    :ok = Reputations.save(cid, @reputation, 5_000.0)
    conn = connection()
    character = Map.take(ctx.character, [:id, :name, :level, :race, :class, :faction_id, :active_path])

    Repo.query!("ALTER TABLE character_reputations RENAME COLUMN amount TO amount_away")
    assert {:error, :unavailable} = Progress.start_tracker(conn, character)
    assert Progress.whereis(cid) == nil
    assert {:error, :unavailable} = Progress.state(cid)
    assert {:error, :unavailable} = Progress.command(cid, {:add_reputation, @reputation, 10})

    Repo.query!("ALTER TABLE character_reputations RENAME COLUMN amount_away TO amount")
    assert Reputations.amounts(cid) == %{@reputation => 5_000.0}
    assert {:ok, tracker} = Progress.start_tracker(conn, character)
    assert {:ok, %{reputation: %{@reputation => 5_000.0}}} = Progress.state(cid)
    down = Process.monitor(tracker)
    Progress.stop(cid)
    assert_receive {:DOWN, ^down, :process, ^tracker, _}, 5_000
  end

  # The character's writer waits for a database that is away and does not give the bonus up.
  test "an event's rotation bonus waits for the database and is paid once", ctx do
    test = self()
    {cid, aid} = {ctx.character.id, ctx.account.id}
    event = offered_event()
    away = ctx.away

    :ok = WriteBehind.enqueue(cid, :rewards_test, fn -> send(test, {:writer, self()}) end)
    assert_receive {:writer, writer}, 5_000
    :ok = WriteBehind.flush(cid)
    AwayDatabase.set(writer, away)

    :ok = Rotations.claim_behind(cid, aid, event, &send(test, {:told, &1}))
    refute_receive {:told, _}, 1_500
    assert Process.alive?(writer)

    AwayDatabase.set(writer, Repo)
    assert_receive {:told, [_ | _]}, 15_000

    :ok = Rotations.claim_behind(cid, aid, event, &send(test, {:told, &1}))
    :ok = WriteBehind.flush(cid)
    refute_receive {:told, _}, 200
  end

  defp offered_event do
    now = DateTime.utc_now()

    offered =
      for {type, list} <- Rotations.all(), row <- Rotations.offer(type, list, now), into: MapSet.new(), do: row.content_id

    Enum.find(1..2_000, fn id ->
      with {:ok, %{rewardRotationContentId: content}} <- BezgelorData.Store.get_public_event(id),
           do: MapSet.member?(offered, content),
           else: (_ -> false)
    end)
  end
end
