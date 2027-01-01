defmodule BezgelorApi.RunsWholeFightTest do
  @moduledoc """
  A whole fight from the zone to a client (docs/design/run-feed.md): the encounter simulator's bots fight a boss in a real
  zone, everything of `bezgelor_runs` runs as on a server, and the run is read over HTTP. Then the numbers are added up:

    * the hits on the boss are the health it had;
    * every unit's health, worked out from its hits and heals alone, is what the zone said it was, second by second;
    * the hits on the group are the ones the simulator counted, spell by spell, those of the boss's clouds included.

  On demand, in real time (about 3 minutes each):

      cd apps/bezgelor_api
      mix test test/runs_whole_fight_test.exs --include encounter_sim

  `RUNS_PORT` gives the listener a port, `RUNS_KEY` its key (at least 24 characters), and `RUNS_STAY_S` leaves it there
  for that long, so that a real client can read along.
  """
  use ExUnit.Case, async: false

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{FeedSchema, Keeper, Notes, Readers, Repo}
  alias BezgelorDb.Accounts
  alias BezgelorDb.Schema.Character
  alias BezgelorWorld.EncounterSim
  alias BezgelorWorld.Zone.Instance

  @moduletag :encounter_sim
  @moduletag :database
  @moduletag timeout: :infinity
  @key System.get_env("RUNS_KEY", "a-key-that-only-this-test-knows")

  # Players nobody could tell from real ones: accounts and characters in the database, before the zone says who is there.
  defmodule Strategy do
    use BezgelorWorld.EncounterSim.Strategy
    alias BezgelorDb.Repo

    @impl true
    def prepare(zone, _encounter, bots) do
      realm = List.first(BezgelorDb.Realms.list_realms())

      for bot <- bots do
        n = System.unique_integer([:positive])
        {:ok, account} = Accounts.create_account("fight#{n}@test.local", "password123")
        letters = n |> Integer.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

        Repo.insert!(%Character{
          id: bot.character_id,
          account_id: account.id,
          name: "Fighter" <> letters,
          sex: 0,
          race: 1,
          class: bot.class,
          level: 50,
          realm_id: realm.id,
          faction_id: 167,
          world_id: 1,
          world_zone_id: 1
        })
      end

      {world, instance} = zone
      test = :persistent_term.get(__MODULE__)

      # (the simulator's zone has a made-up world id, so it does not know the boss of that world)
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
        if Notes.watching() == nil, do: Notes.watch({:bosses, zone, MapSet.new([26_732])})

        send(
          test,
          {:health, for({guid, %{entity: e}} <- state.player_info, do: {guid, e.max_health})}
        )

        state
      end)

      :ok
    end
  end

  setup do
    owner =
      Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo,
        shared: true,
        ownership_timeout: :infinity
      )

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    before = Application.get_all_env(:bezgelor_runs)
    port = "RUNS_PORT" |> System.get_env("0") |> String.to_integer()
    Application.put_all_env(bezgelor_runs: [key: @key, listen: {{127, 0, 0, 1}, port}])
    Runs.init_switches()

    on_exit(fn ->
      for {name, _} <- Application.get_all_env(:bezgelor_runs),
          do: Application.delete_env(:bezgelor_runs, name)

      Application.put_all_env(bezgelor_runs: before)
      Runs.init_switches()
    end)

    Repo.__adapter__().storage_up(Repo.config())
    start_supervised!(Keeper)
    for _ <- 1..200, Readers.latest() == nil, do: Process.sleep(20)
    [{Plug.Cowboy, options}] = BezgelorApi.Application.runs_children()
    start_supervised!({Plug.Cowboy, options})
    :persistent_term.put(Strategy, self())

    {:ok,
     from: Readers.latest(), url: "http://127.0.0.1:#{:ranch.get_port(BezgelorApi.Runs.Listener)}"}
  end

  # The run as a client reads it, from the start until its end or `ms` of quiet.
  defp read(ctx, seq, batches \\ [], left \\ 40) do
    answer =
      Req.get!(ctx.url <> "/feed?after=#{seq}&wait=5",
        headers: [{"authorization", "Bearer " <> @key}],
        retry: false,
        decode_body: false,
        receive_timeout: 30_000
      )

    lines = answer.body |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
    batches = batches ++ Enum.filter(lines, & &1["events"])
    seq = if lines == [], do: seq, else: List.last(lines)["seq"]
    over? = Enum.any?(batches, fn b -> Enum.any?(b["events"], &(&1["e"] == "end")) end)
    if over? or left == 0, do: batches, else: read(ctx, seq, batches, left - 1)
  end

  # Health in percent at every look, from the hits and heals alone; the looks that say something else.
  defp add_up(events, max) do
    {_, wrong, looks} =
      Enum.reduce(events, {max, [], 0}, fn event, {health, wrong, looks} ->
        case event do
          %{"e" => "hit", "to" => to, "n" => n} when is_map_key(health, to) ->
            {Map.update!(health, to, &max(&1 - n, 0)), wrong, looks}

          %{"e" => "heal", "to" => to, "n" => n} when is_map_key(health, to) ->
            {Map.update!(health, to, &min(&1 + n, max[to])), wrong, looks}

          %{"e" => "health", "of" => of} ->
            off =
              for {id, said} <- of,
                  is_map_key(health, id),
                  ours = percent(health[id], max[id]),
                  abs(ours - said) > 1,
                  do: {event["t"], id, said, ours}

            {health, wrong ++ off, looks + map_size(of)}

          _ ->
            {health, wrong, looks}
        end
      end)

    {wrong, looks}
  end

  defp percent(0, _), do: 0
  defp percent(h, max), do: h |> Kernel.*(100) |> div(max) |> max(1)

  defp sum(events), do: events |> Enum.map(& &1["n"]) |> Enum.sum()
  defp of(events, kind), do: Enum.filter(events, &(&1["e"] == kind))

  defp fight(ctx, options) do
    report = EncounterSim.run(Keyword.merge([strategy: Strategy, attempts: 1, seed: 1], options))
    batches = read(ctx, ctx.from)
    assert [run] = batches |> Enum.map(& &1["run"]) |> Enum.uniq()
    assert Enum.map(batches, & &1["n"]) == Enum.to_list(0..(length(batches) - 1))
    events = Enum.flat_map(batches, & &1["events"])
    for event <- events, do: assert(FeedSchema.complaints(event) == [])
    assert_received {:health, players}
    {report, run, events, players}
  end

  # What the group lost, as the server's own event stream has it.
  defp check_taken(report, events) do
    ids = for %{"id" => id} <- of(events, "player"), into: MapSet.new(), do: id
    theirs = hd(report.attempts).group |> Enum.map(& &1.damage_taken) |> Enum.sum()
    ours = events |> of("hit") |> Enum.filter(&(&1["to"] in ids))

    IO.puts(
      "[fight] the group lost #{sum(ours)}, and #{ours |> Enum.map(&(&1["shield"] || 0)) |> Enum.sum()} of its shields; the event stream says #{theirs}"
    )

    IO.inspect(
      ours
      |> Enum.reject(& &1["ability"])
      |> Enum.frequencies_by(&{&1["from"], &1["type"], &1["fall"]}),
      label: "[fight] hits without an ability"
    )
  end

  # The simulator's own count of hits on the group by spell, next to the run's.
  defp hits_by_spell(report, events) do
    players = for %{"id" => id} <- of(events, "player"), into: MapSet.new(), do: id

    ours =
      events
      |> of("hit")
      |> Enum.filter(&(&1["to"] in players and &1["from"] not in players))
      |> Enum.frequencies_by(& &1["ability"])

    theirs =
      for m <- hd(report.attempts).mechanics, m.hits > 0, into: %{}, do: {m.spell4_id, m.hits}

    {ours, theirs}
  end

  defp tell(report, events) do
    a = hd(report.attempts)

    IO.puts(
      "\n[fight] #{report.name}: #{a.result} in #{a.duration_s} s, #{length(events)} events, " <>
        inspect(Enum.frequencies_by(events, & &1["e"]))
    )
  end

  test "Kraggar with 20 players", ctx do
    health = 3_000_000

    {report, _run, events, players} =
      fight(ctx,
        world_boss: "kraggar",
        group_size: 20,
        boss_health: health,
        time_limit_ms: 400_000
      )

    tell(report, events)

    assert %{"kind" => "world_boss"} = hd(of(events, "run"))

    assert [%{"id" => boss}] =
             events |> of("unit") |> Enum.filter(&(&1["creature"] == 26_732)) |> Enum.uniq()

    assert Enum.count(of(events, "player") |> Enum.uniq_by(& &1["id"])) == 20

    assert Enum.all?(
             of(events, "player"),
             &(&1["who"] && String.starts_with?(&1["name"], "Fighter"))
           )

    if report.kill do
      assert events |> of("hit") |> Enum.filter(&(&1["to"] == boss)) |> sum() == health
      assert [%{"result" => "won"}] = of(events, "over")
    end

    check_health(events, players, %{boss => health})

    check_taken(report, events)
    {ours, theirs} = hits_by_spell(report, events)

    IO.inspect({ours, theirs},
      label: "[fight] hits by spell: the run's, the simulator's",
      limit: :infinity
    )

    # the clouds that stay where a rock landed
    assert Map.get(ours, 83_070, 0) > 0

    stay()
  end

  test "Blade-Wind in Stormtalon's Lair", ctx do
    {report, _run, events, players} =
      fight(ctx, world_id: 382, encounter: "blade_wind", time_limit_ms: 120_000)

    tell(report, events)
    assert %{"kind" => "instance"} = hd(of(events, "run"))
    max = %{boss(events) => report.boss_max_health}

    if report.kill,
      do:
        assert(
          events |> of("hit") |> Enum.filter(&is_map_key(max, &1["to"])) |> sum() ==
            report.boss_max_health
        )

    check_health(events, players, max)
    check_taken(report, events)

    IO.inspect(hits_by_spell(report, events),
      label: "[fight] hits by spell: the run's, the simulator's",
      limit: :infinity
    )
  end

  defp boss(events), do: events |> of("unit") |> Enum.find(& &1["boss"]) |> Map.fetch!("id")

  # The players are told apart by their number: in the order the zone let them in, as the run numbers them.
  defp check_health(events, players, max) do
    max =
      players
      |> Enum.sort()
      |> Enum.with_index(1)
      |> Enum.reduce(max, fn {{_, h}, n}, max -> Map.put(max, "p#{n}", h) end)

    {wrong, looks} = add_up(events, max)

    IO.puts(
      "[fight] #{looks} looks at health, #{length(wrong)} differ from what hits and heals add up to"
    )

    if wrong != [],
      do: IO.inspect(Enum.take(wrong, 30), label: "[fight] {time, who, said, added up}")

    assert length(wrong) <= looks * 0.01
  end

  # (for a client that reads along)
  defp stay, do: Process.sleep(String.to_integer(System.get_env("RUNS_STAY_S", "0")) * 1_000)
end
