defmodule BezgelorWorld.LiveEvents.MallLevelStationsTest do
  @moduledoc """
  A real level 15 Warrior (a character row in the database, quest gear and a level 15 shield) plays a
  SuperMall run through each open station in a real zone instance: the entry, the greeting, the
  station, the Main Event, the medal and the pay, and out through the Mall Exit Portal. One run per
  station, each drawn from that station alone (`BezgelorWorld.OpenStation.only/1`).

  The stations are listed once, in `@stations`; a station that opens later (BOGO 4573, Chain Store
  4615) is added there, and `BezgelorWorld.MallRunStations` must know how to play it.

  What it checks at the end of every run: the player was at effective level 50 on entry, after the
  station and in the Main Event (health and level through `BezgelorWorld.LevelScaling.level/1`); the
  run ended with a medal and paid the definition's amount (`MallRunStations.pay/2`, no number of its
  own) once, in the database, also after leaving and after the connection waited; the character's
  real level is the database's and its experience grew only by the run's rewards at that level (below a level 50 reward); and a character that enters a zone
  without the boost afterwards plays at its real level 15.

  Played as a player plays: the walks to every marker, every station's own play
  (`MallRunStations.win/4`: the plushies run through, the gifts carried, the doors and presents broken),
  the Main Event's stages and the way out through the portal. Shortened: the Main Event's units die
  of one 100,000,000 damage hit each, not of the kit's casts (the fight at level 15 is measured by
  `mall_level_fight_test.exs`); the Ferris Wheel's twenty captures are named to the zone, as its own
  station test plays them; the Shop's gift regrowth is run 100 times faster; and the stations'
  four-minute goals are met by playing fast, not waited for.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorDb.WriteBehind
  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.OpenStation
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  # The stations that are open on this branch: Bargain Basement, Ferris Wheel, Shop Till You Drop,
  # Doorbuster. Add BOGO 4573 and the Chain Store 4615 here once they are merged.
  @stations [4609, 4567, 4603, 4537]

  @mall 3094
  @event 679
  @cold_cash 9
  @class 1
  @level 15
  @shield 12_691
  @start_xp 12_345

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @exit_portal 68_926
  @stages [{5060, [72_396], 4}, {5061, [68_469, 68_472], 2}, {5062, [68_468], 1}]

  setup do
    BezgelorWorld.SuperMallOpen.open()
    Stations.check!()

    # The zone's writes and the test's are one database connection, as the mall's other database tests.
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})

    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {_account, character} =
      account_with_character(%{level: @level, total_xp: @start_xp, class: @class})

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, character: character}
  end

  defp gear, do: Kit.gear(@class, @level, :quest) ++ [%{item_id: @shield, slot: 15}]

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp mall(instance_id) do
    start_zone(
      world_id: @mall,
      instance_id: instance_id,
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp enter_as(zone, character, id_position) do
    enter(zone, connection(),
      id: character.id,
      position: id_position,
      character: [level: @level, class: @class, total_xp: @start_xp, equipped: gear()]
    )
  end

  # The zone's own record of the player.
  defp info(zone, guid) do
    {world_id, instance_id} = zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    :sys.get_state(pid).player_info[guid]
  end

  defp effective_level(zone, guid), do: LevelScaling.level(info(zone, guid))

  defp max_health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.max_health
  end

  # What a level 15 Warrior of this gear has outside the mall.
  defp own_max_health do
    PlayerProperties.for_character(%{level: @level, class: @class}, gear(), @level)
    |> PlayerProperties.max_health()
  end

  defp assert_boosted(zone, guid, where) do
    assert effective_level(zone, guid) == 50,
           "#{where}: the level 15 player plays at level #{effective_level(zone, guid)}, not 50"

    assert max_health(zone, guid) > own_max_health(),
           "#{where}: max health #{max_health(zone, guid)} is not above the unboosted #{own_max_health()}"
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp medals(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:finished)
    |> Enum.find(&(&1.id == @event))
    |> Map.fetch!(:medals)
  end

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp cold_cash(id), do: Map.get(Inventory.money(id), @cold_cash, 0)

  defp saved(id) do
    WriteBehind.flush(id)
    Characters.get_character(id)
  end

  # The real level is the database's, and its experience is the start plus what the run's rewards
  # gave at that real level: a reward is worth the real level's base quest experience times a
  # multiplier of a few (1,035 at level 15), nowhere near the 75,000 a reward at level 50 starts at.
  # `previous` is the experience before this check: leaving must not change it.
  defp assert_real_progress(id, where, previous \\ nil) do
    row = saved(id)
    {:ok, %{baseQuestXpPerLevel: at_50}} = BezgelorData.Store.get_xp_per_level(50)

    assert row.level == @level, "#{where}: the database level is #{row.level}, not #{@level}"

    assert row.total_xp >= @start_xp and row.total_xp - @start_xp < at_50,
           "#{where}: the database experience is #{row.total_xp} on #{@start_xp}, a level 50 reward is #{at_50}"

    if previous,
      do:
        assert(
          row.total_xp == previous,
          "#{where}: the experience changed from #{previous} to #{row.total_xp}"
        )

    row.total_xp
  end

  defp play_main_event(zone, player) do
    move(zone, player, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
    assert_boosted(zone, player, "in the Main Event")

    for {stage, creatures, count} <- @stages do
      units = fn -> Enum.flat_map(creatures, &alive(zone, &1)) end

      eventually(fn -> length(units.()) == count end, 8_000) ||
        flunk("stage #{stage}: #{length(units.())} of its #{count} units stand")

      for unit <- units.(), do: damage(zone, unit.entity.guid, player, 100_000_000)
      if stage != 5062, do: await_status(zone, stage, :succeeded)
    end

    eventually(fn -> running(zone) == nil end, 8_000) ||
      flunk("the Main Event did not end the run: #{inspect(running(zone))}")
  end

  # Out through the Mall Exit Portal: the unit is used and the connection is asked to go through it.
  defp leave_by_portal(zone, player) do
    [portal] = creatures_of(zone, @exit_portal, {0.0, 0.0, 0.0}, 100_000.0)
    move(zone, player, portal.entity.position)
    Stations.caught_up(zone, player)
    Instance.activate_unit(zone, player, portal.entity.guid, :cast, 7)
    assert through?(player, zone, portal.entity.guid, 10), "the portal let nobody out"
    assert {:ok, _entity} = Instance.leave(zone, player)
  end

  defp through?(_player, _zone, _portal, 0), do: false

  defp through?(player, zone, portal, left) do
    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, player, cast_id, 3)
        Instance.client_side_interaction(zone, player, cast_id, 1)
        through?(player, zone, portal, left - 1)

      {:connection_message, {:use_portal, ^portal}} ->
        true
    after
      3_000 -> false
    end
  end

  for {station, n} <- Enum.with_index(@stations, 1) do
    @station station
    @n n
    test "a level 15 plays station #{station} and the Main Event boosted, is paid once and keeps its real level",
         %{character: character} do
      original = OpenStation.only([@station])
      on_exit(fn -> OpenStation.restore(original) end)

      definition = Stations.definition()
      id = character.id
      assert cold_cash(id) == 0
      assert_real_progress(id, "before the run")

      zone = mall(4_900 + @n)
      player = enter_as(zone, character, wl(@entry))
      assert_boosted(zone, player, "on entry")

      # The greeting, then the one station the run drew.
      await_status(zone, @greeter, :active)
      move(zone, player, wl(@greeter_marker))
      await_status(zone, @greeter, :succeeded)

      assert Stations.drawn_in_zone(zone) == [@station],
             "the run drew #{inspect(Stations.drawn_in_zone(zone))}, not station #{@station}"

      Stations.win(zone, @station, player)
      assert_boosted(zone, player, "after station #{@station}")
      await_status(zone, @showroom_gather, :active)

      assert cold_cash(id) == 0, "the run paid before its Main Event"
      play_main_event(zone, player)

      # The medal the run ended with, and the pay: once, in the database.
      assert %{^id => medal} = medals(zone)
      assert is_integer(medal) and medal >= 1, "the run ended without a medal (#{inspect(medal)})"

      # What the definition pays for the medal the run ended with.
      pay = Stations.pay(definition, Map.fetch!(%{1 => :bronze, 2 => :silver, 3 => :gold}, medal))

      assert eventually(fn -> cold_cash(id) == pay end, 5_000) ||
               flunk("the run paid #{cold_cash(id)} ColdCash, not the definition's #{pay}")

      xp = assert_real_progress(id, "after the run")
      assert effective_level(zone, player) == 50, "the boost ended with the run"

      leave_by_portal(zone, player)
      Process.sleep(500)
      assert cold_cash(id) == pay, "leaving changed ColdCash to #{cold_cash(id)}, not #{pay}"
      assert_real_progress(id, "after leaving", xp)

      # Back in a world without the boost, the character plays at its real level.
      outside = start_zone(instance_id: 1)
      back = enter_as(outside, character, {0.0, 0.0, 0.0})

      assert effective_level(outside, back) == @level,
             "outside the mall the character plays at level #{effective_level(outside, back)}, not #{@level}"

      assert max_health(outside, back) == own_max_health()
      assert cold_cash(id) == pay
      assert script_errors(zone) == []
    end
  end
end
