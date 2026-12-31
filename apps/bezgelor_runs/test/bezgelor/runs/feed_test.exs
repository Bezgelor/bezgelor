defmodule Bezgelor.Runs.FeedTest do
  @moduledoc "The feed: its numbers, who may read and for how long, players with another name, copies of older runs, what is deleted, and trouble (Outbox, Feed, Readers, Lines, Copies, Keeper)."
  use Bezgelor.Runs.FeedCase

  alias Bezgelor.Runs.{Copies, Copy, Keeper}
  alias BezgelorDb.{Accounts, Characters, RunFeed}

  @moduletag :no_client_data

  @id "0b9f3f0e-6a0e-4f0e-9d8e-0d2a3b1c5e77"
  defp put(n, events \\ [%{t: 0, e: "beat"}], id \\ @id),
    do: Outbox.put(id, n, events |> Enum.map(&Jason.encode!/1) |> Enum.intersperse(","))

  defp written(n), do: soon(fn -> length(lines()) == n && lines() end)

  defp player do
    n = System.unique_integer([:positive])
    {:ok, account} = Accounts.create_account("feed#{n}@test.com", "password123")

    name =
      "Feed" <>
        (n |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string())

    realm = List.first(BezgelorDb.Realms.list_realms())

    {:ok, character} =
      Characters.create_character(account.id, %{
        name: name,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
        realm_id: realm.id,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 100
      })

    character
  end

  test "numbers start with the clock and go up, also after a restart and on a new database" do
    now = System.os_time(:millisecond)
    start_feed()
    for n <- 0..4, do: put(n)

    assert [%{"seq" => first, "run" => @id, "n" => 0, "events" => [%{"e" => "beat"}]} | _] =
             lines = written(5)

    assert first >= now and first < now + 60_000
    seqs = Enum.map(lines, & &1["seq"])
    assert seqs == Enum.uniq(Enum.sort(seqs))
    assert kept(0) == 5, "whoever put them in hears of it"
  end

  defp kept(n) do
    receive do
      {:kept, more} -> kept(n + more)
    after
      100 -> n
    end
  end

  test "a restart goes on above the last number, whatever the clock says" do
    start_feed()
    put(0)
    [%{"seq" => seq}] = written(1)
    FeedRepo.update_all(from(l in "lines"), set: [seq: seq + 86_400_000])
    stop_supervised!(Outbox)
    start_supervised!({Outbox, tidy: false})
    soon(fn -> Readers.latest() == seq + 86_400_000 end)
    put(1)
    assert [_, %{"seq" => next}] = written(2)
    assert next == seq + 86_400_001
  end

  test "a reader waits for the next line, gets it at once, and gives its place back" do
    start_feed()
    assert {:ok, %{lines: [], latest: 0}} = Feed.read(0, 0)
    test = self()

    reader =
      spawn(fn -> send(test, {:read, Feed.read(0, 20), System.monotonic_time(:millisecond)}) end)

    soon(fn -> readers() != %{} end)
    refute_receive {:read, _, _}, 300
    at = System.monotonic_time(:millisecond)
    put(0)
    assert_receive {:read, {:ok, %{lines: [_], latest: latest}}, then}, 2_000
    assert latest > 0 and then - at < 1_000
    refute Process.alive?(reader)
    soon(fn -> readers() == %{} end)
    assert {:ok, %{lines: []}} = Feed.read(latest, 0.2)
  end

  defp readers, do: :sys.get_state(Readers).readers

  test "clients that are catching up get their answers one after the other; the newest lines come at once" do
    start_feed()
    put(0)
    [%{"seq" => old}] = written(1)
    FeedRepo.update_all(from(l in "lines"), set: [seq: old - 3_600_000])
    put(1)
    soon(fn -> length(lines(old)) == 1 end)
    test = self()

    ask = fn seq ->
      spawn(fn ->
        now = fn -> System.monotonic_time(:millisecond) end

        Feed.read(seq, 0, fn lines ->
          send(test, {:begins, self(), now.(), Process.info(self(), :priority)})
          receive do: (:go -> :ok)
          lines
        end)

        send(test, {:done, self(), Process.info(self(), :priority)})
      end)
    end

    [a, b, c] = for _ <- 1..3, do: ask.(0)
    assert_receive {:begins, first, _, {:priority, :low}}, 2_000
    refute_receive {:begins, _, _, _}, 700
    # (somebody who is up to date does not wait for them)
    quick = ask.(old)
    assert_receive {:begins, ^quick, _, _}, 200
    send(quick, :go)

    send(first, :go)
    at = System.monotonic_time(:millisecond)
    assert_receive {:done, ^first, {:priority, :normal}}
    assert_receive {:begins, second, then, _}, 2_000
    assert then - at >= 450, "and a pause"
    # one that is killed gives its turn back, and so does one that is killed while it waits
    [third] = [a, b, c] -- [first, second]
    Process.exit(second, :kill)
    assert_receive {:begins, ^third, _, _}, 2_000
    fourth = ask.(0)
    soon(fn -> :sys.get_state(Readers).queue != [] end)
    Process.exit(fourth, :kill)
    soon(fn -> :sys.get_state(Readers).queue == [] end)
    send(third, :go)
    assert_receive {:done, ^third, _}
    soon(fn -> :sys.get_state(Readers).turn == nil end)
  end

  test "four readers at once; one that is killed makes room" do
    start_feed()
    readers = for _ <- 1..4, do: spawn(fn -> Feed.read(0, 20) end)
    soon(fn -> map_size(readers()) == 4 end)
    assert Feed.read(0) == {:error, :full}
    Process.exit(hd(readers), :kill)
    soon(fn -> map_size(readers()) == 3 end)
    assert {:ok, _} = Feed.read(0)
    for pid <- readers, do: Process.exit(pid, :kill)
  end

  test "an answer holds about a megabyte, and a line that is longer still goes out" do
    start_feed()
    long = String.duplicate("x", 400_000)
    for n <- 0..4, do: put(n, [%{t: 0, e: "x_long", x: long}])
    soon(fn -> FeedRepo.aggregate("lines", :count) == 5 end)
    assert {:ok, %{lines: [a, _], latest: latest}} = Feed.read(0)
    assert IO.iodata_length(a) > 400_000
    seq = fn line -> line |> IO.iodata_to_binary() |> Jason.decode!() |> Map.fetch!("seq") end
    {:ok, %{lines: [_, b]}} = Feed.read(0)
    assert {:ok, %{lines: [_, _]}} = Feed.read(seq.(b))
    assert length(lines()) == 5
    put(5, [%{t: 0, e: "x_long", x: String.duplicate(long, 4)}])
    soon(fn -> Readers.latest() > latest end)
    assert {:ok, %{lines: [_]}} = Feed.read(latest)
  end

  test "a reader never sees a number before all lower ones are there, while many write" do
    start_feed()
    reader = Task.async(fn -> follow(0, [], 600) end)

    for w <- for(_ <- 1..6, do: Ecto.UUID.generate()),
        do:
          spawn(fn ->
            for(
              n <- 0..99,
              do: put(n, [%{t: n, e: "beat"}], w) && Process.sleep(Enum.random(0..8))
            )
          end)

    seen = Task.await(reader, 30_000)
    assert length(seen) == 600

    for {_run, list} <- Enum.group_by(seen, & &1["run"]),
        do: assert(Enum.map(list, & &1["n"]) == Enum.to_list(0..99))
  end

  defp follow(_seq, seen, most) when length(seen) >= most, do: Enum.reverse(seen)

  defp follow(seq, seen, most) do
    {:ok, %{lines: lines}} = Feed.read(seq, 5)
    lines = Enum.map(lines, &(&1 |> IO.iodata_to_binary() |> Jason.decode!()))

    follow(
      if(lines == [], do: seq, else: List.last(lines)["seq"]),
      Enum.reverse(lines) ++ seen,
      most
    )
  end

  test "public, and private again" do
    start_feed()
    assert Outbox.set_public(@id, true) == :ok
    assert [%{"run" => @id, "public" => true, "seq" => first}] = lines()
    assert Outbox.set_public(@id, false) == :ok
    assert [%{"run" => @id, "public" => false, "seq" => second}] = lines(), "the latest one only"
    assert second > first
  end

  test "that a run is private again is still said when its batches are long gone" do
    start_feed()
    other = Ecto.UUID.generate()
    put(0)
    written(1)
    assert Outbox.set_public(@id, true) == :ok
    assert Outbox.set_public(other, true) == :ok
    assert Outbox.set_public(@id, false) == :ok
    assert length(Lines.of_run(@id, 0)) == 1, "it is no batch, so a copy never has it"
    assert Readers.size() == Lines.size() and Lines.size().lines == 1

    back = 1_000 * 3_600_000
    FeedRepo.update_all(from(l in "lines", update: [set: [seq: l.seq - ^back]]), [])
    assert %{lines: 1} = Lines.tidy(Lines.size())
    kept = lines()
    assert [%{"run" => ^other, "public" => true}, %{"run" => @id, "public" => false}] = kept

    # Nobody takes it for a player's name when the feed starts again.
    restart_outbox()
    assert Readers.orders() == %{}
    assert lines() == kept
  end

  defp introduced(character, ref, more \\ %{}) do
    %{who: who, name: name} = RunFeed.people([character.id])[character.id]

    Map.merge(
      %{t: 0, e: "player", id: ref, class: "medic", level: 20, who: who, name: name},
      more
    )
  end

  defp anonymous(c, on? \\ true) do
    :ok = RunFeed.set_anonymous(c.account_id, c.id, on?)
    Runs.look_again()
  end

  defp said, do: for(%{"player" => _} = line <- lines(), do: Map.delete(line, "seq"))

  defp restart_outbox do
    stop_supervised!(Outbox)
    Readers.put_orders(%{})
    start_supervised!({Outbox, tidy: false})
    :sys.get_state(Outbox)
  end

  test "an anonymous player: the same id with another name, in every line before and after" do
    start_feed()
    a = player()
    guild = %{t: 0, e: "guild", id: "g1", who: "guild-1-of-many", name: "Sample Guild"}
    me = introduced(a, "p1", %{guild: "g1"})
    other = %{me | id: "p2", who: "somebody-else"}
    put(0, [guild, me, other, %{t: 5, e: "beat"}])
    [before] = written(1)
    assert Enum.at(before["events"], 1)["name"] == a.name

    anonymous(a)
    assert [line] = soon(fn -> with [_ | _] = said <- said(), do: said, else: (_ -> nil) end)
    assert %{"player" => who, "name" => "Anonymous " <> _ = name, "guild" => nil} = line
    assert who == me.who and map_size(line) == 3
    # (a run that has not heard of it yet)
    put(1, [%{me | t: 9}])
    batches = soon(fn -> with [_, _] = l <- batches(), do: l, else: (_ -> nil) end)

    assert [[g, first, second, _], [late]] = Enum.map(batches, & &1["events"])
    assert {first["who"], first["name"], first["level"]} == {who, name, 20}
    assert {late["who"], late["name"]} == {who, name}
    refute is_map_key(first, "guild") or is_map_key(late, "guild")
    assert second == Jason.decode!(Jason.encode!(other)), "nobody else changes"
    assert g == Jason.decode!(Jason.encode!(guild))
    assert RunFeed.untold() == []
    # Also after a restart, when nothing is in memory.
    restart_outbox()
    assert batches() == batches
    assert [^line] = said()

    anonymous(a, false)
    soon(fn -> said() == [%{"player" => who, "name" => a.name}] end)

    assert [[_, %{"name" => back, "guild" => "g1"}, _, _], _] =
             Enum.map(batches(), & &1["events"])

    assert back == a.name
  end

  defp batches, do: Enum.filter(lines(), & &1["events"])

  test "a renamed character, and no trace of the names before the one it has now" do
    start_feed()
    [a, b] = [player(), player()]
    put(0, [introduced(a, "p1"), introduced(b, "p2")])
    written(1)
    {:ok, a2} = Characters.admin_rename(a, a.name <> "x")
    {:ok, _} = Characters.delete_character(b.account_id, b.id)
    send(Outbox, :sweep)
    assert [batch | said] = written(3)
    assert %{"name" => new} = Enum.at(batch["events"], 0)
    assert new == a.name <> "x"
    assert %{"name" => "Anonymous " <> _} = Enum.at(batch["events"], 1)
    assert [renamed] = Enum.reject(said, &is_map_key(&1, "guild"))
    assert Map.delete(renamed, "seq") == %{"player" => introduced(a, "p1").who, "name" => new}

    {:ok, _} = Characters.admin_rename(a2, a.name <> "y")
    send(Outbox, :sweep)
    soon(fn -> Enum.any?(said(), &(&1["name"] == a.name <> "y")) end)
    anonymous(a)
    soon(fn -> Enum.all?(said(), &(&1["name"] =~ "Anonymous")) end)
    assert length(said()) == 2, "one line for each player"

    assert %{rows: []} =
             FeedRepo.query!("SELECT 1 FROM lines WHERE forever AND body LIKE $1", ["%#{a.name}%"])
  end

  test "a feed that was lost says again who is anonymous" do
    start_feed()
    a = player()
    introduced(a, "p1")
    anonymous(a)
    [line] = soon(fn -> with [_] = said <- said(), do: said, else: (_ -> nil) end)
    FeedRepo.query!("TRUNCATE lines")
    restart_outbox()
    Runs.look_again()
    assert soon(fn -> said() == [line] end)
  end

  test "names wait in the main database while nothing can be written" do
    start_feed()
    a = player()
    introduced(a, "p1")

    ExUnit.CaptureLog.capture_log(fn ->
      FeedRepo.query!("ALTER TABLE lines RENAME TO lines_away")
      for _ <- 1..3, do: anonymous(a)
      :sys.get_state(Outbox)
      assert [_] = RunFeed.untold()
      assert length(:sys.get_state(Outbox).waiting) == 1, "it does not pile up"
      FeedRepo.query!("ALTER TABLE lines_away RENAME TO lines")
      send(Outbox, :write)
      Runs.look_again()
      soon(fn -> RunFeed.untold() == [] end)
      assert [%{"name" => "Anonymous " <> _}] = said()
    end)
  end

  # -- copies of older runs ------------------------------------------------------------------

  @told [
    %{
      t: 0,
      e: "run",
      place: %{world: 382, name: "Stormtalon's Lair"},
      kind: "instance",
      started: "2026-12-28T20:12:11.482Z",
      version: "1.2.15",
      difficulty: "normal",
      sends: ["hit", "health"]
    },
    %{t: 0, e: "guild", id: "g1", who: "who-of-the-guild", name: "Sample Guild"},
    %{
      t: 0,
      e: "player",
      id: "p1",
      class: "warrior",
      level: 50,
      leader: true,
      who: "who-of-ann",
      name: "Ann",
      guild: "g1"
    },
    %{
      t: 0,
      e: "player",
      id: "p2",
      class: "medic",
      level: 49,
      who: "who-of-bob",
      name: "Bob",
      guild: "g1"
    },
    %{t: 0, e: "player", id: "p3", class: "esper", level: 48, who: "who-of-cat", name: "Cat"},
    %{t: 0, e: "health", of: %{p1: 91, p2: 92, p3: 93}},
    %{t: 0, e: "unit", id: "u1", name: "Blade-Wind", boss: true},
    %{t: 0, e: "pull", fight: 1, name: "Blade-Wind", units: ["u1"]},
    %{t: 5, e: "hit", from: "p1", to: "u1", n: 11}
  ]
  @later [
    %{t: 9, e: "hit", from: "u1", to: "p2", n: 22},
    %{t: 10, e: "public", on: false},
    %{t: 11, e: "player", id: "p4", class: "stalker", who: "who-of-dan", name: "Dan"},
    %{
      t: 12,
      e: "player",
      id: "p1",
      class: "warrior",
      level: 50,
      who: "who-of-ann",
      name: "Ann",
      guild: "g1"
    },
    %{t: 13, e: "death", id: "p3", by: "u1"},
    %{t: 14, e: "over", fight: 1, result: "won", left: 0},
    %{t: 15, e: "end", finished: true}
  ]

  defp plain(events), do: events |> Jason.encode!() |> Jason.decode!()

  test "a copy: other names, other ids, another order, and the same fight" do
    copies =
      for _ <- 1..40 do
        {first, copy} = Copy.events(Copy.new(), plain(@told))
        {then, _} = Copy.events(copy, plain(@later))
        first ++ then
      end

    for events <- copies do
      for event <- events, do: assert(Bezgelor.Runs.FeedSchema.complaints(event) == [])
      text = Jason.encode!(events)
      refute text =~ ~r/who-of|Ann|Bob|Cat|Dan|Sample|leader|level|public|20:12/
      assert hd(events)["started"] == "2026-12-28T00:00:00Z"
      players = Enum.filter(events, &(&1["e"] == "player"))
      assert Enum.map(players, & &1["id"]) |> Enum.take(4) == ~w(p1 p2 p3 p4)
      by_class = Map.new(players, &{&1["class"], &1})
      find = fn kind -> Enum.find(events, &(&1["e"] == kind)) end
      ref = fn class -> by_class[class]["id"] end

      assert find.("health")["of"] == %{
               ref.("warrior") => 91,
               ref.("medic") => 92,
               ref.("esper") => 93
             }

      assert [%{"from" => hitter, "to" => "u1"}, %{"from" => "u1", "to" => struck}] =
               Enum.filter(events, &(&1["e"] == "hit"))

      assert {hitter, struck} == {ref.("warrior"), ref.("medic")}
      assert find.("death")["id"] == ref.("esper")
      # somebody who is named twice is the same one
      assert [a, b] = Enum.filter(players, &(&1["class"] == "warrior"))
      assert Map.delete(a, "t") == Map.delete(b, "t")
      assert players |> Enum.map(& &1["name"]) |> Enum.uniq() |> length() == 4
      assert players |> Enum.map(& &1["who"]) |> Enum.uniq() |> length() == 4
      assert %{"id" => "g1", "name" => company} = find.("guild")
      assert company =~ ~r/ Company$/
      assert a["guild"] == "g1" and not is_map_key(by_class["esper"], "guild")
    end

    orders =
      for events <- copies, do: for(%{"e" => "player", "t" => 0} = p <- events, do: p["class"])

    assert length(Enum.uniq(orders)) > 1
    whos = for events <- copies, %{"who" => who} <- events, uniq: true, do: who
    assert length(whos) == 40 * 5, "nobody can be found again in another copy"
  end

  test "a copy of 200 players has 200 names" do
    players =
      for n <- 1..200,
          do: %{
            t: 0,
            e: "player",
            id: "p#{n}",
            class: "medic",
            who: "who-of-#{n}-x",
            name: "N#{n}"
          }

    {events, _} = Copy.events(Copy.new(), plain([hd(@told) | players]))
    names = for %{"name" => name} <- events, do: name
    assert length(Enum.uniq(names)) == 200
  end

  # (the numbers are the time)
  defp aged(run, hours) do
    mine = from(l in "lines", where: l.about == type(^run, Ecto.UUID))
    first = FeedRepo.one(from(l in mine, select: min(l.seq)))
    then = System.os_time(:millisecond) - hours * 3_600_000 + rem(first, 1_000_000)
    FeedRepo.update_all(mine, inc: [seq: then - first])
  end

  defp over(events \\ @later) do
    id = Ecto.UUID.generate()
    put(0, @told, id)
    Outbox.put(id, 1, events |> Enum.map(&Jason.encode!/1) |> Enum.intersperse(","), true)
    soon(fn -> length(Lines.of_run(id, 0)) == 2 end)
    id
  end

  test "a run that is over for a day is offered once more, with made-up players, and only once" do
    start_feed()
    id = over()
    assert Copies.make() == nil, "it has just ended"
    aged(id, 23)
    assert Copies.make() == nil
    aged(id, 59)
    assert Copies.make() == nil, "its start may be gone before the copy is made"
    aged(id, 30)

    assert copy = Copies.make()
    assert copy != id
    events = events(copy)
    assert %{"e" => "end", "finished" => true} = List.last(events)
    refute Jason.encode!(events) =~ "who-of"
    assert %{"run" => ^copy, "public" => true} = List.last(lines())
    assert Copies.make() == nil
    aged(copy, 30)
    assert Copies.make() == nil, "no copy of a copy"
  end

  test "no copy of a run that is going on, or of one whose start is gone" do
    start_feed()
    put(0, @told)
    soon(fn -> length(Lines.of_run(@id, 0)) == 1 end)
    aged(@id, 30)
    cut = over()
    [{first, _}, _] = Lines.of_run(cut, 0)
    FeedRepo.delete_all(from(l in "lines", where: l.seq == ^first))
    aged(cut, 30)
    assert Copies.make() == nil
  end

  test "a long run is copied a piece at a time" do
    start_feed()
    id = Ecto.UUID.generate()
    put(0, @told, id)
    long = %{t: 6, e: "x_long", x: String.duplicate("x", 250_000)}
    for n <- 1..6, do: put(n, [long], id)
    Outbox.put(id, 7, @later |> Enum.map(&Jason.encode!/1) |> Enum.intersperse(","), true)
    soon(fn -> FeedRepo.aggregate("lines", :count) == 8 end)
    aged(id, 30)
    copy = Copies.make()
    events = events(copy)
    assert Enum.count(events, &(&1["e"] == "x_long")) == 6

    sizes =
      FeedRepo.all(
        from(l in "lines",
          where: l.about == type(^copy, Ecto.UUID) and not l.forever,
          select: l.bytes
        )
      )

    assert length(sizes) == 3 and Enum.max(sizes) < 1_000_000
  end

  test "batches go after their days and past the size, the oldest first; what is said about players stays" do
    start_feed()
    for n <- 0..9, do: put(n)
    seqs = written(10) |> Enum.map(& &1["seq"])
    [forget, old] = Enum.take(seqs, 2)

    back = 73 * 3_600_000

    for seq <- [forget, old],
        do: FeedRepo.update_all(from(l in "lines", where: l.seq == ^seq), set: [seq: seq - back])

    FeedRepo.update_all(from(l in "lines", where: l.seq == ^(forget - back)),
      set: [forever: true]
    )

    left = fn -> FeedRepo.all(from(l in "lines", order_by: l.seq, select: l.seq)) end
    bytes = FeedRepo.one(from(l in "lines", select: max(l.bytes)))
    size = Lines.size()
    assert size == %{lines: 9, bytes: 9 * bytes}
    assert Lines.tidy(size) == %{lines: 1, bytes: bytes, upto: old - back}
    assert left.() == [forget - back | Enum.drop(seqs, 2)]
    Application.put_env(:bezgelor_runs, :most_bytes, 3 * bytes)
    # (from where the last one stopped; what is older than that is not looked at again)
    assert %{lines: 0} = Lines.tidy(Lines.size(), List.last(seqs))

    assert Lines.tidy(Lines.size(), old - back) == %{
             lines: 5,
             bytes: 5 * bytes,
             upto: Enum.at(seqs, 6)
           }

    assert left.() == [forget - back | Enum.take(seqs, -3)]
    assert Lines.tidy(Lines.size(), 7) == %{lines: 0, bytes: 0, upto: 7}
  end

  test "the size is counted along, from what was there" do
    start_feed()
    for n <- 0..4, do: put(n)
    written(5)
    assert Readers.size() == Lines.size()
    a = player()
    introduced(a, "p1")
    anonymous(a)
    soon(fn -> said() != [] end)
    assert Readers.size() == Lines.size(), "names do not count"
    restart_outbox()
    put(5)
    written(7)
    assert %{lines: 6} = size = Readers.size()
    assert size == Lines.size()
    Application.put_env(:bezgelor_runs, :most_bytes, 1)
    # (it goes on where the last one stopped)
    Readers.put_tidied(Lines.last())
    send(Outbox, :tidy)
    Process.sleep(300)
    assert Readers.size() == size
    Readers.put_tidied(0)
    send(Outbox, :tidy)
    soon(fn -> Readers.size() == %{lines: 0, bytes: 0} end)
    assert Lines.size() == %{lines: 0, bytes: 0}
    assert length(said()) == 1
  end

  test "a database that is gone for a while: nothing is lost, and it is said once" do
    start_feed()
    put(0)
    written(1)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        FeedRepo.query!("ALTER TABLE lines RENAME TO lines_away")
        for n <- 1..3, do: put(n)
        Process.sleep(700)
        assert Outbox.set_public(@id, true) == {:error, :down}
        assert {:error, :down} = Feed.read(0)

        assert [{:run_feed_down, "Runs: the feed's database has not answered since" <> _}] =
                 Runs.complaints()

        FeedRepo.query!("ALTER TABLE lines_away RENAME TO lines")
        assert [0, 1, 2, 3, nil] = written(5) |> Enum.map(& &1["n"])
      end)

    assert length(String.split(log, "does not answer")) == 2
    assert Runs.complaints() == []
  end

  test "staff hear of a feed that nobody reads, and of one that does not run" do
    assert Runs.complaints() == []
    start_feed()
    in_minutes = fn n -> Runs.complaints(DateTime.add(DateTime.utc_now(), n, :minute)) end
    assert in_minutes.(59) == []
    assert [{:run_feed_unread, text}] = in_minutes.(61)
    assert text =~ "nobody has read the feed since" and text =~ "3 days"

    # (somebody read just now, as far as the clock of an hour from now is concerned)
    :ets.insert(Readers, {:last_read, DateTime.add(DateTime.utc_now(), 30, :minute)})
    assert in_minutes.(61) == []
    assert [{:run_feed_unread, _}] = in_minutes.(91)

    # what is not recorded need not be read
    Runs.switch(:all, false)
    assert in_minutes.(91) == []
    Runs.switch(:all, true)

    stop_supervised!(Readers)
    assert [{:run_feed_down, "Runs: the feed is not running"}] = Runs.complaints()
  end

  test "without the feed's processes nobody waits and nothing breaks" do
    assert Feed.read(0, 5) == {:error, :down}
    assert Outbox.set_public(@id, true) == {:error, :down}
    assert Runs.look_again() == :ok
    assert %{runs: 0, waiting: 0, size: nil, last_read: nil, state: nil} = Runs.stats()
    assert Directory.find({1, 2}) == nil
  end

  test "the keeper starts everything again after it gave up, and never stops itself" do
    test = self()
    # A child that dies until it is allowed to live.
    flag = :counters.new(1, [])

    child = %{
      id: :child,
      start:
        {Task, :start_link,
         [
           fn ->
             if :counters.get(flag, 1) == 0,
               do: exit(:boom),
               else: send(test, :lives) && Process.sleep(:infinity)
           end
         ]},
      restart: :permanent
    }

    ExUnit.CaptureLog.capture_log(fn ->
      keeper = start_supervised!({Keeper, children: [child], again_ms: 200})
      Process.sleep(500)
      assert Process.alive?(keeper)
      :counters.put(flag, 1, 1)
      assert_receive :lives, 2_000
      assert Process.whereis(Keeper) == keeper
    end)
  end
end
