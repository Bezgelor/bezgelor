defmodule BezgelorApi.RunsFeedTest do
  @moduledoc """
  The feed's listener (BezgelorApi.Runs.Router, docs/design/run-feed.md), over HTTP as a client reads it: the key, the limits,
  waiting for news, packed answers, a client that hangs up, and that no listener starts without the settings.
  """
  use BezgelorDb.DataCase, async: false

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Outbox, Readers, Repo}

  @moduletag :no_client_data
  @key "a-key-that-only-this-test-knows"
  @run "0b9f3f0e-6a0e-4f0e-9d8e-0d2a3b1c5e77"

  setup do
    before = Application.get_all_env(:bezgelor_runs)
    Application.put_all_env(bezgelor_runs: [key: @key, listen: {{127, 0, 0, 1}, 0}])

    on_exit(fn ->
      for {name, _} <- Application.get_all_env(:bezgelor_runs),
          do: Application.delete_env(:bezgelor_runs, name)

      Application.put_all_env(bezgelor_runs: before)
    end)

    [{Plug.Cowboy, options}] = BezgelorApi.Application.runs_children()
    start_supervised!({Plug.Cowboy, options})
    # (each test asks for another address, so that one's limit does not reach the next)
    {:ok,
     url: "http://127.0.0.1:#{:ranch.get_port(BezgelorApi.Runs.Listener)}",
     from: "10.0.0.#{System.unique_integer([:positive])}"}
  end

  defp feed do
    Repo.__adapter__().storage_up(Repo.config())
    start_supervised!(Repo)

    Ecto.Migrator.run(Repo, Application.app_dir(:bezgelor_runs, "priv/repo/migrations"), :up,
      all: true,
      log: false
    )

    Repo.query!("TRUNCATE lines")
    start_supervised!(Readers)
    start_supervised!({Outbox, tidy: false})
    for _ <- 1..100, Readers.latest() == nil, do: Process.sleep(20)
  end

  defp get(ctx, path, headers \\ [], key \\ @key) do
    Req.get!(ctx.url <> path,
      headers: [{"authorization", "Bearer " <> key}, {"x-forwarded-for", ctx.from} | headers],
      retry: false,
      decode_body: false,
      compressed: false,
      receive_timeout: 30_000
    )
  end

  defp header(response, name), do: response |> Req.Response.get_header(name) |> List.first()

  test "no key, a wrong one, and a page that is not there", ctx do
    assert get(ctx, "/feed", [], "wrong").status == 401
    assert get(ctx, "/feed", [], "").status == 401
    assert get(ctx, "/other", [], "wrong").status == 401

    assert Req.get!(ctx.url <> "/hello", headers: [{"x-forwarded-for", ctx.from}], retry: false).status ==
             401

    assert get(ctx, "/other").status == 404
    refute get(ctx, "/feed", [], "wrong").body =~ @key
  end

  test "down is down, not empty", ctx do
    assert %{status: 503} = answer = get(ctx, "/feed?after=0")
    assert header(answer, "retry-after") == "10"
  end

  test "lines, packed for whoever takes that, and hello", ctx do
    feed()
    Outbox.set_public(@run, true)
    Outbox.set_public(Ecto.UUID.generate(), false)
    answer = get(ctx, "/feed?after=0&wait=20")
    assert answer.status == 200
    assert header(answer, "content-type") == "application/x-ndjson"

    assert [%{"seq" => a, "run" => @run, "public" => true}, %{"seq" => b, "public" => false}] =
             answer.body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

    assert header(answer, "feed-latest") == to_string(b)
    packed = get(ctx, "/feed?after=#{a}", [{"accept-encoding", "gzip, br"}])
    assert header(packed, "content-encoding") == "gzip"
    assert packed.body |> :zlib.gunzip() |> Jason.decode!() |> Map.fetch!("seq") == b
    assert get(ctx, "/feed?after=#{b}").body == ""

    assert %{"protocol" => 1, "project" => "Bezgelor", "realm" => realm, "latest" => ^b} =
             get(ctx, "/hello").body |> Jason.decode!()

    assert is_binary(realm)
  end

  test "numbers that are none", ctx do
    for query <- ["after=x", "after=-1", "after=1.5", "wait=soon", "after=99999999999999999999"],
        do: assert(get(ctx, "/feed?#{query}").status == 400, query)
  end

  test "ten requests a second from one address", ctx do
    statuses = for _ <- 1..30, do: get(ctx, "/other").status
    assert 429 in statuses
    assert get(%{ctx | from: ctx.from <> "1"}, "/other").status == 404

    # (whoever is not behind the web server cannot say who they are; here everybody is on this machine)
  end

  test "four wait at once, the fifth is told to come back; whoever hangs up makes room", ctx do
    feed()

    waiting =
      for n <- 1..4,
          do: spawn(fn -> get(%{ctx | from: ctx.from <> "-#{n}"}, "/feed?after=0&wait=20") end)

    for _ <- 1..100, map_size(:sys.get_state(Readers)) < 4, do: Process.sleep(20)
    assert %{status: 429} = answer = get(ctx, "/feed?after=0")
    assert header(answer, "retry-after") == "5"

    # A client that hangs up in the middle of its wait.
    port = :ranch.get_port(BezgelorApi.Runs.Listener)
    Process.exit(hd(waiting), :kill)
    :ok = Finch.stop_pool(Req.Finch, {:http, "127.0.0.1", port}) |> then(fn _ -> :ok end)
    for _ <- 1..150, map_size(:sys.get_state(Readers)) > 3, do: Process.sleep(20)
    assert map_size(:sys.get_state(Readers)) < 4
    for pid <- waiting, do: Process.exit(pid, :kill)
  end

  test "no listener without the settings" do
    Application.delete_env(:bezgelor_runs, :key)
    refute Runs.configured?()
    assert BezgelorApi.Application.runs_children() == []
  end
end
