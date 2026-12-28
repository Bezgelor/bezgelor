defmodule BezgelorPortalWeb.Admin.MatchingLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false

  alias BezgelorDb.Authorization
  alias BezgelorWorld.Group
  alias BezgelorWorld.Matching.{Core, Manager, Match, Roles, Rules}
  alias BezgelorWorld.Portal

  @moduletag permissions: ["server.view_logs", "instances.close"]

  setup do
    maps = Portal.matching_maps()

    # An available map every team size can use (no role composition to satisfy).
    map = Enum.find(maps, &(&1.available? and &1.team_size >= 2 and not Rules.composition_enforced?(&1.match_type) and not Rules.pvp?(&1.match_type)))
    assert map, "the game data has a runnable group finder map"

    on_exit(fn -> :sys.replace_state(Manager, fn s -> %{s | core: Core.new([])} end) end)

    {:ok, map: map, maps: maps}
  end

  defp player(cid, class, name, level),
    do: %{cid: cid, name: name, level: level, class: class, faction: 166, online: true}

  defp req(map, player, opts) do
    %{
      kind: :maps,
      party?: false,
      player: player,
      members: [player],
      match_type: map.match_type,
      map_ids: [map.id],
      game_type_id: 0,
      flags: Keyword.get(opts, :flags, 0),
      roles: Keyword.fetch!(opts, :roles),
      prime_level: 0
    }
  end

  # Two solo requests waiting (queued 12 s ago), a proposal for a third player
  # who asked not to find others, and a running match of two more. The two are a
  # real group: the finder's one-second tick takes a member who is not in the
  # match's group out of the match. Returns the group's id.
  defp seed(map) do
    {:ok, group_id} = Group.Manager.form_group([10, 11], 10)
    on_exit(fn -> for cid <- [10, 11], do: Group.Manager.leave_group(cid, group_id) end)

    :sys.replace_state(Manager, fn state ->
      now = System.monotonic_time(:millisecond)
      level = max(map.min_level, 1)
      core = Core.new(map: fn id -> if id == map.id, do: map end, available?: fn _ -> true end, shuffle: & &1)

      {core, _} = Core.queue(core, req(map, player(1, 1, "Tankard", level), roles: Roles.tank()), now - 12_000)
      {core, _} = Core.queue(core, req(map, player(2, 3, "Mender", level), roles: Roles.healer()), now - 12_000)
      {core, _} = Core.queue(core, req(map, player(3, 5, "Lonewolf", level), flags: 0x80, roles: Roles.dps()), now - 2_000)

      [proposal] = Map.values(core.proposals)
      proposal = %{proposal | responses: Map.merge(proposal.responses, %{98 => true, 99 => false})}
      core = %{core | proposals: Map.put(core.proposals, proposal.id, proposal)}

      {core, effects} = Core.force_match(core, [player(10, 1, "Bruiser", level), player(11, 3, "Sparkle", level)], map.id, now)
      [{:form_match, match_id}] = Enum.filter(effects, &match?({:form_match, _}, &1))
      {core, _} = Match.ready(core, match_id, group_id, {map.world_id, 4242}, now)
      # the tick's own check, so that a test shows here what a tick would do to it
      {core, _} = Match.group_check(core, &Group.Manager.group_id/1, now)

      %{state | core: core}
    end)

    Manager.sync()
    group_id
  end

  test "lists the queued players with their roles, match type, map and wait", %{conn: conn, map: map} do
    seed(map)
    {:ok, view, html} = live(conn, ~p"/admin/matching")

    assert html =~ "Group Finder"
    assert has_element?(view, "#queue", "Tankard")
    assert has_element?(view, "#queue", "Mender")
    assert has_element?(view, "#queue", "tank")
    assert has_element?(view, "#queue", "healer")
    assert has_element?(view, "#queue", map.name)
    assert has_element?(view, "#queue", map.match_type |> Rules.match_type_name() |> to_string() |> String.replace("_", " "))
    assert has_element?(view, "#queue", "solo")

    # waited at least 12 s: "12 s" .. "19 s"
    assert render(view) =~ ~r/\b1[2-9] s\b/
    assert has_element?(view, "#average-waits")
  end

  test "shows the totals", %{conn: conn, map: map} do
    seed(map)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    # queued: 1, 2 waiting + 3 in a proposal; 10 and 11 are in the match (their forced request is gone)
    assert has_element?(view, "#stat-players", "3")
    assert has_element?(view, "#stat-entries", "3")
    assert has_element?(view, "#stat-proposals", "1")
    assert has_element?(view, "#stat-matches", "1")
    assert has_element?(view, "#stat-role-checks", "0")
  end

  test "shows a proposal's answers", %{conn: conn, map: map} do
    seed(map)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    assert has_element?(view, "[id^=proposal-]", "Lonewolf: waiting")
    assert has_element?(view, "[id^=proposal-]", "98: accepted")
    assert has_element?(view, "[id^=proposal-]", "99: declined")
    assert has_element?(view, "[id^=proposal-]", "left")
  end

  test "shows a match: members with roles, instance, group, closing", %{conn: conn, map: map} do
    group_id = seed(map)
    [match] = Map.values(Manager.state().matches)

    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    assert has_element?(view, "#match-#{match.id}", "Bruiser")
    assert has_element?(view, "#match-#{match.id}", "Sparkle")
    assert has_element?(view, "#match-#{match.id}", "#{map.world_id}/4242")
    assert has_element?(view, "#match-#{match.id}", to_string(group_id))
    assert has_element?(view, "#match-#{match.id}", "in_progress")
  end

  test "an admin with the permission removes a player; the queue shrinks and it is audited", %{conn: conn, admin: admin, map: map} do
    seed(map)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")
    assert has_element?(view, "#queue", "Tankard")

    view |> element("#queue button[phx-value-cid='1']", "Remove from queue") |> render_click()

    refute has_element?(view, "#queue", "Tankard")
    assert has_element?(view, "#queue", "Mender")
    assert has_element?(view, "#matching-notice", "Character 1 removed")
    assert Core.queued_types(Manager.state(), 1) == []

    entry = Enum.find(Authorization.list_audit_log(admin_id: admin.id), &(&1.action == "matching.remove_player"))
    assert entry
    assert entry.target_id == 1
  end

  test "an admin closes a match; it is gone and audited", %{conn: conn, admin: admin, map: map} do
    seed(map)
    [match] = Map.values(Manager.state().matches)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    view |> element("#match-#{match.id} button", "Close match") |> render_click()

    refute has_element?(view, "#match-#{match.id}")
    assert Manager.state().matches == %{}
    assert has_element?(view, "#matching-notice", "closed")
    assert "matching.close_match" in Enum.map(Authorization.list_audit_log(admin_id: admin.id), & &1.action)
  end

  test "an admin announces a restart: the queue is emptied, nobody is left to tell, and it is audited", %{conn: conn, admin: admin, map: map} do
    seed(map)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")
    assert has_element?(view, "#queue", "Tankard")

    view |> element("#announce-restart") |> render_click()

    assert has_element?(view, "#matching-notice", "Restart announced")
    refute has_element?(view, "#queue", "Tankard")
    assert Core.queued_types(Manager.state(), 1) == []

    entry = Enum.find(Authorization.list_audit_log(admin_id: admin.id), &(&1.action == "matching.announce_restart"))
    assert entry
    assert entry.details["queued"] >= 1
  end

  test "force match refuses cleanly when none of the characters is online", %{conn: conn, admin: admin, map: map} do
    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    html =
      view
      |> form("#force-match", %{map_id: to_string(map.id), extra_ids: "999991, 999992"})
      |> render_submit()

    assert html =~ "none of those characters is online"
    assert Manager.state().matches == %{}
    refute "matching.force_match" in Enum.map(Authorization.list_audit_log(admin_id: admin.id), & &1.action)

    # nothing at all picked
    html = view |> form("#force-match", %{map_id: to_string(map.id)}) |> render_submit()
    assert html =~ "none of those characters is online"
  end

  @tag permissions: ["server.view_logs"]
  test "without the action permission there are no buttons and the events are refused", %{conn: conn, map: map} do
    seed(map)
    {:ok, view, _html} = live(conn, ~p"/admin/matching")

    # the data is visible
    assert has_element?(view, "#queue", "Tankard")
    assert has_element?(view, "#matches")

    refute has_element?(view, "button[phx-click='remove_player']")
    refute has_element?(view, "button[phx-click='close_match']")
    refute has_element?(view, "#force-match")
    refute has_element?(view, "#announce-restart")

    html = render_hook(view, "announce_restart", %{})
    assert html =~ "Needs instances.close"

    html = render_hook(view, "remove_player", %{"cid" => "1"})
    assert html =~ "Needs instances.close"
    assert Core.queued_types(Manager.state(), 1) == [map.match_type]
  end

  test "an empty finder says so", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/matching")
    assert html =~ "Nobody is queued"
    assert has_element?(view, "#stat-players", "0")
    assert html =~ "No matches running"
  end

  test "the map list marks which maps the server can run, and filters by match type", %{conn: conn, maps: maps, map: map} do
    unavailable = Enum.find(maps, &(not &1.available?))
    assert unavailable, "the client has maps this server cannot run"

    {:ok, view, _html} = live(conn, ~p"/admin/matching")
    html = view |> element("#tab-maps") |> render_click()

    assert html =~ "#{length(maps)} maps"
    assert has_element?(view, "#map-#{map.id} .badge-success", "available")
    assert has_element?(view, "#map-#{unavailable.id} .badge-ghost", "not available")

    view |> form("#map-filter", %{type: to_string(map.match_type)}) |> render_change()

    expected = Enum.count(maps, &(&1.match_type == map.match_type))
    assert has_element?(view, "#map-#{map.id}")
    assert length(Regex.scan(~r/id="map-\d+"/, render(view))) == expected
    refute has_element?(view, "#map-#{other_type_map(maps, map).id}")
  end

  defp other_type_map(maps, map), do: Enum.find(maps, &(&1.match_type != map.match_type))

  test "the nav links to the page", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/matching")
    assert html =~ "/admin/matching"
    assert html =~ "Group Finder"
  end

  describe "battlegrounds" do
    # A running Walatiki Temple match of two players (Red and Blue), in preparation.
    defp seed_battleground(map_id \\ 27) do
      :sys.replace_state(Manager, fn state ->
        now = System.monotonic_time(:millisecond)
        map = BezgelorWorld.Matching.Data.map(map_id)
        core = Core.new(map: fn id -> if id == map.id, do: map end, available?: fn _ -> true end, shuffle: & &1)

        {core, effects} = Core.force_match(core, [player(20, 1, "Redfang", 10), player(21, 1, "Bluebolt", 10)], map.id, now)
        [{:form_match, match_id}] = Enum.filter(effects, &match?({:form_match, _}, &1))
        {core, _} = Match.ready(core, match_id, nil, {map.world_id, 4343}, now)
        {core, _} = Match.member_entered(core, 20, {map.world_id, 4343}, now)
        {core, _} = Match.member_entered(core, 21, {map.world_id, 4343}, now)
        %{state | core: core}
      end)

      Manager.sync()
    end

    test "a battleground shows its state, the teams and, once over, the winner", %{conn: conn} do
      seed_battleground()
      {:ok, view, _html} = live(conn, ~p"/admin/matching")

      assert has_element?(view, "#matches", "Walatiki Temple")
      assert has_element?(view, "#matches .badge-error", "Red")
      assert has_element?(view, "#matches .badge-info", "Blue")
      assert has_element?(view, "[id^=battleground-]", "preparation")

      [%{id: id}] = Portal.matching_snapshot().matches
      :sys.replace_state(Manager, fn state ->
        {core, _} = Match.pvp_finished(state.core, {797, 4343}, 1, :completed, System.monotonic_time(:millisecond))
        %{state | core: core}
      end)

      send(view.pid, :refresh)
      assert render(view) =~ "winner: Blue (completed)"
      assert has_element?(view, "#match-#{id}")
    end

    test "Halls of the Bloodsworn is listed as a battleground like Walatiki Temple", %{conn: conn} do
      seed_battleground(99)
      {:ok, view, _html} = live(conn, ~p"/admin/matching")

      assert has_element?(view, "#matches", "Halls of the Bloodsworn")
      assert has_element?(view, "#matches .badge-error", "Red")
      assert has_element?(view, "#matches .badge-info", "Blue")
      assert has_element?(view, "[id^=battleground-]", "preparation")
    end

    test "the Slaughterdome is listed as an arena with its respawn pool", %{conn: conn} do
      seed_battleground(46)
      {:ok, view, _html} = live(conn, ~p"/admin/matching")

      assert has_element?(view, "#matches", "Slaughterdome")
      assert has_element?(view, "#matches .badge-error", "Red")
      assert has_element?(view, "[id^=battleground-]", "preparation")
      assert has_element?(view, "[id^=battleground-]", "arena: 4 respawns each")
    end

    test "close match works for a battleground", %{conn: conn} do
      seed_battleground()
      {:ok, view, _html} = live(conn, ~p"/admin/matching")
      [%{id: id}] = Portal.matching_snapshot().matches
      view |> element("#match-#{id} button", "Close match") |> render_click()
      assert Portal.matching_snapshot().matches == []
    end

    test "the live numbers are nil when the zone is not running (the page still renders)" do
      seed_battleground()
      assert [%{live: nil, pvp: %{state: :preparation}}] = Portal.matching_snapshot().matches
    end
  end

  describe "Portal" do
    test "matching_snapshot has the stats and matching_maps flags every map", %{map: map} do
      assert %{stats: %{entries: 0, matches: 0}} = Portal.matching_snapshot()
      assert Enum.all?(Portal.matching_maps(), &(is_boolean(&1.available?) and is_atom(&1.match_type_name)))
      assert Enum.find(Portal.matching_maps(), &(&1.id == map.id)).available?
    end

    test "close and force match report unknown matches and absent players" do
      assert {:error, :not_found} = Portal.matching_close_match(123_456)
      assert {:error, :no_players} = Portal.matching_force_match([999_999], 1)
    end
  end
end
