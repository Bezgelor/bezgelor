defmodule BezgelorWorld.E2E.BotScientistPathSessionTest do
  @moduledoc """
  The day-one bot plays Scientist path missions of the types the path interleave used to give up as
  "unsupported" (`Bot.path_mission/2`): a real Scientist character is created through the listener and
  the bot summons the scanbot, targets units and waits, then the stored mission progress is read.

    * Scan (2): mission 710, Galeras (episode 50), five scans of Galeras Sprouts.
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.Bot
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 600_000

  # Exile Human Warrior, veteran start; path 1 is the Settler.
  @class 1
  @faction 167
  @race 1
  @scientist 2

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_bot_scientist_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_bot_scientist_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_bot_scientist_listener)}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: 900_000)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    saved_gm = Application.fetch_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    # Travel reloads the character from the database, including the level set before leaving.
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
    email = "scientist#{System.unique_integer([:positive])}@test.com"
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
      path: @scientist,
      mode: :fast,
      target_level: 15,
      time_budget_s: 900,
      worlds: [],
      oracle: false,
      name: "Sc" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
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
  defp bot_at(port, world, {x, y, z}, level \\ 20) do
    s = entered_bot(port)
    {s, _} = Bot.sweep_pump(s, 500)
    # A run reaches these zones at their level; a level 3 character dies to the first creature.
    s = Bot.sweep_chat(s, "character level #{level}")
    {s, _} = Bot.sweep_pump(s, 1_500)
    s = Bot.sweep_teleport(s, world, {x, y, z})
    {s, _} = Bot.sweep_pump(s, 1_500)
    assert {:ok, %{level: ^level}} = Instance.get_entity({s.world, s.instance}, s.guid)
    s
  end

  test "Scan: the bot scans five Galeras Sprouts with the scanbot and the mission completes", ctx do
    # Mission 710 (Exile, Galeras): target creature 21064 (Galeras Sprout, derived by the server from the
    # mission title), 39 units in the zone; eight stand within 30 m of {5285.8, -899.2, -2111.7} with no
    # hostile creature within 70 m. The bot starts 40 m from them.
    s = bot_at(ctx.port, 51, {5285.8, -899.2, -2071.7})
    refute Bot.sweep_path_completed?(s, 710)

    s = Bot.sweep_path_mission(s, 710)

    assert Bot.sweep_path_completed?(s, 710), Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bot.sweep_path_flags(s, 710) == 100
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Scan checklist: the bot scans four Eldan Buttons and the mission completes", ctx do
    # Mission 709 (Exile, Galeras): four checklist bits, one per scanned unit. Eldan Buttons
    # (19627-19630) stand within 10 m of {4463.1, -680.1, -2854.0}, no hostile creature within 70 m.
    s = bot_at(ctx.port, 51, {4463.1, -680.1, -2814.0})
    refute Bot.sweep_path_completed?(s, 709)

    s = Bot.sweep_path_mission(s, 709)

    assert Bot.sweep_path_completed?(s, 709), Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Bitwise.band(Bot.sweep_path_flags(s, 709), 15) == 15
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Scan checklist: more scans than the world has units is reported as a server gap", ctx do
    # Mission 1693 (Ellevar): the bot plans five scans, and the world has four units (the server ends it after four).
    s = bot_at(ctx.port, 22, {-2648.9, -860.0, -3143.0})
    s = Bot.sweep_path_mission(s, 1693)

    refute Bot.sweep_path_completed?(s, 1693)
    assert %{result: :unsupported} = s.report.paths.missions[1693]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "5 scan(s)"
    assert detail =~ "4 live unit(s)"
    Bot.sweep_close(s)
  end

  test "Datacube: the bot presses the datacube creatures near it and the count rises", ctx do
    # Mission 2167 (Exile, Galeras): twenty cubes over about 2.5 km, more than a slice covers. Cube 33's
    # creature (19672) stands at {4414, -679, -2832}; the bot starts 30 m away and has one minute.
    s = bot_at(ctx.port, 51, {4414.0, -679.0, -2802.0})
    assert Bot.sweep_path_flags(s, 2167) == 0

    s = Bot.sweep_path_mission(s, 2167, 60)

    assert Bot.sweep_path_flags(s, 2167) >= 1, Enum.join(Enum.take(s.report.notes, -15), "\n")
    assert Enum.any?(s.report.notes, &(&1 =~ "datacube 33 (creature 19672): found"))
    assert s.report.counters.path_missions_unsupported == 0
    Bot.sweep_close(s)
  end

  test "Datacube: a mission with no holders in the bot's world is reported as unsupported", ctx do
    # Whitevale's 23 Exile cubes have holders in world 51. Try the same mission in Ellevar,
    # where none of those creatures stands. This checks the bot's report without changing spawns.
    s = bot_at(ctx.port, 22, {-2648.9, -860.0, -3143.0})
    assert s.world == 22
    s = Bot.sweep_path_mission(s, 3103)

    refute Bot.sweep_path_completed?(s, 3103)
    assert %{result: :unsupported} = s.report.paths.missions[3103]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "23 datacube(s) are needed but only 0 have a creature"
    Bot.sweep_close(s)
  end

  test "Experimentation: reported as a server gap, not played", ctx do
    # Mission 3107 (Exile, Galeras): the server completes an experiment on the first attempt whatever
    # the choices are, so the bot names that and does not press the microscope.
    s = bot_at(ctx.port, 51, {5285.8, -899.2, -2071.7})
    s = Bot.sweep_path_mission(s, 3107)

    refute Bot.sweep_path_completed?(s, 3107)
    assert %{result: :unsupported} = s.report.paths.missions[3107]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "experimentation is not modelled"
    assert detail =~ "58274"
    Bot.sweep_close(s)
  end

  test "Scan: a mission with no derived target creature is reported as a server gap", ctx do
    # Mission 184: no creature is derived as its target, and Jabbithole recorded none.
    s = bot_at(ctx.port, 51, {5285.8, -899.2, -2071.7})
    s = Bot.sweep_path_mission(s, 184)

    refute Bot.sweep_path_completed?(s, 184)
    assert %{result: :unsupported} = s.report.paths.missions[184]
    assert [%{kind: :path_mission_unsupported, detail: detail}] = s.report.blockers
    assert detail =~ "server gap"
    assert detail =~ "no creature is derived"
    Bot.sweep_close(s)
  end
end
