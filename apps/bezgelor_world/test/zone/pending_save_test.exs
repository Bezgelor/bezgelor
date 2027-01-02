defmodule BezgelorWorld.Zone.PendingSaveTest do
  @moduledoc """
  A quest hand-in is stored beside the zone (`BezgelorWorld.Zone.PendingSaves`): the zone goes on for everyone while the
  database is slow, and the player who handed it in gets the reward exactly once, whatever happens to the save, the
  connection or the server in between.

  With real commits (`BezgelorWorld.RealCommits`): "stored" means another connection sees it.

    * 3480 "Reporting for Duty" (level 3): 152 experience, 83 copper, nothing else;
    * 5955: two item rewards, copper, experience and reputation;
    * 3295: nothing at all;
    * 3224: can be taken again; 537 experience and 851 copper.
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorDb.{Characters, Inventory, Quests, Repo, WriteBehind}
  alias BezgelorDb.WriteBehind.{Receipts, Tables}
  alias BezgelorWorld.{CreatureManager, Progress, RealCommits}
  alias BezgelorWorld.Quest.{DbStore, Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @moduletag :database

  @duty 3480
  @duty_npc 11_063
  @many 5955
  @many_npc 13_709
  @nothing 3295
  @nothing_npc 9881
  @again 3224
  @again_npc 10_140

  # Long enough to act in, short enough to wait for.
  @slow 400
  # A zone that waits for nobody answers at once (0 to 3 ms measured alone); a busy machine is given half the save.
  @not_held div(@slow, 2)

  # As the server does at its start: the first hand-in would build the tables in the zone.
  setup_all do
    BezgelorWorld.Quest.Info.warm()
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup do
    settings = Application.get_env(:bezgelor_db, :write_behind, [])

    :ok =
      RealCommits.setup(
        quest_store: DbStore,
        path_store: BezgelorWorld.Path.MemoryStore,
        progress_store: BezgelorWorld.Progress.DbStore
      )

    Application.put_env(
      :bezgelor_db,
      :write_behind,
      Keyword.merge(settings, base_backoff_ms: 20, max_backoff_ms: 50)
    )

    on_exit(fn -> Application.put_env(:bezgelor_db, :write_behind, settings) end)
    :ok
  end

  defp zone(npcs) do
    zone = start_zone()
    # (start_zone/1 takes a sandbox connection for the test; this one reads what is committed.)
    Ecto.Adapters.SQL.Sandbox.checkin(Repo)
    for npc <- npcs, do: {:ok, _} = spawn_creature(zone, npc, {2.0, 0.0, 0.0})
    zone
  end

  defp spawn_creature(zone, creature_id, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    Instance.update_creature(zone, guid, fn creature ->
      %{creature | entity: %{creature.entity | creature_id: creature_id, faction: 171}}
    end)

    {:ok, guid}
  end

  # The quest Achieved in the character's log, as the kills and errands before the hand-in left it.
  defp achieved(character, quest_id) do
    {:ok, info} = Info.get(quest_id)

    :ok =
      DbStore.save_quest(character.id, %{
        id: quest_id,
        state: 2,
        flags: 0,
        objectives: Enum.map(info.objectives, & &1.count),
        reset: nil
      })

    :ok = WriteBehind.flush(character.id)
  end

  defp enter_world(zone, character, conn \\ connection()) do
    character = Characters.get_character(character.id)
    WriteBehind.open_session(character.id, conn)

    guid =
      enter(zone, conn,
        id: character.id,
        character: [
          account_id: character.account_id,
          level: character.level,
          total_xp: character.total_xp,
          class: character.class,
          race: character.race,
          faction_id: 167
        ]
      )

    collect_packets(100)
    guid
  end

  defp stored(character, quest_id) do
    row = Characters.get_character(character.id)

    %{
      xp: row.total_xp,
      gold: gold(character.id),
      times: Quests.completion_count(character.id, quest_id)
    }
  end

  # (Read as it is stored: `Inventory.get_currency/2` waits for the queued writes.)
  defp gold(id) do
    case Repo.query!("SELECT gold FROM character_currencies WHERE character_id = $1", [id]) do
      %{rows: [[gold]]} -> gold
      _ -> 0
    end
  end

  defp hand_in(zone, guid, quest_id), do: Instance.quest_complete(zone, guid, quest_id, 0, false)

  defp log_state({zone_id, instance_id}, guid, quest_id) do
    info =
      :sys.get_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id))).player_info[
        guid
      ]

    QuestLog.quest_state(info.quests, quest_id)
  end

  defp log_objectives({zone_id, instance_id}, guid, quest_id) do
    info =
      :sys.get_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id))).player_info[
        guid
      ]

    PlayerQuests.quest_log(info).quests[quest_id].objectives
  end

  # (Put back with the other settings, `setup/1`.)
  defp short_flush(ms) do
    settings = Application.get_env(:bezgelor_db, :write_behind)
    Application.put_env(:bezgelor_db, :write_behind, Keyword.put(settings, :flush_timeout, ms))
  end

  defp waited(zone), do: :timer.tc(fn -> Instance.info(zone) end) |> elem(0) |> div(1000)

  defp done(character, quest_id),
    do: eventually(fn -> Quests.has_completed?(character.id, quest_id) end, 5_000)

  # The server gone at once: what is only in memory is lost, the database is not.
  defp crash({zone_id, instance_id}, character) do
    pid = GenServer.whereis(Instance.via_tuple(zone_id, instance_id))
    ref = Process.monitor(pid)
    writer = writer(character)
    BezgelorWorld.Zone.InstanceSupervisor.stop_instance(zone_id, instance_id)
    if writer, do: Process.exit(writer, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}, 5_000
    Tables.forget(character.id)
    if writer, do: eventually(fn -> writer(character) != writer end, 2_000)
    :ok
  end

  defp writer(character) do
    case Registry.lookup(WriteBehind.registry(), character.id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  describe "a slow database" do
    for ms <- [400, 2_000] do
      test "a hand-in stored in #{ms} ms holds nobody else up, and the reward comes once it is stored" do
        zone = zone([@duty_npc])
        c = RealCommits.player()
        achieved(c, @duty)
        guid = enter_world(zone, c)
        before = stored(c, @duty)
        RealCommits.slow("quest_history", unquote(ms))

        hand_in(zone, guid, @duty)
        assert waited(zone) < @not_held
        # Not told, because it is not stored.
        refute_received {:sent, :server_experience_gained, _, _}
        assert stored(c, @duty) == before

        await_packet(:server_experience_gained, unquote(ms) + 3_000)
        assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
        assert log_state(zone, guid, @duty) == 3
      end
    end

    test "the zone makes no query of its own for a hand-in" do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      guid = enter_world(zone, c)
      {zone_id, instance_id} = zone
      pid = GenServer.whereis(Instance.via_tuple(zone_id, instance_id))
      test = self()

      :telemetry.attach(
        "zone-queries",
        [:bezgelor_db, :repo, :query],
        fn _, _, meta, _ ->
          if self() == pid, do: send(test, {:zone_query, meta.query})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach("zone-queries") end)
      hand_in(zone, guid, @many)
      await_packet(:server_experience_gained)
      Instance.info(zone)
      refute_received {:zone_query, _}
    end
  end

  describe "what is given" do
    test "nothing" do
      zone = zone([@nothing_npc])
      c = RealCommits.player()
      achieved(c, @nothing)
      guid = enter_world(zone, c)
      before = stored(c, @nothing)
      hand_in(zone, guid, @nothing)
      assert done(c, @nothing)
      assert stored(c, @nothing) == %{before | times: 1}
    end

    test "every kind at once: items, copper, experience and reputation, in the order the client had them before" do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      guid = enter_world(zone, c)
      before = stored(c, @many)
      hand_in(zone, guid, @many)
      assert done(c, @many)
      sent = for {op, _} <- collect_packets(400), do: op

      assert stored(c, @many) == %{xp: before.xp + 723, gold: before.gold + 527, times: 1}
      assert %{18_785 => 1, 18_489 => 3} = items(c)

      assert [:server_quest_state_change | _] =
               Enum.filter(
                 sent,
                 &(&1 in [:server_quest_state_change, :server_item_add, :server_experience_gained])
               )

      assert Enum.count(sent, &(&1 == :server_item_add)) == 2
      # Owed, for the tracker (this player has none).
      assert [{_ref, %{"gains" => [_ | _]}}] = Receipts.owed(c.id)
    end

    test "with full bags: nothing, the player is told, and the quest stays ready" do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      fill_bags(c.id, BezgelorWorld.Inventory.load(c.id))
      guid = enter_world(zone, c)
      before = stored(c, @many)
      hand_in(zone, guid, @many)
      await_packet(:server_generic_error)
      assert stored(c, @many) == before
      assert log_state(zone, guid, @many) == 2
    end
  end

  defp fill_bags(id, model) do
    case BezgelorWorld.Inventory.create(model, 175, 1, :loot) do
      {:ok, model} ->
        fill_bags(id, model)

      {:error, :item_inventory_full} ->
        {:ok, _} = BezgelorWorld.Inventory.commit(model)
        :ok = WriteBehind.flush(id)
    end
  end

  defp items(c) do
    for i <- Inventory.get_items(c.id, :bag), reduce: %{} do
      acc -> Map.update(acc, i.item_id, i.quantity, &(&1 + i.quantity))
    end
  end

  describe "a save that fails" do
    test "refused every time: nothing is given or announced, the player is told, and the next click pays once" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      test = self()

      :telemetry.attach_many(
        "announced",
        [[:bezgelor, :quest, :completed], [:bezgelor, :currency, :changed]],
        fn event, _, _, _ -> send(test, {:announced, event}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("announced") end)
      RealCommits.refuse("quest_history")

      log =
        capture_log(fn ->
          hand_in(zone, guid, @duty)
          await_packet(:server_chat, 5_000)
        end)

      assert log =~ "turn-in of #{@duty} rolled back"
      assert stored(c, @duty) == before
      assert log_state(zone, guid, @duty) == 2
      refute_received {:announced, _}
      refute_received {:sent, :server_experience_gained, _, _}

      RealCommits.slow("quest_history", 0)
      hand_in(zone, guid, @duty)
      await_packet(:server_experience_gained)
      assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
      assert_received {:announced, [:bezgelor, :quest, :completed]}
      refute_received {:announced, [:bezgelor, :quest, :completed]}
    end

    test "stored, but the answer is lost: paid once, and the player is told" do
      zone = zone([@duty_npc])
      RealCommits.lost_answers()
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)

      capture_log(fn ->
        RealCommits.lose_answer("quest_history")
        hand_in(zone, guid, @duty)
        await_packet(:server_experience_gained, 5_000)
      end)

      assert RealCommits.answer_lost?()
      assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
      # The next click finds it done.
      hand_in(zone, guid, @duty)
      await_packet(:server_chat)
      assert stored(c, @duty).times == 1
    end

    test "loot money whose answer is lost is not given twice" do
      RealCommits.lost_answers()
      c = RealCommits.player(gold: 10)

      capture_log(fn ->
        RealCommits.lose_answer("character_currencies")
        {:ok, 110} = Inventory.add_currency_behind(c.id, :gold, 100)
        {:ok, 111} = Inventory.add_currency_behind(c.id, :gold, 1)
        WriteBehind.flush(c.id)
      end)

      assert RealCommits.answer_lost?()
      assert stored(c, @duty).gold == 111
    end
  end

  describe "the server crashes" do
    test "while it is being stored: nothing was given, and the quest is still ready at the next login" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @duty)
      Process.sleep(div(@slow, 2))
      crash(zone, c)
      Process.sleep(@slow)
      assert stored(c, @duty) == before
      assert Enum.find(DbStore.load(c.id), &(&1.id == @duty)).state == 2
    end

    test "after it was stored and before the player was told: the reward is there at the next login" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      {zone_id, instance_id} = zone
      :sys.suspend(GenServer.whereis(Instance.via_tuple(zone_id, instance_id)))
      hand_in(zone, guid, @duty)

      # (Suspended before the hand-in it would not start; so let it start, then stop the zone at its answer.)
      :sys.resume(GenServer.whereis(Instance.via_tuple(zone_id, instance_id)))
      assert done(c, @duty)
      crash(zone, c)

      assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
      zone = zone([@duty_npc])
      guid = enter_world(zone, c)
      assert log_state(zone, guid, @duty) == 3
      hand_in(zone, guid, @duty)
      await_packet(:server_chat)
      assert stored(c, @duty).times == 1
    end

    test "the writer ends right after the commit: the next one finds it stored and tells the player" do
      c = RealCommits.player(gold: 0)
      test = self()

      answers = :counters.new(1, [])

      # Ends the writer while the job is still in its queue, as a crash there would.
      capture_log(fn ->
        WriteBehind.confirm(
          c.id,
          "a payment",
          fn ->
            send(test, :run)
            {:ok, _} = Inventory.modify_currency(c.id, :gold, 50)
            {:ok, :paid}
          end,
          fn answer ->
            send(test, {:answer, answer})

            if :counters.get(answers, 1) == 0,
              do:
                (
                  :counters.add(answers, 1, 1)
                  Process.exit(self(), :kill)
                )
          end
        )

        assert_receive {:answer, {:ok, :paid}}, 5_000
        assert_receive {:answer, {:ok, :paid}}, 5_000
        WriteBehind.flush(c.id)
      end)

      assert_received :run
      refute_received :run
      assert stored(c, @duty).gold == 50
    end
  end

  test "the writer is gone and nobody starts another: the zone does, so the player does not wait for ever" do
    zone = {zone_id, instance_id} = zone([@duty_npc])
    c = RealCommits.player()
    achieved(c, @duty)
    guid = enter_world(zone, c)
    RealCommits.slow("quest_history", @slow)
    hand_in(zone, guid, @duty)
    Instance.info(zone)
    # Its supervisor gave up on it: terminated with its job unwritten.
    pid = writer(c)
    :sys.replace_state(BezgelorDb.WriteBehind.Supervisor, &%{&1 | max_restarts: 0})

    capture_log(fn ->
      Process.exit(pid, :kill)

      eventually(
        fn -> Process.whereis(BezgelorDb.WriteBehind.Supervisor) && writer(c) == nil end,
        2_000
      )
    end)

    refute_packet(:server_experience_gained, 2 * @slow)

    zone_pid = GenServer.whereis(Instance.via_tuple(zone_id, instance_id))
    ref = :sys.get_state(zone_pid).saving[guid].ref
    send(zone_pid, {:check_save, guid, ref, c.id})
    await_packet(:server_experience_gained, 5_000)
    assert stored(c, @duty).times == 1
  end

  test "a save whose queue is lost is over: nothing was given, and the player is told" do
    zone = {zone_id, instance_id} = zone([@duty_npc])
    c = RealCommits.player()
    achieved(c, @duty)
    guid = enter_world(zone, c)
    :ok = WriteBehind.enqueue(c.id, :pending_save_test, fn -> :ok end)
    :ok = WriteBehind.flush(c.id)
    pid = writer(c)
    :sys.suspend(pid)
    hand_in(zone, guid, @duty)
    Instance.info(zone)
    Tables.forget(c.id)

    zone_pid = GenServer.whereis(Instance.via_tuple(zone_id, instance_id))
    ref = :sys.get_state(zone_pid).saving[guid].ref

    capture_log(fn ->
      send(zone_pid, {:check_save, guid, ref, c.id})
      await_packet(:server_chat, 5_000)
    end)

    assert :sys.get_state(zone_pid).saving == %{}
    :sys.resume(pid)
    assert log_state(zone, guid, @duty) == 2
    assert stored(c, @duty).times == 0
  end

  describe "more from the same player meanwhile" do
    test "a double click pays once" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @duty)
      hand_in(zone, guid, @duty)
      await_packet(:server_experience_gained, 5_000)
      # The second one is judged on the log the first one left.
      await_packet(:server_chat)
      WriteBehind.flush(c.id)
      assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
    end

    test "two quests at once are both paid, one after the other" do
      zone = zone([@duty_npc, @many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @duty)
      achieved(c, @many)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      RealCommits.slow("quest_history", 200)
      hand_in(zone, guid, @duty)
      hand_in(zone, guid, @many)
      assert waited(zone) < @not_held
      assert done(c, @many)
      await_packet(:server_experience_gained)
      await_packet(:server_experience_gained)
      gained = stored(c, @duty)
      assert gained.times == 1 and stored(c, @many).times == 1
      assert gained.gold == before.gold + 83 + 527
      assert gained.xp == zone_xp(zone, guid)
      assert items(c)[18_785] == 1
    end

    test "experience earned during the save is added to the hand-in's, not lost under it" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @duty)
      # (Reason 1 is a grant without bonuses.)
      Instance.grant_xp(zone, guid, 40, 1)
      Instance.grant_xp(zone, guid, 2, 1)
      await_packet(:server_experience_gained, 5_000)
      await_packet(:server_experience_gained)
      await_packet(:server_experience_gained)
      WriteBehind.flush(c.id)
      assert stored(c, @duty).xp == before.xp + 152 + 42
      assert zone_xp(zone, guid) == before.xp + 152 + 42
    end

    test "a kill during the save: its experience, item and money come after the reward, and nothing is lost" do
      loot = Application.get_env(:bezgelor_world, :loot)

      # Every kill drops one piece of gear besides its money.
      Application.put_env(:bezgelor_world, :loot, %{
        decor: 0.0,
        tiers: %{
          standard: %{
            junk: 0.0,
            junk_max: 1,
            material: 0.0,
            sign: 0.0,
            gear: [{3, 1.0}],
            gear_rolls: 1
          }
        },
        roll_time_ms: 1_500,
        round_robin_ffa_after_ms: 60_000
      })

      on_exit(fn ->
        if loot,
          do: Application.put_env(:bezgelor_world, :loot, loot),
          else: Application.delete_env(:bezgelor_world, :loot)
      end)

      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      guid = enter_world(zone, c)
      before = stored(c, @many)
      foe = foe(zone)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @many)
      {:ok, :killed, _} = CreatureManager.damage_creature(elem(zone, 0), foe, guid, 100)
      Instance.loot(zone, guid, :vacuum)
      assert waited(zone) < @not_held
      assert stored(c, @many) == before

      packets =
        for {op, _} <- collect_packets(1_000),
            op in [:server_quest_state_change, :server_experience_gained],
            do: op

      assert [
               :server_quest_state_change,
               :server_experience_gained,
               :server_experience_gained | _
             ] = packets

      WriteBehind.flush(c.id)
      after_ = stored(c, @many)
      assert after_.gold > before.gold + 527
      assert after_.xp > before.xp + 723
      assert after_.xp == zone_xp(zone, guid)
      assert %{18_785 => 1, 18_489 => 3} = bag = items(c)
      assert map_size(bag) == 3

      # Two items never share a slot: the loot's place was looked for after the reward had its own.
      assert WriteBehind.pending(c.id) == 0
    end
  end

  describe "what else changes the player during the save" do
    setup do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      guid = enter_world(zone, c)
      RealCommits.slow("quest_history", @slow)
      {:ok, zone: zone, c: c, guid: guid}
    end

    test "an item a spell or a script gives comes after the reward's, in a place of its own", %{
      zone: zone,
      c: c,
      guid: guid
    } do
      # (The bags in memory, as entering the world keeps them.)
      Inventory.seed_session(c.id)
      RealCommits.slow("inventory_items", @slow)
      hand_in(zone, guid, @many)
      # The hand-in has found its first item a place by now, and waits for the disk.
      Process.sleep(div(@slow, 2))

      {took, _} =
        :timer.tc(fn ->
          change(zone, &Instance.script_effects(&1, {:give_item, guid, 175, 1}))
        end)

      assert div(took, 1000) < @not_held
      Instance.quest_command(zone, guid, :list)
      WriteBehind.flush(c.id)
      assert %{175 => 1, 18_785 => 1, 18_489 => 3} = items(c)
      slots = for i <- Inventory.get_items(c.id, :bag), do: {i.bag_index, i.slot}
      assert Enum.uniq(slots) == slots
    end

    test "a step taken during it counts after it", %{zone: zone, c: c, guid: guid} do
      # 3480 is taken and finished while 5955 is being stored.
      hand_in(zone, guid, @many)
      Instance.quest_accept(zone, guid, @duty)
      achieve_in(zone, guid, @duty)
      assert waited(zone) < @not_held
      Instance.quest_command(zone, guid, :list)
      assert log_state(zone, guid, @many) == 3
      assert log_state(zone, guid, @duty) == 2
      WriteBehind.flush(c.id)
      assert Enum.find(DbStore.load(c.id), &(&1.id == @duty)).state == 2
    end

    test "nothing that changed the player slipped past the save", %{zone: zone, guid: guid} do
      test = self()

      :telemetry.attach(
        "slipped",
        [:bezgelor, :quest, :changed_while_saving],
        fn _, _, meta, _ -> send(test, {:slipped, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("slipped") end)
      hand_in(zone, guid, @many)
      Instance.grant_xp(zone, guid, 40, 1)
      achieve_in(zone, guid, @duty)
      Instance.quest_abandon(zone, guid, @duty)
      Instance.quest_command(zone, guid, :list)
      refute_received {:slipped, _}
    end
  end

  test "rested experience of a tick during the save is kept for the next tick" do
    # (A house: below the ground of its residence, `Housing.Doors.in_house?/2`.)
    residence = %{id: 1, property_info_id: 18, plots: %{}, decor: %{}}
    ground = elem(BezgelorWorld.Housing.Plugs.anchor(18, 0), 1)

    state = %{
      housing: %{residence: residence, buffs: %{}},
      entities: %{7 => %{position: {0.0, ground - 100.0, 0.0}}},
      player_info: %{
        7 => %{
          connection: self(),
          character: %{id: nil, name: "Rester", level: 10, total_xp: 0, rest_bonus_xp: 0}
        }
      },
      saving: %{7 => %{}}
    }

    before = Application.get_env(:bezgelor_world, :housing_rest_seconds_per_tick)
    Application.put_env(:bezgelor_world, :housing_rest_seconds_per_tick, 3600)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :housing_rest_seconds_per_tick, before)
    end)

    pool = & &1.player_info[7].character.rest_bonus_xp

    assert one = pool.(BezgelorWorld.Zone.HousingBuffs.tick(%{state | saving: %{}}))
    assert one > 0
    held = BezgelorWorld.Zone.HousingBuffs.tick(state)
    assert pool.(held) == 0
    assert_in_delta pool.(BezgelorWorld.Zone.HousingBuffs.tick(%{held | saving: %{}})), 2 * one, 1
  end

  defp foe({world_id, _} = zone) do
    {:ok, foe} = CreatureManager.spawn_creature(1, {1.0, 0.0, 0.0}, world_id)

    :ok =
      Instance.update_creature(zone, foe, fn creature ->
        entity =
          %{
            creature.entity
            | creature_id: 11_441,
              health: 30,
              max_health: 30,
              level: 10,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        creature
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    foe
  end

  defp zone_xp({zone_id, instance_id}, guid),
    do:
      :sys.get_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id))).player_info[
        guid
      ].character.total_xp

  describe "the player goes meanwhile" do
    test "leaving waits for the save, and the next zone has the quest done: one that can be taken again is not back" do
      zone = zone([@again_npc])
      c = RealCommits.player(level: 14)
      achieved(c, @again)
      guid = enter_world(zone, c)
      before = stored(c, @again)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @again)
      # (What the player earned meanwhile is theirs before they go.)
      Instance.grant_xp(zone, guid, 40, 1)
      assert {:ok, _entity} = Instance.leave(zone, guid)
      WriteBehind.flush(c.id)
      assert stored(c, @again) == %{xp: before.xp + 537 + 40, gold: before.gold + 851, times: 1}

      zone = zone([@again_npc])
      guid = enter_world(zone, c)
      assert log_state(zone, guid, @again) == 3
      hand_in(zone, guid, @again)
      await_packet(:server_chat)
      assert stored(c, @again).times == 1
    end

    test "a step due during the save is counted though the player leaves right after it" do
      # A step a spell does at its row's own time (`Zone.LateSteps`): step 1 of 7635.
      zone = {world, instance} = zone([@again_npc])
      c = RealCommits.player(level: 14)
      achieved(c, @again)
      late = %{id: 7635, state: 1, flags: 0, objectives: [1, 0, 0, 0, 0, 0], reset: nil}
      :ok = DbStore.save_quest(c.id, late)
      :ok = WriteBehind.flush(c.id)
      guid = enter_world(zone, c)
      pid = GenServer.whereis(Instance.via_tuple(world, instance))
      ref = make_ref()
      step = %{quest: 7635, index: 1, amount: 1, unit: nil, key: nil, bit: nil}

      :sys.replace_state(pid, fn state ->
        update_in(state.player_info[guid], &BezgelorWorld.Zone.LateSteps.put(&1, ref, step))
      end)

      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @again)
      leaving = Task.async(fn -> Instance.leave(zone, guid) end)
      # (The leave is asked for first, and waits for the save.)
      assert eventually(fn -> match?([_ | _], :sys.get_state(pid).saving[guid][:held]) end, @not_held)
      send(pid, {:late_step, guid, ref})
      assert {:ok, _entity} = Task.await(leaving, 10_000)
      WriteBehind.flush(c.id)
      assert Enum.find(DbStore.load(c.id), &(&1.id == 7635)).objectives |> Enum.at(1) == 1
    end

    test "the connection is lost and the player logs in somewhere else: that zone does not wait, and has the quest done" do
      zone = zone([@duty_npc])
      other = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      conn = spawn(fn -> Process.sleep(:infinity) end)
      guid = enter_world(zone, c, conn)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @duty)
      Process.sleep(50)
      Process.exit(conn, :kill)

      login = Task.async(fn -> enter_world(other, c) end)
      Process.sleep(100)
      assert waited(other) < @not_held
      assert waited(zone) < @not_held
      guid = Task.await(login)
      assert log_state(other, guid, @duty) == 3
      assert stored(c, @duty).times == 1
    end

    test "a save that takes longer than a flush waits: the player is not let in with the quest as it was" do
      zone = zone([@again_npc])
      other = zone([@again_npc])
      c = RealCommits.player(level: 14)
      achieved(c, @again)
      conn = spawn(fn -> Process.sleep(:infinity) end)
      guid = enter_world(zone, c, conn)
      RealCommits.slow("quest_history", 2 * @slow)
      short_flush(100)
      hand_in(zone, guid, @again)
      Instance.info(zone)

      log =
        capture_log(fn ->
          assert {:not_saved, _} = catch_exit(enter_world(other, c))
        end)

      assert log =~ "timed out"
      assert done(c, @again)
      guid = enter_world(other, c)
      assert log_state(other, guid, @again) == 3
      assert stored(c, @again).times == 1
    end

    test "quest progress that is written late does not bring a repeatable quest back" do
      zone = zone([@again_npc])
      c = RealCommits.player(level: 14)
      achieved(c, @again)
      guid = enter_world(zone, c)
      before = stored(c, @again)

      # Its last progress is still being written when it is handed in, for longer than a flush waits.
      RealCommits.slow("quests", @slow)
      short_flush(100)

      :ok =
        DbStore.save_quest(c.id, %{
          id: @again,
          state: 2,
          flags: 1,
          objectives: log_objectives(zone, guid, @again),
          reset: nil
        })

      hand_in(zone, guid, @again)
      assert waited(zone) < @not_held
      assert done(c, @again)
      RealCommits.slow("quests", 0)
      WriteBehind.flush(c.id, :all, 5_000)
      assert %{state: 3} = Enum.find(DbStore.load(c.id), &(&1.id == @again))
      assert stored(c, @again) == %{xp: before.xp + 537, gold: before.gold + 851, times: 1}
    end

    test "entering the same zone again waits for the save" do
      zone = zone([@duty_npc])
      c = RealCommits.player()
      achieved(c, @duty)
      guid = enter_world(zone, c)
      before = stored(c, @duty)
      RealCommits.slow("quest_history", @slow)
      hand_in(zone, guid, @duty)
      Instance.grant_xp(zone, guid, 40, 1)
      guid = enter_world(zone, c)
      WriteBehind.flush(c.id)
      assert log_state(zone, guid, @duty) == 3
      assert stored(c, @duty).xp == before.xp + 152 + 40
    end
  end

  describe "a quest the server hands in itself" do
    # 6558: handed in over the datachron, with no creature to call; 8658 experience and 1008 copper.
    @unreceived 6558
    # Xenobite Tooth weapons (12654) ask for 9258 while they are worn, once for each item.
    @imbuement 9258
    @imbued_item 12_654

    test "nobody waits for it, and it is paid once" do
      zone = zone([])
      c = RealCommits.player(level: 20)
      guid = enter_world(zone, c)
      before = stored(c, @unreceived)
      RealCommits.slow("quest_history", @slow)
      # The change of the log that makes it Achieved.
      achieve_in(zone, guid, @unreceived)
      assert waited(zone) < @not_held
      assert stored(c, @unreceived).times == 0
      assert done(c, @unreceived)
      await_packet(:server_experience_gained)
      Instance.info(zone)
      WriteBehind.flush(c.id)
      assert stored(c, @unreceived) == %{xp: before.xp + 8658, gold: before.gold + 1008, times: 1}
      assert log_state(zone, guid, @unreceived) == 3
    end

    test "one that is Achieved at the login is handed in then" do
      zone = zone([])
      c = RealCommits.player(level: 20)
      achieved(c, @unreceived)
      before = stored(c, @unreceived)
      enter_world(zone, c)
      assert done(c, @unreceived)
      assert stored(c, @unreceived).gold == before.gold + 1008
    end

    test "an imbuement advances its item in the same transaction" do
      zone = zone([])
      c = RealCommits.player(level: 20)

      item =
        Repo.insert!(%BezgelorDb.Schema.InventoryItem{
          character_id: c.id,
          item_id: @imbued_item,
          container_type: :equipped,
          slot: 16
        })

      BezgelorDb.WornCache.invalidate(c.id)

      progress = fn ->
        Repo.get!(BezgelorDb.Schema.InventoryItem, item.id).imbuement_progress || 0
      end

      guid = enter_world(zone, c)
      assert log_state(zone, guid, @imbuement) == 1
      achieve_in(zone, guid, @imbuement)
      WriteBehind.flush(c.id)
      # The last write of the transaction: everything before it goes back.
      RealCommits.refuse("write_receipts")

      capture_log(fn ->
        # A kill finds it ready.
        kill(zone, guid)
        await_packet(:server_chat, 5_000)
      end)

      assert progress.() == 0
      RealCommits.slow("write_receipts", 0)
      kill(zone, guid)
      assert done(c, @imbuement)
      assert progress.() == 1
    end
  end

  defp kill(zone, guid),
    do: {:ok, :killed, _} = CreatureManager.damage_creature(elem(zone, 0), foe(zone), guid, 100)

  defp change({zone_id, instance_id}, fun),
    do: :sys.replace_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id)), fun)

  # As the last step of the quest does it.
  defp achieve_in(zone, guid, quest_id) do
    change(zone, fn state ->
      Instance.script_effects(
        state,
        {:player_quests, guid,
         fn info ->
           log = PlayerQuests.quest_log(info)

           {info, taken} =
             if QuestLog.quest_state(log, quest_id) == nil,
               do:
                 PlayerQuests.command(
                   info,
                   :gm_add,
                   quest_id,
                   QuestLog.force_accept(log, quest_id)
                 ),
               else: {info, []}

           {info, out} =
             PlayerQuests.command(
               info,
               :gm_complete,
               quest_id,
               QuestLog.achieve(PlayerQuests.quest_log(info), quest_id)
             )

           {info, taken ++ out}
         end}
      )
    end)
  end

  test "a clean stop writes the hand-in that is waiting behind a slow write" do
    zone = zone([@duty_npc])
    c = RealCommits.player()
    achieved(c, @duty)
    guid = enter_world(zone, c)
    before = stored(c, @duty)
    test = self()

    :ok =
      WriteBehind.enqueue(c.id, :inventory, fn ->
        send(test, :writing) && Process.sleep(@slow) && :ok
      end)

    assert_receive :writing
    hand_in(zone, guid, @duty)
    assert waited(zone) < @not_held
    assert WriteBehind.pending(c.id) == 2

    # The writer is told to stop as the release does it: its supervisor ends it with `:shutdown`, within its limit.
    :ok = DynamicSupervisor.terminate_child(BezgelorDb.WriteBehind.Supervisor, writer(c))
    assert stored(c, @duty) == %{xp: before.xp + 152, gold: before.gold + 83, times: 1}
  end

  describe "the reputation" do
    test "a crash right after the commit: the next login adds it, once" do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      guid = enter_world(zone, c)
      hand_in(zone, guid, @many)
      assert done(c, @many)
      crash(zone, c)
      assert BezgelorDb.Reputations.amounts(c.id) == %{}
      assert [_] = Receipts.owed(c.id)

      first = login(c)
      assert map_size(first) > 0
      assert Receipts.owed(c.id) == []
      assert login(c) == first
    end

    test "with the player online it is added at once, and told" do
      zone = zone([@many_npc])
      c = RealCommits.player(level: 10)
      achieved(c, @many)
      conn = connection()
      guid = enter_world(zone, c, conn)
      {:ok, _} = Progress.start_tracker(conn, Map.put(c, :faction_id, 167))
      hand_in(zone, guid, @many)
      await_packet(:server_reputation_update, 5_000)
      assert eventually(fn -> Receipts.owed(c.id) == [] end, 2_000)
      assert map_size(BezgelorDb.Reputations.amounts(c.id)) > 0
      Progress.stop(c.id, conn)
    end
  end

  # The tracker of a login, and the amounts once it has dealt with what it found.
  defp login(c) do
    conn = spawn(fn -> Process.sleep(:infinity) end)
    {:ok, pid} = Progress.start_tracker(conn, Map.put(c, :faction_id, 167))
    :sys.get_state(pid)
    amounts = BezgelorDb.Reputations.amounts(c.id)
    Progress.stop(c.id, conn)
    amounts
  end
end
