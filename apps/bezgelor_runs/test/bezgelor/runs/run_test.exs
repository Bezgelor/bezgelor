defmodule Bezgelor.Runs.RunTest do
  @moduledoc "One run from its zone's notes to the feed (Bezgelor.Runs.Run, Outbox): when it begins, what is lost and said to be, when it ends."
  use Bezgelor.Runs.FeedCase

  @moduletag :no_client_data

  setup do
    clock = :counters.new(1, [])
    {:ok, clock: clock, now: fn -> :counters.get(clock, 1) end}
  end

  @walk_in [{:enter, 0, 1, 11, 1, 20}, {:unit, 0, 100, 17_160, true}]
  defp hit(t, n \\ 100), do: {:hit, t, 1, 100, n, 7, {0, 0, 0, 1, false, false, false}}
  defp kinds(events), do: Enum.map(events, & &1["e"])

  test "a run is in the feed a second after its first hit, and ends with its zone" do
    start_feed()
    run = run() |> tell(@walk_in)
    Process.sleep(1_300)
    assert lines() == [], "nobody has fought yet"
    run = tell(run, [hit(5_000), hit(5_100)])

    assert ~w(run player unit pull ability hit hit) =
             soon(fn -> with [_ | _] = e <- events(run.id), do: kinds(e), else: (_ -> nil) end)

    assert_received {:put_run,
                     %{
                       id: id,
                       world_id: 382,
                       place: "Stormtalon's Lair",
                       difficulty: "normal",
                       account_ids: [],
                       leader_account_id: nil,
                       started_at: %DateTime{}
                     }}

    assert id == run.id
    monitor = Process.monitor(run.pid)
    tell(run, [hit(5_200)])
    send(run.zone, :stop)
    assert_receive {:DOWN, ^monitor, _, _, :normal}, 5_000
    assert ["hit", "over", "end"] = run.id |> events() |> kinds() |> Enum.take(-3)
  end

  test "the first batch is marked, and the last one of a run with a boss fight" do
    start_feed()

    marks = fn boss? ->
      run = run() |> tell([hd(@walk_in), {:unit, 0, 100, 17_160, boss?}, hit(0)])
      soon(fn -> events(run.id) != [] end)
      tell(run, [hit(100)])
      send(run.zone, :stop)
      soon(fn -> "end" in kinds(events(run.id)) end)

      FeedRepo.all(
        from(l in "lines",
          where: l.about == type(^run.id, Ecto.UUID),
          order_by: l.seq,
          select: {l.first, l.last}
        )
      )
    end

    assert [{true, false} | rest] = marks.(true)
    assert List.last(rest) == {false, true}
    assert Enum.count(rest, &elem(&1, 1)) == 1
    refute Enum.any?(marks.(false), &elem(&1, 1))
  end

  test "a zone that crashes: the run says that something is missing, and ends" do
    start_feed()
    run = run() |> tell(@walk_in ++ [hit(0)])
    send(run.zone, :crash)

    assert ["hit", "gap", "over", "end"] =
             soon(fn ->
               with e when length(e) > 7 <- events(run.id),
                    do: e |> kinds() |> Enum.take(-4),
                    else: (_ -> nil)
             end)
  end

  test "a bundle that was dropped, one that never came, and notes the zone left out are gaps", %{
    now: now
  } do
    start_feed()
    run = run(%{}, %{now: now}) |> tell(@walk_in ++ [hit(0)]) |> tell([hit(10)])
    run = %{run | seq: 5} |> tell([hit(20)]) |> tell([hit(30)], 4)
    Application.put_env(:bezgelor_runs, :max_waiting, 0)
    Runs.init_switches()
    assert Directory.send_notes(run.pid, run.counter, run.seq, 0, [hit(40), hit(41)]) == :dropped
    Application.put_env(:bezgelor_runs, :max_waiting, 100)
    Runs.init_switches()
    tell(%{run | seq: run.seq + 1}, [hit(50)])
    events = soon(fn -> with e when length(e) > 12 <- events(run.id), do: e, else: (_ -> nil) end)

    assert [
             {"hit", _},
             {"hit", _},
             {"gap", nil},
             {"hit", _},
             {"gap", 4},
             {"hit", _},
             {"gap", 2},
             {"hit", _}
           ] = events |> Enum.map(&{&1["e"], &1["lost"]}) |> Enum.take(-8)

    assert :counters.get(run.counter, 1) == 0, "all notes are out of the mailbox"
  end

  test "an instance nobody is in for 5 minutes is over; whoever comes back in time goes on", %{
    clock: clock,
    now: now
  } do
    start_feed()
    run = run(%{}, %{now: now}) |> tell(@walk_in ++ [hit(0), {:leave, 1_000, 1}])
    Process.sleep(1_200)
    :counters.put(clock, 1, 299_000)
    Process.sleep(1_200)
    run = tell(run, [{:enter, 299_000, 1, 11, 1, 20}])
    Process.sleep(1_200)
    :counters.put(clock, 1, 900_000)
    Process.sleep(1_200)
    assert Process.alive?(run.pid)
    tell(run, [{:leave, 900_000, 1}])
    Process.sleep(1_200)
    :counters.put(clock, 1, 1_200_001)
    soon(fn -> not Process.alive?(run.pid) end)
    assert %{"e" => "end", "finished" => false} = run.id |> events() |> List.last()
  end

  test "a world boss's run ends a minute after it fell, or 5 minutes after the last hit", %{
    clock: clock,
    now: now
  } do
    start_feed()
    boss = %{kind: :bosses, boss: 26_732, world_id: 51}
    [fell, left] = for _ <- 1..2, do: run(boss, %{now: now}) |> tell(@walk_in ++ [hit(0)])
    tell(fell, [{:fell, 1_000, 100, :killed}])
    Process.sleep(1_200)
    :counters.put(clock, 1, 60_000)
    Process.sleep(1_200)
    assert Process.alive?(fell.pid)
    :counters.put(clock, 1, 61_000)
    soon(fn -> not Process.alive?(fell.pid) end)
    assert %{"finished" => true} = fell.id |> events() |> List.last()
    assert Process.alive?(left.pid)
    :counters.put(clock, 1, 300_000)
    soon(fn -> not Process.alive?(left.pid) end)
    assert %{"e" => "end", "finished" => false} = left.id |> events() |> List.last()
  end

  test "world boss loot can be awarded after a minute but cannot hold the run open forever", %{
    now: now,
    clock: clock
  } do
    start_feed()

    [claimed, left] =
      for _ <- 1..2 do
        run(%{kind: :bosses, boss: 26_732, world_id: 51}, %{now: now})
        |> tell(
          @walk_in ++ [hit(0), {:fell, 1_000, 100, :killed}, {:loot, 1_000, 100, 15, 555, 1}]
        )
      end

    soon(fn -> Enum.all?([claimed, left], fn r -> "loot" in kinds(events(r.id)) end) end)
    :counters.put(clock, 1, 91_000)
    send(left.pid, :second)
    assert :sys.get_state(left.pid).over_at == nil
    tell(claimed, [{:award, 91_000, 15, 1, 1}])
    soon(fn -> not Process.alive?(claimed.pid) end)

    assert [%{"e" => "award", "drop" => "d1", "to" => "p1"}, %{"e" => "end"}] =
             Enum.take(events(claimed.id), -2)

    :counters.put(clock, 1, 181_000)
    soon(fn -> not Process.alive?(left.pid) end)
    refute "award" in kinds(events(left.id))
  end

  test "switched off, a run ends with a gap; world bosses have a switch of their own" do
    start_feed()

    [dungeon, boss] =
      for about <- [%{}, %{kind: :bosses, boss: 26_732}],
          do: run(about) |> tell(@walk_in ++ [hit(0)])

    soon(fn -> events(dungeon.id) != [] and events(boss.id) != [] end)
    Runs.switch(:world_bosses, false)
    soon(fn -> not Process.alive?(boss.pid) end)
    assert "gap" in kinds(events(boss.id))
    assert Process.alive?(dungeon.pid)
    Runs.switch(:all, false)
    soon(fn -> not Process.alive?(dungeon.pid) end)
    assert List.last(events(dungeon.id))["e"] == "end"
  end

  test "a clean stop of the server ends the runs in the feed" do
    start_feed()
    run = run() |> tell(@walk_in ++ [hit(0)])
    soon(fn -> events(run.id) != [] end)
    run = tell(run, [hit(100)])
    # (in the order the server stops them)
    stop_supervised!(Runs.Supervisor.Runs)
    stop_supervised!(Directory)
    stop_supervised!(Outbox)

    assert %{num_rows: n} =
             FeedRepo.query!(
               "SELECT 1 FROM lines WHERE body LIKE '%\"e\":\"end\"%' AND body LIKE $1",
               ["%#{run.id}%"]
             )

    assert n == 1
  end

  test "a delayed first lookup fixes the name for the rest of the run",
       %{
         now: now,
         clock: clock
       } do
    start_feed()
    ann = %{account_id: 501, who: "who-of-ann-1", name: "Ann Example"}
    known = :ets.new(:known, [:public])
    :ets.insert(known, {:people, :down})

    people = fn ids ->
      case :ets.lookup(known, :people) do
        [people: :down] -> raise "no answer"
        [people: people] -> Map.take(people, ids)
      end
    end

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        run =
          run(%{leader: fn _ -> 11 end}, %{now: now, people: people})
          |> tell(@walk_in ++ [hit(0)])

        assert [%{"class" => "warrior"} = player] =
                 soon(fn -> with [_ | _] = p <- players(run), do: p, else: (_ -> nil) end)

        refute player["name"]
        :ets.insert(known, {:people, %{11 => ann}})
        :counters.put(clock, 1, 10_001)

        assert %{"name" => "Ann Example", "who" => "who-of-ann-1", "leader" => true} =
                 soon(fn -> Enum.find(players(run), & &1["name"]) end)

        assert_receive {:put_run, %{account_ids: [501], leader_account_id: 501}}
        # A second arrival can change leadership, but must not refresh the first name.
        :ets.insert(known, {:people, %{11 => %{ann | name: "Anonymous 482137"}}})
        tell(run, [{:enter, 5, 2, 12, 4, 20}, hit(5)])
        soon(fn -> Enum.count(events(run.id), &(&1["e"] == "hit")) == 2 end)

        assert %{"name" => "Ann Example"} =
                 List.last(Enum.filter(players(run), &(&1["id"] == "p1")))

        assert :sys.get_state(run.pid).story.people[11].name == ann.name
      end)

    assert log =~ "could not look up players"
  end

  test "the group's leader changes" do
    start_feed()
    leads = :counters.new(1, [])
    :counters.put(leads, 1, 11)

    people = fn ids ->
      Map.new(ids, &{&1, %{account_id: &1 * 10, who: "who-of-#{&1}-x", name: "Name #{&1}"}})
    end

    run =
      run(%{leader: fn ids -> Enum.find(ids, &(&1 == :counters.get(leads, 1))) end}, %{
        people: people
      })
      |> tell(@walk_in ++ [hit(0)])

    assert_receive {:put_run, %{leader_account_id: 110, account_ids: [110]}}, 3_000
    :counters.put(leads, 1, 12)
    tell(run, [{:enter, 5, 2, 12, 4, 20}])
    assert_receive {:put_run, %{leader_account_id: 120, account_ids: [110, 120]}}, 3_000

    assert %{"p1" => nil, "p2" => true} =
             soon(fn ->
               with p when length(p) == 3 <- players(run),
                    do: Map.new(p, &{&1["id"], &1["leader"]}),
                    else: (_ -> nil)
             end)
  end

  defp players(run), do: Enum.filter(events(run.id), &(&1["e"] == "player"))

  test "while the outbox writes nothing, 30 batches wait, then detail goes and the rest stays", %{
    now: now
  } do
    start_feed(outbox: false)
    # (whoever stands in for the outbox takes the batches and says nothing)
    test = self()

    start_supervised!(
      {Task, fn -> Process.register(self(), Outbox) && send(test, :ready) && relay(test) end}
    )

    assert_receive :ready
    run = run(%{}, %{now: now}) |> tell(@walk_in)
    run = Enum.reduce(1..30, run, fn n, run -> flush(tell(run, [hit(n)])) end)

    for n <- 0..29 do
      assert_receive {:put, body, _last?}
      assert body =~ ~s("n":#{n},)
    end

    run =
      run
      |> tell([hit(100), {:death, 101, 1, 100}, hit(102)])
      |> flush()
      |> tell([hit(103), {:alive, 104, 1}])
      |> flush()

    refute_received {:put, _, _}
    send(run.pid, {:kept, 30})
    assert_receive {:put, body, _last?}
    assert body =~ ~s("n":30)
    events = Jason.decode!("{" <> body <> "}")["events"]
    assert ["gap", "death", "over", "alive"] = kinds(events) -- ["pull"]
    flush(tell(run, [hit(200)]))
    assert_receive {:put, body, _last?}
    assert body =~ ~s("e":"hit")
  end

  defp relay(test) do
    receive do
      {:"$gen_cast", {:put, _pid, body, %{last: last?}}} -> send(test, {:put, body, last?})
      _ -> :ok
    end

    relay(test)
  end

  defp flush(run) do
    send(run.pid, :second)
    :sys.get_state(run.pid)
    run
  end

  test "a second with more than a batch holds becomes several" do
    start_feed()
    run = run() |> tell(@walk_in ++ for(n <- 0..24_000, do: hit(n)))

    hits =
      soon(
        fn ->
          with e when length(e) > 20_000 <- events(run.id),
               do: Enum.count(e, &(&1["e"] == "hit")),
               else: (_ -> nil)
        end,
        15_000
      )

    assert hits == 24_001
    sizes = FeedRepo.all(from(l in "lines", select: l.bytes))
    assert length(sizes) > 1 and Enum.max(sizes) < 1_000_000
  end
end
