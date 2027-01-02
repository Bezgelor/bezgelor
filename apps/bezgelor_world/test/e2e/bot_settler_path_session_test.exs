defmodule BezgelorWorld.E2E.BotSettlerPathSessionTest do
  @moduledoc """
  The day-one bot plays Settler path missions of the types the path interleave used to give up as
  "unsupported" (`Bot.path_mission/2`): a real Settler character is created through the listener and
  the bot walks, activates and builds in a real world, then the stored mission progress is read.

    * Cache (Scout 27): mission 2117, Galeras (episode 36), one node.
    * Project (Infrastructure 21): mission 1980, collect and turn in; mission 1871, a row that names no resource.
    * Civil service (Mayor 25): mission 2140, Galeras, one build done and its task set.
    * Hub (Expansion 19): mission 651, Northern Wilds, gather and build until it completes; mission 334,
      Galeras, a hub that costs two items, one build done; mission 3318, Arcterra, a hub with no depot in the
      world, reported as a gap.
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.{Bot, SettlerPlan}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 900_000

  # Exile Human Warrior, veteran start; path 1 is the Settler.
  @class 1
  @faction 167
  @race 1
  @settler 1

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bot_settler_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bot_settler_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bot_settler_listener)}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: 900_000)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    saved_gm = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    # The bot's level is set by a command and read from the database again when it enters the next world, so it has to
    # be saved there. In the tests' memory store it was lost, and the bot stood in Galeras at level 3.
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

  defp entered_bot(port) do
    email = "settler#{System.unique_integer([:positive])}@test.com"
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
      path: @settler,
      mode: :strict,
      target_level: 15,
      time_budget_s: 900,
      worlds: [],
      oracle: false,
      name: "St" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
    }

    Bot.sweep_new(config) |> Bot.sweep_connect() |> Bot.sweep_enter()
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
  defp bot_at(port, world, {x, y, z}, level \\ 15) do
    s = entered_bot(port)
    {s, _} = Bot.sweep_pump(s, 500)

    # Galeras' creatures are level 14 and 15 and stand beside the hubs' resources. A run reaches them at
    # their level; a level 3 character dies to the first two.
    s = Bot.sweep_setup_chat(s, "character level #{level}")
    {s, _} = Bot.sweep_pump(s, 1_500)
    s = Bot.sweep_teleport(s, world, {x, y, z})
    {s, _} = Bot.sweep_pump(s, 1_500)
    assert {:ok, %{level: ^level}} = Instance.get_entity({s.world, s.instance}, s.guid)
    s
  end

  test "Cache: the bot walks to the cache node and the mission completes", ctx do
    # Mission 2117 (CACHE: Tremor Ridge): one node at {3159.6, -987.5, -4201.6} in world 51.
    # The bot stands 80 m away, so the walk is part of the test.
    s = bot_at(ctx.port, 51, {3159.6, -987.5, -4121.6})
    refute Bot.sweep_path_completed?(s, 2117)

    s = Bot.sweep_path_mission(s, 2117)

    assert Bot.sweep_path_completed?(s, 2117)
    assert Bot.sweep_path_flags(s, 2117) == 1
    Bot.sweep_close(s)
  end

  test "Hub: the bot gathers the hub's resource, builds at the depot and the mission completes", ctx do
    # Mission 651 (EXPANSION: Icefury, hub 47) in Northern Wilds: one contribution, the one improvement
    # (group 10) costs 8 of item 14400, which the zone's nodes give. The depot (18716) stands at
    # {4531.9, -724.3, -5336.7}; the bot starts 90 m from it.
    # Northern Wilds' creatures are of the level the bot starts at.
    s = bot_at(ctx.port, 426, {4531.9, -724.3, -5246.7}, 3)
    refute Bot.sweep_path_completed?(s, 651)

    s = Bot.sweep_path_mission(s, 651)

    assert Bot.sweep_path_completed?(s, 651), Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bot.sweep_path_flags(s, 651) == 1
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Project: the bot collects the project's resource and turns it in until the mission completes", ctx do
    # Mission 1980 (PROJECT: Tremor Ridge Marketplace, Galeras): ten units, one resource creature
    # (35819, one stack), the builder (depot 35818) at {3694.7, -1029.0, -4534.3}; the bot starts 60 m away.
    s = bot_at(ctx.port, 51, {3694.7, -1029.0, -4474.3})
    refute Bot.sweep_path_completed?(s, 1980)

    s = Bot.sweep_path_mission(s, 1980)

    assert Bot.sweep_path_completed?(s, 1980), Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bot.sweep_path_flags(s, 1980) == 10
    Bot.sweep_close(s)
  end

  test "Public safety: a mission of group quests is reported as such, not as a bot failure", ctx do
    # Mission 2137 (PUBLIC SAFETY: Tremor Ridge Terror): quest 4985 is "[GROUP 2+]".
    s = bot_at(ctx.port, 51, {4584.2, -827.6, -2567.4})
    s = Bot.sweep_path_mission(s, 2137)

    refute Bot.sweep_path_completed?(s, 2137)
    assert %{result: :unsupported} = s.report.paths.missions[2137]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "group quests"
    Bot.sweep_close(s)
  end

  test "Project: a project whose row names no resource creature completes too, five parts at a time",
       ctx do
    # Mission 1871 (Galeras, Exile 15-22): creature2IdResource00-02 are all 0; the resource is 34421, by its
    # activate condition. The builder (34420) stands at {4969.5, -902.5, -2302.6}.
    s = bot_at(ctx.port, 51, {4969.5, -902.5, -2292.6})
    s = Bot.sweep_path_mission(s, 1871)

    assert Bot.sweep_path_completed?(s, 1871), Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bot.sweep_path_flags(s, 1871) == 15
    Bot.sweep_close(s)
  end

  test "Civil service: the bot gathers for a build, makes it and its task is done", ctx do
    # Mission 2140 (CIVIL SERVICE: Pioneers and Prospectors, Galeras): six tasks at depots of hubs that cost
    # two items, both with nodes since 1.2.1. All six take the bot longer than a test may, so this
    # asks for the first.
    s = bot_at(ctx.port, 51, {4584.2, -827.6, -2567.4})
    assert Bot.sweep_path_flags(s, 2140) == 0

    s = play_until_progress(s, 2140)

    assert Bot.sweep_path_flags(s, 2140) > 0, Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Hub: the bot gathers both items of a hub that costs two, builds and the hub's progress rises",
       ctx do
    # Mission 334 (hub 21, Galeras): every improvement costs items 14404 and 14403, both with nodes since
    # 1.2.1. The hub needs five builds of 20 items each, about 20 minutes for one player, so this asks for
    # the first.
    hub = BezgelorData.Paths.row(:settler_hub, 21)

    {:ok, plan} =
      SettlerPlan.hub_plan(
        hub,
        hub.missionCount,
        fn _ -> true end,
        SettlerPlan.hub_room(hub, nil)
      )

    assert [14_403, 14_404] == plan.costs |> Enum.map(&elem(&1, 0)) |> Enum.sort()

    s = bot_at(ctx.port, 51, {4584.2, -827.6, -2567.4})
    assert Bot.sweep_path_flags(s, 334) == 0

    s = play_until_progress(s, 334)

    notes = Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bot.sweep_path_flags(s, 334) >= plan.contribution, notes
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Hub: a hub with no depot in the world is reported as a server gap", ctx do
    # Mission 3318 (hub 317, Arcterra, Exile): the world has no units, so none of the hub's depots stands.
    # Nothing is gathered or built; the report says why.
    s = bot_at(ctx.port, 3335, {558.7, -839.6, -325.9})
    s = Bot.sweep_path_mission(s, 3318)

    refute Bot.sweep_path_completed?(s, 3318)
    assert s.report.counters.path_missions_unsupported == 1
    assert s.report.counters.path_missions_stuck == 0
    assert %{result: :unsupported} = s.report.paths.missions[3318]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "path mission 3318"
    assert detail =~ "no depot of the hub"
    Bot.sweep_close(s)
  end

  # The mission in slices of two minutes until its first progress, at most 12 minutes: a build keeps what
  # was gathered in an earlier slice.
  defp play_until_progress(s, mission, slices \\ 6)
  defp play_until_progress(s, _mission, 0), do: s

  defp play_until_progress(s, mission, slices) do
    s = Bot.sweep_path_mission(s, mission, 120)
    done? = Bot.sweep_path_flags(s, mission) > 0
    if done?, do: s, else: play_until_progress(s, mission, slices - 1)
  end
end
