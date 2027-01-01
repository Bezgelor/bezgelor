defmodule BezgelorPortalWeb.RunsLiveTest do
  @moduledoc """
  "My runs" (`/runs`, docs/design/run-feed.md): the account's own runs, and who may make one public. And the Privacy tab of the account settings: making a character
  anonymous and showing it again, each after a question.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Lines, Outbox, Readers}
  alias BezgelorDb.{Accounts, Characters, RunFeed}

  @key "a-key-that-only-this-test-knows"
  @tab ~s(button[phx-value-tab="privacy"])

  setup do
    before = Application.get_all_env(:bezgelor_runs)
    Application.put_all_env(bezgelor_runs: [key: @key])

    on_exit(fn ->
      for {name, _} <- Application.get_all_env(:bezgelor_runs),
          do: Application.delete_env(:bezgelor_runs, name)

      Application.put_all_env(bezgelor_runs: before)
    end)

    {:ok, me: account()}
  end

  defp feed do
    Runs.Repo.__adapter__().storage_up(Runs.Repo.config())
    start_supervised!(Runs.Repo)
    dir = Application.app_dir(:bezgelor_runs, "priv/repo/migrations")
    Ecto.Migrator.run(Runs.Repo, dir, :up, all: true, log: false)
    Runs.Repo.query!("TRUNCATE lines")
    start_supervised!(Readers)
    start_supervised!({Outbox, tidy: false})
    for _ <- 1..100, Readers.latest() == nil, do: Process.sleep(20)
  end

  defp account do
    {:ok, a} =
      Accounts.create_account(
        "runner#{System.unique_integer([:positive])}@test.local",
        "password"
      )

    a
  end

  defp character(account) do
    letters =
      System.unique_integer([:positive])
      |> Integer.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        name: "Runner" <> letters,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
        realm_id: List.first(BezgelorDb.Realms.list_realms()).id,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 100
      })

    character
  end

  defp run_of(accounts, leader, more \\ %{}) do
    id = Ecto.UUID.generate()

    :ok =
      RunFeed.put_run(
        Map.merge(
          %{
            id: id,
            world_id: 382,
            place: "Stormtalon's Lair",
            difficulty: "normal",
            started_at: DateTime.utc_now(),
            account_ids: Enum.map(accounts, & &1.id),
            leader_account_id: leader && leader.id
          },
          more
        )
      )

    id
  end

  defp signed_in(account),
    do: Phoenix.ConnTest.init_test_session(build_conn(), %{current_account_id: account.id})

  defp open(account) do
    {:ok, view, _html} = live(signed_in(account), ~p"/runs")
    {view, render(view)}
  end

  test "without the feed there is no page, no menu entry, and nothing in the settings", %{me: me} do
    assert {:ok, view, html} = live(signed_in(me), ~p"/settings")
    assert html =~ ~s(href="/runs")
    assert has_element?(view, @tab)

    Application.delete_env(:bezgelor_runs, :key)
    assert {:error, {:live_redirect, %{to: "/dashboard"}}} = live(signed_in(me), ~p"/runs")
    assert {:ok, _view, html} = live(signed_in(me), ~p"/settings")
    refute html =~ ~s(href="/runs")
    refute html =~ "Combat logs"
    assert {:ok, view, _html} = live(signed_in(me), ~p"/settings?tab=privacy")
    render_click(view, "switch_tab", %{"tab" => "privacy"})
    refute has_element?(view, @tab)
    refute has_element?(view, "#combat-logs")
  end

  test "signed out, it leads to the sign-in" do
    assert {:error, {:redirect, %{to: "/login" <> _}}} = live(build_conn(), ~p"/runs")
  end

  defp who(character), do: RunFeed.people([character.id])[character.id].who
  defp in_feed(character), do: RunFeed.people([character.id])[character.id].name

  # -- the Privacy tab -------------------------------------------------------------------

  defp row(:all), do: "#combat-logs-all"
  defp row(character), do: "#combat-logs-#{character.id}"

  defp on?(view, of),
    do: has_element?(view, ~s(#{row(of)} button[role="switch"][aria-checked="true"]))

  defp ask(view, of), do: view |> element("#{row(of)} button") |> render_click()
  defp confirm(view), do: view |> element("#combat-logs-confirm") |> render_click()

  defp privacy(account) do
    {:ok, view, _html} = live(signed_in(account), ~p"/settings?tab=privacy")
    view
  end

  test "nobody is anonymous before they say so, and the switch only asks", %{me: me} do
    one = character(me)
    {:ok, view, _html} = live(signed_in(me), ~p"/settings")
    view |> element(@tab) |> render_click()
    refute on?(view, one)
    # (one character needs no switch for all)
    refute has_element?(view, row(:all))

    html = ask(view, one)
    assert has_element?(view, "#combat-logs-ask", "Make #{one.name} anonymous?")

    assert html =~ "Earlier runs and runs you are already in stay as recorded"
    assert html =~ "someone with its link may recognize you"

    refute on?(view, one)
    assert in_feed(one) == one.name

    view |> element("#combat-logs-ask button", "Cancel") |> render_click()
    refute has_element?(view, "#combat-logs-ask")
    # (nothing is asked any more, so nothing is confirmed)
    view |> with_target("#combat-logs") |> render_click("confirm")
    assert in_feed(one) == one.name
  end

  test "one character becomes anonymous and the other does not; no rewrite is sent, and the run stays",
       %{me: me} do
    feed()
    [one, two] = [character(me), character(me)]
    run = run_of([me], me)
    who = who(one)
    view = privacy(me)

    ask(view, one)
    confirm(view)
    assert "Anonymous " <> _ = name = in_feed(one)
    refute has_element?(view, "#combat-logs-ask")
    assert on?(view, one)
    assert has_element?(view, row(one), name)
    assert in_feed(two) == two.name
    refute on?(view, two)
    refute on?(view, :all)
    assert Lines.after_seq(0) == []

    {runs, _html} = open(me)
    assert has_element?(runs, "#run-#{run}")
    assert has_element?(runs, ~s(#runs-privacy[href="/settings?tab=privacy"]))

    ask(view, one)
    assert has_element?(view, "#combat-logs-ask", "Show #{one.name} by name again?")
    assert in_feed(one) == name

    assert has_element?(
             view,
             "#combat-logs-ask",
             "Runs you joined while anonymous stay anonymous"
           )

    confirm(view)
    assert Lines.after_seq(0) == []
    assert {in_feed(one), who(one)} == {one.name, who}
    ask(view, one)
    confirm(view)
    assert in_feed(one) == name
  end

  test "all at once, and back, also while the feed is down", %{me: me} do
    [one, two] = [character(me), character(me)]
    view = privacy(me)
    ask(view, one)
    confirm(view)
    name = in_feed(one)

    ask(view, :all)
    assert has_element?(view, "#combat-logs-ask", "Make all your characters anonymous?")
    confirm(view)
    assert in_feed(one) == name
    assert "Anonymous " <> _ = in_feed(two)
    assert on?(view, :all) and on?(view, one) and on?(view, two)
    # a new one starts so
    new = character(me)
    assert "Anonymous " <> _ = in_feed(new)

    ask(view, :all)
    assert has_element?(view, "#combat-logs-ask", "Show all your characters by name again?")
    confirm(view)
    assert {in_feed(one), in_feed(two)} == {one.name, two.name}
    refute on?(view, :all) or on?(view, one)
  end

  test "nobody changes somebody else's character", %{me: me} do
    character(me)
    theirs = character(account())
    view = privacy(me)

    for id <- [to_string(theirs.id), "-1", "1 OR 1=1", ""] do
      view |> with_target("#combat-logs") |> render_click("ask", %{"character" => id})
      refute has_element?(view, "#combat-logs-ask")
      view |> with_target("#combat-logs") |> render_click("confirm", %{"character" => id})
    end

    assert in_feed(theirs) == theirs.name
    refute has_element?(view, row(theirs))
  end

  test "the leader makes a run public, anybody who was in it takes that back, nobody else does either",
       %{me: me} do
    feed()
    {friend, stranger} = {account(), account()}
    run = run_of([me, friend], me)
    button = "#run-#{run} button"

    {view, _html} = open(friend)
    refute has_element?(view, button)
    # (a made-up event gets no further than the page's own button)
    assert render_click(view, "public", %{"run" => run, "on" => "true"}) =~ "Only the group"
    refute RunFeed.run(run).public

    {view, _html} = open(me)
    view |> element(button, "Make public") |> render_click()
    assert has_element?(view, "#run-#{run}", "Yes")
    assert RunFeed.run(run).public
    assert List.last(Lines.after_seq(0)) |> elem(1) == ~s("run":"#{run}","public":true)

    {view, _html} = open(stranger)
    refute has_element?(view, "#run-#{run}")
    render_click(view, "public", %{"run" => run, "on" => "false"})
    render_click(view, "public", %{"run" => "nonsense", "on" => "false"})
    assert RunFeed.run(run).public

    {view, _html} = open(friend)
    view |> element(button, "Take back") |> render_click()
    refute RunFeed.run(run).public
    assert List.last(Lines.after_seq(0)) |> elem(1) == ~s("run":"#{run}","public":false)
  end

  test "a run cannot be made public while the feed is down, and stays as it was", %{me: me} do
    run = run_of([me], me)
    {view, _html} = open(me)
    assert view |> element("#run-#{run} button") |> render_click() =~ "That did not work"
    refute RunFeed.run(run).public
  end

  test "with a viewer there are links to the runs, the characters and the guild, by their ids in the feed alone",
       %{me: me} do
    [one, two] = [character(me), character(me)]
    run = run_of([me], me)
    rank = %{permissions: 0x800, bank_permissions: 0, money_withdrawal_limit: 0, repair_limit: 0}

    {:ok, guild} =
      BezgelorDb.Guilds.create(%{
        type: 1,
        name: "Runners #{one.id}",
        leader_id: one.id,
        ranks:
          for(
            {i, name} <- [{0, "Leader"}, {1, "Council"}, {9, "Member"}],
            do: Map.merge(rank, %{index: i, name: name})
          ),
        data: %{motd: "", background_part_id: 4}
      })

    {view, html} = open(me)
    refute has_element?(view, "#runs-pages")
    refute html =~ "viewer.example"
    assert has_element?(view, "#run-#{run}", "Stormtalon's Lair")

    Application.put_env(:bezgelor_runs, :viewer, "https://viewer.example/{kind}/{id}")
    {view, _html} = open(me)

    link = fn kind, id ->
      ~s(a[href="https://viewer.example/#{kind}/#{id}"][rel="noopener noreferrer"])
    end

    assert has_element?(view, "#run-#{run} " <> link.("run", run), "Stormtalon's Lair")

    for c <- [one, two],
        do: assert(has_element?(view, "#runs-pages " <> link.("player", who(c)), c.name))

    its = RunFeed.people([one.id])[one.id].guild
    assert its.id == guild.id
    assert has_element?(view, "#runs-pages " <> link.("guild", its.who), guild.name)

    # (an anonymous one keeps its page, and has no guild there)
    :ok = RunFeed.set_anonymous(me.id, one.id, true)
    {view, _html} = open(me)
    assert has_element?(view, "#runs-pages " <> link.("player", who(one)), one.name)
    assert has_element?(view, "#runs-pages", in_feed(one))
    refute has_element?(view, "#runs-pages " <> link.("guild", its.who))

    # An address has the kind and the id in it and nothing more, and the site it leads to does not learn where it was.
    ids = [run | Enum.map([one, two], &who/1)]

    links =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s(a[href*="viewer.example"]))

    assert links |> LazyHTML.attribute("href") |> Enum.sort() ==
             Enum.sort(
               for {kind, id} <- Enum.zip(["run", "player", "player"], ids),
                   do: "https://viewer.example/#{kind}/#{id}"
             )

    assert links |> LazyHTML.attribute("rel") |> Enum.uniq() == ["noopener noreferrer"]
  end

  test "before the first run it says when it starts", %{me: me} do
    {view, _html} = open(me)
    refute has_element?(view, "#runs-start")

    Application.put_env(
      :bezgelor_runs,
      :start_at,
      DateTime.new!(Date.add(Date.utc_today(), 40), ~T[18:00:00])
    )

    {view, _html} = open(me)
    assert has_element?(view, "#runs-start", "18:00 UTC")
  end

  test "the privacy policy tells of recorded runs where there are any, and only there" do
    text = fn ->
      build_conn()
      |> get(~p"/privacy")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.text()
      |> String.replace(~r/\s+/, " ")
    end

    said = text.()
    assert said =~ "Recorded runs"
    assert said =~ "websites that draw recorded runs"
    refute said =~ "Links that leave our website"
    Application.put_env(:bezgelor_runs, :viewer, "https://viewer.example/{kind}/{id}")
    assert text.() =~ "If you click such a link, your browser goes there"

    assert said =~
             "You can make your characters anonymous for future runs in your account settings. For the rest there is no switch in the game"

    Application.delete_env(:bezgelor_runs, :key)
    refute text.() =~ "ecorded runs"
    assert text.() =~ "There is no switch in the game or website"
  end
end
