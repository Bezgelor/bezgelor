defmodule BezgelorWorld.Pvp.SlaughterdomeZoneTest do
  @moduledoc """
  The Slaughterdome's map script and the arena rules in a real zone instance
  (ScriptCase): two players on opposite teams, the match's states as the group
  finder sends them, the forcefield doors, the public events 205 and 209, the
  respawn pool (automatic respawn, Wake Here, an empty pool, elimination), the
  time limit and the end. Every packet the client would get is checked by the
  client oracle.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateFloat
  alias BezgelorWorld.DoorWire
  alias BezgelorWorld.Scripts.TheSlaughterdome

  defmodule Helper do
    @moduledoc "A test-only map script: do things to players by signal."
    use BezgelorWorld.Script, map: 1

    @impl true
    def on_signal(:hurt, {who, amount, source}, _ctx), do: [{:hurt, who, amount, source}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @red_cid 1
  @blue_cid 2
  @door_red 35_296
  @door_blue 35_296
  @red_door {-1.0238295, -903.2668, -49.4867}
  @blue_door {-1.2555943, -903.2668, 47.603226}
  @middle {0.0, -914.0, 0.0}

  setup do
    Application.put_env(:bezgelor_world, :pvp_respawn_ms, 400)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :pvp_respawn_ms) end)

    zone = start_zone(scripts: [{:map, :all, TheSlaughterdome, nil}, {:map, :all, Helper, nil}])

    red = enter(zone, connection(), id: @red_cid, position: @middle, health: 1000, character: [faction_id: 166])
    blue = enter(zone, connection(), id: @blue_cid, position: @middle, health: 1000, character: [faction_id: 167])
    %{zone: zone, red: red, blue: blue}
  end

  # The group finder's setup message for a 2v2 game (map 46) with `pool` respawns for each team.
  defp setup_message(overrides \\ %{}) do
    Map.merge(
      %{
        match_id: 61,
        map_id: 46,
        world_id: 1535,
        teams: %{@red_cid => 0, @blue_cid => 1},
        names: %{@red_cid => "Red", @blue_cid => "Blue"},
        state: :initialized,
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 500,
        rules: :pool,
        pool: 3,
        respawn_ms: 400,
        team_size: 2
      },
      overrides
    )
  end

  defp begin_match(zone, overrides \\ %{}) do
    Instance.pvp(zone, {:setup, setup_message(overrides)})
    Instance.pvp(zone, {:state, :preparation})
    Instance.pvp(zone, {:state, :in_progress})
    eventually(fn -> Instance.pvp_info(zone).state == :in_progress end, 3_000) || flunk("not in progress")
  end

  defp hurt(zone, who, amount, source), do: trigger(zone, "Helper", :on_signal, [:hurt, {who, amount, source}])
  defp pool(zone), do: Instance.pvp_info(zone).pool
  defp deaths(zone, cid), do: Instance.pvp_info(zone).stats[cid].deaths

  defp kill(zone, victim, killer) do
    hurt(zone, victim, 5_000, killer)
    eventually(fn -> match?({:ok, %{health: 0}}, Instance.get_entity(zone, victim)) end, 3_000) || flunk("not dead")
  end

  defp alive?(zone, guid), do: match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, guid))

  defp objective(zone, event, id), do: public_events(zone)[event].objective_states |> Enum.find(&(&1.id == id))

  # The pool packets (two u32: Team 1, Team 2) in a list of packets.
  defp pools(packets), do: for({:server_matching_match_pvp_pool_updated, <<a::little-32, b::little-32>>} <- packets, do: {a, b})

  describe "the arena" do
    test "the forcefield doors stand closed at the places of the instance data and open when the fight begins", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> creatures_of(zone, @door_red, @red_door, 5.0) != [] end, 3_000)
      assert creatures_of(zone, @door_blue, @blue_door, 5.0) != []

      Instance.pvp(zone, {:state, :preparation})
      refute Enum.any?(actions(zone), &match?({_, {:door, _, :open}}, &1))
      Instance.pvp(zone, {:state, :in_progress})
      assert_action(zone, {:door, {:spawned, :doors}, :open})
    end

    test "the members start in the teams the finder gave and may not hurt each other until the fight", %{zone: zone, red: red, blue: blue} do
      Instance.pvp(zone, {:setup, setup_message()})
      Instance.pvp(zone, {:state, :preparation})
      info = Instance.pvp_info(zone)
      assert info.rules == :pool and info.pool == %{0 => 3, 1 => 3}
      assert Enum.sort(for m <- info.members, do: {m.character_id, m.team}) == [{@red_cid, 0}, {@blue_cid, 1}]

      # (hostility itself, and its absence in the preparation, is tested with the spell pipeline in
      # test/pvp/rules_test.exs; here only the flag the pipeline reads)
      refute Instance.pvp_info(zone).truce
      assert Instance.pvp_info(zone).state == :preparation
      _ = {red, blue}
    end

    test "the client gets each team's respawns on entering and when the group finder asks", %{zone: zone} do
      _ = collect_packets(100)
      Instance.pvp(zone, {:setup, setup_message()})
      packets = collect_packets(500)
      assert {3, 3} in pools(packets)

      Instance.pvp(zone, {:send_pool, @red_cid})
      assert {3, 3} in pools(collect_packets(300))
    end
  end

  describe "the forcefields on the client's own map" do
    # The client keeps its map's two forcefield props shut until a door unit bound to each says open.
    @fields [
      {35_296, 2_848_153, {-1.0238295, -903.2668, -49.4867}},
      {35_296, 2_848_156, {-1.2555943, -903.2668, 47.603226}}
    ]

    defp fields(zone),
      do:
        for({creature, prop, at} <- @fields, do: {prop, DoorWire.door(zone, creature, prop, at)})

    test "are shut until the fight and open in it, for who is there and for who comes later; the next match finds them shut",
         %{zone: zone, red: red} do
      Instance.player_moved(zone, red, @middle, {0.0, 0.0, 0.0})
      Instance.pvp(zone, {:setup, setup_message()})
      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> Instance.pvp_info(zone).state == :preparation end, 3_000)

      for {prop, door} <- fields(zone) do
        assert DoorWire.await_shown(zone, red, @middle, door.entity.guid, prop) == :shut
        assert DoorWire.state(door) == :shut, "the field #{prop} is open before the fight"
      end

      Instance.pvp(zone, {:state, :in_progress})

      for {_prop, door} <- fields(zone),
          do: assert(DoorWire.await_opened(door.entity.guid) == :ok)

      _ = collect_packets(200)

      late =
        enter(zone, connection(),
          id: 3,
          position: @middle,
          health: 1000,
          character: [faction_id: 166]
        )

      Instance.player_moved(zone, late, @middle, {0.0, 0.0, 0.0})

      for {prop, door} <- fields(zone),
          do: assert(DoorWire.await_shown(zone, late, @middle, door.entity.guid, prop) == :open)

      # (a match gets an instance of its own: `Matching.Manager`)
      next = start_zone(scripts: [{:map, :all, TheSlaughterdome, nil}])

      for {prop, door} <- fields(next),
          do:
            assert(DoorWire.state(door) == :shut, "the field #{prop} is open for the next match")
    end
  end

  describe "the public events" do
    test "205 and the sub event of the game size start with the match; the fight objective follows the preparation", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      assert eventually(fn -> public_events(zone)[205] && public_events(zone)[209] end, 3_000)
      assert public_events(zone)[205].members == 2

      # "Defeat the Enemy Team" for the Red (739) and Blue (740) teams
      assert %{status: :active} = objective(zone, 205, 739)
      assert %{status: :active} = objective(zone, 205, 740)

      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> match?(%{status: :active}, objective(zone, 209, 766)) end, 3_000)
      assert %{status: :inactive} = objective(zone, 209, 767)

      Instance.pvp(zone, {:state, :in_progress})
      assert eventually(fn -> match?(%{status: :active}, objective(zone, 209, 767)) end, 3_000)
      assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, 209, 766)) end, 3_000)
    end

    test "a 3v3 game uses event 210", %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message(%{map_id: 47, team_size: 3, pool: 6})})
      assert eventually(fn -> public_events(zone)[210] end, 3_000)
      refute public_events(zone)[209]
    end

    test "the end completes both events, with the winner's objective done", %{zone: zone} do
      begin_match(zone)
      Instance.pvp(zone, {:finish, 1, :completed})

      assert eventually(fn -> public_events(zone)[205].status == :success and public_events(zone)[209].status == :success end, 3_000)
      assert match?(%{status: :succeeded}, objective(zone, 205, 740))
      assert :server_public_event_end in Enum.map(collect_packets(500), &elem(&1, 0))
      assert_action(zone, {:public_event, :complete, 205, :success})
    end

    test "an end that pays nobody completes neither event and does no objective; the doors open and the scoreboard is shown",
         %{zone: zone} do
      Instance.pvp(zone, {:setup, setup_message()})
      Instance.pvp(zone, {:state, :preparation})
      assert eventually(fn -> Instance.pvp_info(zone).state == :preparation end, 3_000)
      _ = collect_packets(200)
      Instance.pvp(zone, {:finish, 1, :forfeit, :unpaid})

      ended? = fn id -> public_events(zone)[id].status == :failure end
      assert eventually(fn -> ended?.(205) and ended?.(209) end, 3_000)
      refute objective(zone, 205, 739).status == :succeeded
      refute objective(zone, 205, 740).status == :succeeded
      assert_action(zone, {:door, {:spawned, :doors}, :open})
      assert :server_public_event_end in Enum.map(collect_packets(500), &elem(&1, 0))
    end
  end

  describe "the respawn pool" do
    test "a dead player is brought back at its team's start after the delay, taking one respawn; the client is told", %{zone: zone, red: red, blue: blue} do
      begin_match(zone)
      _ = collect_packets(200)

      # Passive recovery cannot account for this arena respawn's Focus update.
      :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
        state
        |> update_in([:player_info, red, :properties], &Map.merge(&1, %{5 => 800.0, 107 => 0.0, 108 => 0.0}))
        |> put_in([:player_info, red, :vitals, 15], 100.0)
      end)

      kill(zone, red, blue)
      assert deaths(zone, @red_cid) == 1
      assert pool(zone) == %{0 => 3, 1 => 3}, "the respawn is taken when the player comes back"

      assert eventually(fn -> alive?(zone, red) end, 3_000), "no respawn"
      assert {:ok, %{health: h, max_health: h}} = Instance.get_entity(zone, red)
      assert Instance.spell_state(zone, red).vitals[15] == 800.0
      assert pool(zone) == %{0 => 2, 1 => 3}

      full_focus = ClientOracle.encode(ServerEntityStatUpdateFloat, %ServerEntityStatUpdateFloat{unit_id: red, stat: 1, value: 800.0})
      packets = collect_packets(500)
      assert {2, 3} in pools(packets)
      assert {:server_entity_stat_update_float, full_focus} in packets

      # at the Red start (the south end), by the connection's teleport within the instance
      assert_receive {:teleport_to, %{position: {_, _, z}, source: :pvp}}, 2_000
      assert z < -40.0
    end

    test "Wake Here brings the player back at once", %{zone: zone, red: red, blue: blue} do
      Application.put_env(:bezgelor_world, :pvp_respawn_ms, 30_000)
      begin_match(zone, %{respawn_ms: 30_000})
      kill(zone, blue, red)
      refute alive?(zone, blue)
      Instance.resurrect(zone, blue, 1)
      assert eventually(fn -> alive?(zone, blue) end, 2_000), "Wake Here did nothing"
      assert pool(zone) == %{0 => 3, 1 => 2}
      # at full health
      assert {:ok, %{health: h, max_health: h}} = Instance.get_entity(zone, blue)
      assert h > 0
    end

    test "a team with no respawns left stays dead; the other team wins when the last of it is down", %{zone: zone, red: red, blue: blue} do
      begin_match(zone, %{pool: 1})
      kill(zone, red, blue)
      assert eventually(fn -> alive?(zone, red) end, 3_000)
      assert pool(zone) == %{0 => 0, 1 => 1}
      refute Instance.pvp_info(zone).ending

      kill(zone, red, blue)
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :completed} end, 3_000), "Blue did not win"
      assert pool(zone) == %{0 => 0, 1 => 1}
      Process.sleep(600)
      refute alive?(zone, red), "no respawn from an empty pool"

      # the finder confirms: the dead are brought back for the rest of the close timer
      Instance.pvp(zone, {:finish, 1, :completed})
      assert eventually(fn -> alive?(zone, red) end, 3_000)
    end

    test "Wake Here with no respawns left does nothing", %{zone: zone, red: red, blue: blue} do
      begin_match(zone, %{pool: 0, teams: %{@red_cid => 0, @blue_cid => 1}})
      # (with an empty pool at the start, the first death ends the match for the dying team)
      kill(zone, red, blue)
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :completed} end, 3_000)
      Instance.resurrect(zone, red, 1)
      Process.sleep(300)
      refute alive?(zone, red)
    end

    test "a team is not out while a member lives, even with an empty pool", %{zone: zone} do
      # Red has two members; the second stands in the zone as well
      red2 = enter(zone, connection(), id: 3, position: @middle, health: 1000, character: [faction_id: 166])
      begin_match(zone, %{pool: 0, teams: %{@red_cid => 0, 3 => 0, @blue_cid => 1}, names: %{@red_cid => "R1", 3 => "R2", @blue_cid => "B"}})
      kill(zone, BezgelorCore.EntityId.player(@red_cid), BezgelorCore.EntityId.player(@blue_cid))
      Process.sleep(300)
      refute Instance.pvp_info(zone).ending, "R2 is alive"

      kill(zone, red2, BezgelorCore.EntityId.player(@blue_cid))
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :completed} end, 3_000)
    end

    test "a member who left the match no longer counts", %{zone: zone, red: red, blue: blue} do
      Instance.pvp(zone, {:setup, setup_message(%{pool: 0, teams: %{@red_cid => 0, 3 => 0, @blue_cid => 1}})})
      Instance.pvp(zone, {:state, :preparation})
      Instance.pvp(zone, {:state, :in_progress})
      eventually(fn -> Instance.pvp_info(zone).state == :in_progress end, 3_000)
      kill(zone, red, blue)
      refute Instance.pvp_info(zone).ending, "character 3 is not dead (and not here)"

      Instance.pvp(zone, {:left, 3})
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :completed} end, 3_000)
    end

    test "nor does a member who left before the fight: the other's last death ends the match",
         %{zone: zone, red: red, blue: blue} do
      teams = %{@red_cid => 0, 3 => 0, 4 => 0, @blue_cid => 1}
      Instance.pvp(zone, {:setup, setup_message(%{pool: 0, teams: teams})})
      Instance.pvp(zone, {:left, 3})
      Instance.pvp(zone, {:state, :preparation})
      Instance.pvp(zone, {:left, 4})
      Instance.pvp(zone, {:state, :in_progress})
      assert eventually(fn -> Instance.pvp_info(zone).state == :in_progress end, 3_000)
      refute Instance.pvp_info(zone).ending

      kill(zone, red, blue)
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :completed} end, 3_000)
    end

    test "kills, deaths and the kill notice are kept as in a battleground", %{zone: zone, red: red, blue: blue} do
      begin_match(zone)
      _ = collect_packets(200)
      kill(zone, blue, red)
      assert Instance.pvp_info(zone).stats[@red_cid].kills == 1
      assert deaths(zone, @blue_cid) == 1
      assert :server_matching_pvp_kill_notification in Enum.map(collect_packets(500), &elem(&1, 0))
    end
  end

  describe "the time limit" do
    test "the team with more respawns and players left wins", %{zone: zone, red: red, blue: blue} do
      Application.put_env(:bezgelor_world, :pvp_respawn_ms, 30_000)
      begin_match(zone, %{respawn_ms: 30_000})
      kill(zone, red, blue)
      Instance.pvp(zone, {:time_expired})
      # Red: 3 respawns + 0 alive; Blue: 3 + 1
      assert eventually(fn -> Instance.pvp_info(zone).ending == {1, :time_expired} end, 3_000)
    end

    test "level on both is a draw", %{zone: zone} do
      begin_match(zone)
      Instance.pvp(zone, {:time_expired})
      assert eventually(fn -> Instance.pvp_info(zone).ending == {:draw, :time_expired} end, 3_000)
    end
  end
end
