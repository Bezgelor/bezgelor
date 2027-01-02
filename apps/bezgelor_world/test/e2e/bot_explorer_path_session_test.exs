defmodule BezgelorWorld.E2E.BotExplorerPathSessionTest do
  @moduledoc """
  The day-one bot plays Explorer path missions of the types the path interleave used to give up as
  "unsupported" (`Bot.path_mission/2`): a real Explorer character is created through the listener and
  the bot walks, activates and digs in a real world, then the stored mission progress is read.

    * Vista (15) and Area (3): walk to the nodes of the mission's PathExplorerArea (missions 703, 846).
    * Cartography (16): walk the mission's zone map until it is revealed (1674); a map with no hex groups
      (Halon Ring) is reported as a server gap (2414).
    * Power map (18): reported as a bot gap (1097).
    * Scavenger hunt (13): start it, activate / kill / dig for its clues (816, 843); a hunt with a clue that
      names no creature (796) or only objects (879) is reported as a server gap.
    * Activate checklist (17): 3205 wants six units of a creature with four spawns; reported with that reason.
    * Door (12): use an entrance or an activate target, or kill a kill target (788, 794, 793); a door row that
      names no creature is reported as a server gap (704).
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.Bot

  @moduletag :database
  @moduletag timeout: 600_000

  # Exile Human Warrior, veteran start; path 3 is the Explorer.
  @class 1
  @faction 167
  @race 1
  @explorer 3

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bot_explorer_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bot_explorer_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bot_explorer_listener)}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: 900_000)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    saved_gm = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    # Travel reloads the character from the database. Save the level there too,
    # or the Explorer enters the next world at level 3.
    saved_store = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      restore(:bezgelor_world, :quest_store, saved_store)
      restore(:bezgelor_realm, :realm_id, saved_realm)
      restore(:bezgelor_world, :gm_commands_for_all, saved_gm)
    end)

    :ok
  end

  defp restore(app, key, {:ok, v}), do: Application.put_env(app, key, v)
  defp restore(app, key, :error), do: Application.delete_env(app, key)

  defp entered_bot(port, saved) do
    email = "explorer#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))

    config = %{
      port: port,
      account: account,
      email: email,
      session_key: key,
      creation_id: creation_id(),
      class: @class,
      class_name: "warrior",
      race: @race,
      race_name: "human",
      faction: @faction,
      faction_name: "Exile",
      start: 3,
      path: @explorer,
      mode: :fast,
      target_level: 15,
      time_budget_s: 900,
      worlds: [],
      oracle: false,
      name: "Ex" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
    }

    s = Bot.sweep_new(config) |> Bot.sweep_connect()

    # Mission progress the character already has (a walk resumed), saved before it enters the world.
    for {mission, flags} <- saved do
      :ok =
        BezgelorWorld.Path.Store.impl().save_mission(s.character_id, %{
          mission_id: mission,
          completed: false,
          objective_flags: flags,
          state_flags: 1
        })
    end

    Bot.sweep_enter(s)
  end

  defp creation_id do
    BezgelorData.Store.list(:character_creations)
    |> Enum.find_value(fn r ->
      g = &(Map.get(r, &1) || Map.get(r, String.to_atom(to_string(&1))))

      if g.(:classId) == @class and g.(:factionId) == @faction and g.(:raceId) == @race and
           g.(:characterCreationStartEnum) == 3 and g.(:sex) == 0 and g.(:enabled) != false,
         do: Map.get(r, :id) || Map.get(r, :ID)
    end)
  end

  # The bot, at a place of a world a little way from `at`, the way a run arrives before its mission.
  defp bot_at(port, world, {x, y, z}, saved \\ []) do
    s = entered_bot(port, saved)
    {s, _} = Bot.sweep_pump(s, 500)
    # High level: a level 3 character dies on the way between the nodes of an area.
    s = Bot.sweep_chat(s, "character level 50")
    {s, _} = Bot.sweep_pump(s, 1_500)
    assert Bot.sweep_level(s) >= 20
    s = Bot.sweep_teleport(s, world, {x, y, z})
    {s, _} = Bot.sweep_pump(s, 1_500)
    assert Bot.sweep_level(s) >= 20
    s
  end

  defp node_position(id, index) do
    {^index, node} = Enum.at(BezgelorWorld.Path.Explorer.nodes(BezgelorData.Paths.mission(id)), index)
    node.position
  end

  # The bot, 80 m from the first node of mission `id` (in world 51), so the walk is part of the test.
  defp bot_near_node(port, id, saved \\ [], index \\ 0) do
    {x, y, z} = node_position(id, index)
    bot_at(port, 51, {x, y, z - 80.0}, saved)
  end

  test "Vista: the bot walks to the vista and the mission completes", ctx do
    # Mission 703 (Galeras, episode 49): one node.
    s = bot_near_node(ctx.port, 703)
    refute Bot.sweep_path_completed?(s, 703)

    s = Bot.sweep_path_mission(s, 703)

    assert Bot.sweep_path_completed?(s, 703), Enum.join(Enum.take(s.report.notes, -25), "\n")
    assert Bot.sweep_path_flags(s, 703) == 1
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Area: the bot visits the nodes still to reach and the mission completes", ctx do
    # Mission 846 (Galeras, episode 49): sixteen nodes across hostile ground, which a character that has
    # just arrived does not cross alive (the first try died twice with five reached). The character
    # already has the first thirteen; the walk resumes at the fourteenth.
    s = bot_near_node(ctx.port, 846, [{846, 0x1FFF}], 13)
    refute Bot.sweep_path_completed?(s, 846)
    assert Bot.sweep_path_flags(s, 846) == 0x1FFF

    s = Bot.sweep_path_mission(s, 846, 600)

    assert Bot.sweep_path_completed?(s, 846),
           "flags #{Bot.sweep_path_flags(s, 846)} " <> Enum.join(Enum.take(s.report.notes, -25), "\n")

    assert Bot.sweep_path_flags(s, 846) == 0xFFFF
    Bot.sweep_close(s)
  end

  # The bot, 80 m from the nearest spawn of `creature` in world 51.
  defp bot_near_creature(port, creature, saved \\ []) do
    {x, y, z} = hd(Map.fetch!(BezgelorWorld.DayOne.Knowledge.spawns(51), creature)).position
    bot_at(port, 51, {x, y, z - 80.0}, saved)
  end

  test "Door: the bot activates the surface entrance and the mission completes", ctx do
    # Mission 788 (door 12, Galeras): the entrance creature 21134 only.
    s = bot_near_creature(ctx.port, 21134)
    refute Bot.sweep_path_completed?(s, 788)

    s = Bot.sweep_path_mission(s, 788)

    assert Bot.sweep_path_completed?(s, 788), Enum.join(Enum.take(s.report.notes, -25), "\n")
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Door: the bot activates a creature of the activate group", ctx do
    # Mission 794 (door 15, episode 120): activate group 5110 (21199, 21165, 21912).
    s = bot_near_creature(ctx.port, 21199)
    refute Bot.sweep_path_completed?(s, 794)

    s = Bot.sweep_path_mission(s, 794)

    assert Bot.sweep_path_completed?(s, 794), Enum.join(Enum.take(s.report.notes, -25), "\n")
    Bot.sweep_close(s)
  end

  test "Door: the bot kills a creature of the kill group", ctx do
    # Mission 793 (door 14, episode 120): kill group 5101 (39995, 39889).
    s = bot_near_creature(ctx.port, 39995)
    refute Bot.sweep_path_completed?(s, 793)

    s = Bot.sweep_path_mission(s, 793)

    assert Bot.sweep_path_completed?(s, 793), Enum.join(Enum.take(s.report.notes, -25), "\n")
    Bot.sweep_close(s)
  end

  test "Door: a door row that names no creature is reported as a server gap", ctx do
    # Mission 704 (door 4, Galeras): no target group, and its entrance is a place (creature 0).
    s = bot_near_node(ctx.port, 703)
    s = Bot.sweep_path_mission(s, 704)

    refute Bot.sweep_path_completed?(s, 704)
    assert %{result: :unsupported} = s.report.paths.missions[704]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "server gap"
    assert detail =~ "door"
    Bot.sweep_close(s)
  end

  # A hunt is played from its start creature: the bot 80 m from it. `solved`: the bits of the clues it already
  # has. A character that has just arrived, in level 3 gear, loses the fights of the kill clues (it died on every
  # try), so it has those; `zone/path_explorer_hunt_test.exs` plays every clue of every hunt.
  defp bot_near_start(port, hunt_mission, solved \\ 0) do
    row = BezgelorData.Paths.mission(hunt_mission)
    start = BezgelorWorld.Path.Explorer.hunt(row).creature2IdStart
    bot_near_creature(port, start, if(solved == 0, do: [], else: [{hunt_mission, solved}]))
  end

  test "Hunt: the bot starts the hunt and digs at the last clue", ctx do
    # Mission 816 (Galeras): start creature 21529; two CreatureDrop clues, then a Dig clue.
    s = bot_near_start(ctx.port, 816, 0b011)
    refute Bot.sweep_path_completed?(s, 816)

    s = Bot.sweep_path_mission(s, 816, 600)

    assert Bot.sweep_path_completed?(s, 816),
           "flags #{Bot.sweep_path_flags(s, 816)} " <> Enum.join(Enum.take(s.report.notes, -25), "\n")

    assert Bot.sweep_path_flags(s, 816) == 0b111
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Hunt: two dig clues", ctx do
    # Mission 843 (Galeras): dig, dig, kill.
    s = bot_near_start(ctx.port, 843, 0b100)
    s = Bot.sweep_path_mission(s, 843, 600)

    assert Bot.sweep_path_completed?(s, 843),
           "flags #{Bot.sweep_path_flags(s, 843)} " <> Enum.join(Enum.take(s.report.notes, -25), "\n")

    Bot.sweep_close(s)
  end

  test "Hunt: two dig clues and an object to use", ctx do
    # Mission 3165 (Thayd): dig, dig, then an Ancient Thayd Artifact (53158, entity type 10), an ActivateCreature clue.
    s = bot_near_start(ctx.port, 3165)
    s = Bot.sweep_path_mission(s, 3165, 600)

    assert Bot.sweep_path_completed?(s, 3165),
           "flags #{Bot.sweep_path_flags(s, 3165)} " <>
             Enum.join(Enum.take(s.report.notes, -25), "\n")

    assert Bot.sweep_path_flags(s, 3165) == 0b111
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Hunt: a clue whose row leaves its unit out is solved at the unit made for it", ctx do
    # Mission 815 (Galeras): clue 2 is an ActivateCreature clue with creature 0 and target group 0: Secured Crate 21530.
    s = bot_near_start(ctx.port, 815, 0b011)
    s = Bot.sweep_path_mission(s, 815, 600)

    assert Bot.sweep_path_completed?(s, 815),
           "flags #{Bot.sweep_path_flags(s, 815)} " <> Enum.join(Enum.take(s.report.notes, -25), "\n")

    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Hunt: a clue that names no creature is reported as a server gap", ctx do
    # Mission 796 (Whitevale): clue 0 is an ActivateCreature clue with creature 0 and target group 0, and no unit for it.
    s = bot_near_start(ctx.port, 796)
    s = Bot.sweep_path_mission(s, 796)

    refute Bot.sweep_path_completed?(s, 796)
    assert %{result: :unsupported} = s.report.paths.missions[796]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "server gap"
    assert detail =~ "clue 0"
    Bot.sweep_close(s)
  end

  # The walk of 39 groups took 540 s of its 600 s slice on the first run: room past the module's timeout.
  @tag timeout: 900_000
  test "Cartography: the bot walks the zone map and the mission completes", ctx do
    # Mission 1674 (world 990, Exile): the zone map is MapZone 27, 39 hex groups. The bot starts near the
    # spot of the first one.
    row = BezgelorData.Paths.mission(1674)
    world = BezgelorData.Paths.episode(row.pathEpisodeId).worldId
    spots = BezgelorWorld.DayOne.ExplorerPlan.spots(world)

    {:ok, %{map: 27, visits: [first | _]}} =
      BezgelorWorld.DayOne.ExplorerPlan.cartography_plan(row, MapSet.new(), spots)

    {x, y, z} = first.position

    s = bot_at(ctx.port, world, {x, y, z - 60.0})
    refute Bot.sweep_path_completed?(s, 1674)

    s = Bot.sweep_path_mission(s, 1674, 600)

    assert Bot.sweep_path_completed?(s, 1674), Enum.join(Enum.take(s.report.notes, -25), "\n")
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Cartography: a zone map with no hex groups is reported as a server gap", ctx do
    # Mission 2414 (Halon Ring): its map, MapZone 48, has no hex groups.
    s = bot_near_node(ctx.port, 703)
    s = Bot.sweep_path_mission(s, 2414)

    refute Bot.sweep_path_completed?(s, 2414)
    assert %{result: :unsupported} = s.report.paths.missions[2414]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "server gap"
    assert detail =~ "MapZone 48"
    Bot.sweep_close(s)
  end

  test "Power map: reported as a bot gap", ctx do
    # Mission 1097 (episode 120): collect 5 clouds; the bot does not follow the traveler that leaves them.
    s = bot_near_node(ctx.port, 703)
    s = Bot.sweep_path_mission(s, 1097)

    refute Bot.sweep_path_completed?(s, 1097)
    assert %{result: :unsupported} = s.report.paths.missions[1097]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "power map"
    assert detail =~ "bot gap"
    Bot.sweep_close(s)
  end

  test "Activate checklist: every unit the mission counts is standing, so one slice finishes it", ctx do
    # Mission 3205 (Galeras, episode 49): creature 53771, six units wanted. The designed spawns stand six of them
    # since 000297e27 (several on one location), where four stood before and the mission could not be finished.
    s = bot_near_creature(ctx.port, 53771)
    s = Bot.sweep_path_mission(s, 3205, 120)

    assert Bot.sweep_path_completed?(s, 3205)
    assert s.report.blockers == []
    Bot.sweep_close(s)
  end
end
