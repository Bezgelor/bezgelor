defmodule BezgelorWorld.Quest.CommercialCarolingTest do
  @moduledoc """
  Winterfest's "Commercial Caroling" (W14, Dominion 10459, Exile 10460): a daily that sends
  the player to sing at the Protostar Caroling Microphone (item 85112, HousingDecorInfo 2464,
  active prop creature 72513) on six different housing sky plots.

  The step is an ActivateTargetGroupChecklist (14) on TargetGroup 14236 (the microphone), count 6.
  A player's own home does not count ("around the properties of your fellows"), and each home
  counts once: the microphone of a home the player has sung in carries a checklist bit of that
  home's own (its Creature2 `prerequisiteIdAnimState` 40285 reads the quest's checklist bit), so
  the client retires that home's microphone and offers the next home's.

  The giver, Protostar Cheer Coordinator (67507), is a Winterfest unit and stands at each quest's
  own receiver location (WorldLocation2 51203 Illium, 48353 Thayd). The quests pay 25 ColdCash
  and reset daily at 10:00 UTC.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Inventory, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorWorld.{Housing, Instances, LiveEvents}
  alias BezgelorWorld.Quest.{DbStore, Info, QuestLog, ResidenceSteps}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @dominion 10_459
  @exile 10_460
  @objective 21_151
  @mic 72_513
  @microphone_decor 2_464
  @coordinator 67_507
  @cold_cash 9
  @house 1229

  setup do
    before = {LiveEvents.scheduled(), LiveEvents.overrides()}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :live_event_calendar_on)
      {scheduled, overrides} = before
      Application.put_env(:bezgelor_world, :live_events, scheduled)
      Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
    end)

    {:ok, character: elem(account_with_character(), 1)}
  end

  defp info(character, faction \\ 167, level \\ 15) do
    %{
      character: %{
        id: character.id,
        level: level,
        total_xp: 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: faction
      },
      quests: QuestLog.new([]),
      guid: 1
    }
  end

  defp on(info) do
    LiveEvents.override("winterfest", :on)
    info
  end

  # Each quest is offered to one faction (`questPlayerFactionEnum` 1 Dominion, 0 Exile); a character
  # whose race the faction suits takes it, the test saying which faction it plays.
  defp faction_for(@dominion), do: 166
  defp faction_for(@exile), do: 167

  defp accepted(info, quest_id) do
    info = put_in(info.character[:faction_id], faction_for(quest_id))

    {info, _out} =
      PlayerQuests.accept(info, quest_id, PlayerQuests.no_item(), %{
        visible_creatures: [@coordinator]
      })

    info
  end

  defp progress(info, quest_id), do: info.quests.quests[quest_id].objectives

  describe "the client data" do
    test "each quest is one housing-plot checklist step on the caroling microphone" do
      for {quest_id, objective_id} <- [{@dominion, 21_151}, {@exile, 21_152}] do
        assert {:ok, quest} = Info.get(quest_id)
        assert [objective] = quest.objectives
        assert objective.id == objective_id
        assert objective.type == 14
        assert objective.count == 6
        assert objective.data == 14_236
        assert [@mic] == BezgelorData.Paths.target_group_creatures(objective.data)
        assert Info.repeat_period(quest) == 1
        assert ResidenceSteps.housing_step?(objective)
        assert ResidenceSteps.prop?(@mic)
      end
    end

    test "Trick or Treat is the same kind of step, so the rule is not one quest's" do
      for quest_id <- [9_732, 9_772] do
        assert {:ok, quest} = Info.get(quest_id)
        assert [objective] = quest.objectives
        assert objective.type == 14
        assert objective.count == 8
        assert [66_088] == BezgelorData.Paths.target_group_creatures(objective.data)
        assert ResidenceSteps.housing_step?(objective)
      end
    end

    test "the microphone is usable decor of the item the Winterfest vendor sells" do
      assert %{creature2IdActiveProp: @mic} = BezgelorData.Housing.decor(@microphone_decor)
      assert BezgelorData.Housing.item_decor(85_112) == @microphone_decor
      assert %{spell4IdActivate00: 83_519, prerequisiteIdAnimState: 40_285} = creature(@mic)
    end

    test "the giver gives and receives both quests and is placed at their receiver locations" do
      for {quest_id, marker, world} <- [
            {@dominion, 51_203, 22},
            {@exile, 48_353, 51}
          ] do
        assert {:ok, quest} = Info.get(quest_id)
        assert Info.field(quest, :WorldLocation2IdReceiver) == marker
        assert {:ok, location} = BezgelorData.Store.get_world_location(marker)
        assert location.worldId == world

        assert @coordinator in BezgelorWorld.Quest.Relations.givers(quest_id)
        assert @coordinator in BezgelorWorld.Quest.Relations.receivers(quest_id)

        LiveEvents.override("winterfest", :on)

        assert [spawn] =
                 Enum.filter(LiveEvents.spawn_defs(world), &(&1.creature_id == @coordinator))

        # The unit stands where the contributed data puts it (see the city units test): within 8 m
        # of the quest's receiver marker, which is the client's own place for the hand-in.
        dx = Enum.at(spawn.position, 0) - location.position0
        dz = Enum.at(spawn.position, 2) - location.position2
        assert :math.sqrt(dx * dx + dz * dz) < 8.0
        LiveEvents.override("winterfest", :off)
      end
    end

    test "the giver stands only while Winterfest is on" do
      for world <- [22, 51] do
        refute Enum.any?(LiveEvents.spawn_defs(world), &(&1.creature_id == @coordinator))
        LiveEvents.override("winterfest", :on)
        assert Enum.any?(LiveEvents.spawn_defs(world), &(&1.creature_id == @coordinator))
        LiveEvents.override("winterfest", :off)
        refute Enum.any?(LiveEvents.spawn_defs(world), &(&1.creature_id == @coordinator))
      end
    end
  end

  describe "singing at another player's home" do
    test "each home counts once, and the player's own home does not", %{character: c} do
      info = accepted(on(info(c)), @dominion)
      assert progress(info, @dominion) == [0]

      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 10, owner_id: 900})
      assert progress(info, @dominion) == [1]

      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 10, owner_id: 900})
      assert progress(info, @dominion) == [1]

      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 11, owner_id: 901})
      assert progress(info, @dominion) == [2]

      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 12, owner_id: c.id})
      assert progress(info, @dominion) == [2]
    end

    test "each home's microphone carries a bit of that home's own", %{character: c} do
      a = ResidenceSteps.bit(10)
      b = ResidenceSteps.bit(11)
      assert is_integer(a) and is_integer(b) and a != b

      info = accepted(on(info(c)), @exile)
      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 10, owner_id: 900})

      {:ok, quest} = Info.get(@exile)
      [objective] = quest.objectives
      mask = QuestLog.wire_progress(info.quests.quests[@exile], objective, 0)
      assert Bitwise.band(mask, Bitwise.bsl(1, a)) != 0
      assert Bitwise.band(mask, Bitwise.bsl(1, b)) == 0
    end

    test "six homes complete the step and the quest; a seventh counts nothing", %{character: c} do
      info = accepted(on(info(c)), @dominion)

      info =
        Enum.reduce(1..6, info, fn n, info ->
          {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: n, owner_id: 100 + n})
          info
        end)

      assert progress(info, @dominion) == [6]
      assert QuestLog.quest_state(info.quests, @dominion) == QuestLog.state(:achieved)

      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 7, owner_id: 107})
      assert progress(info, @dominion) == [6]
    end

    test "a sunken-in home stays counted after a relog", %{character: c} do
      previous = Application.fetch_env(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, DbStore)

      on_exit(fn ->
        case previous do
          {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
          :error -> Application.delete_env(:bezgelor_world, :quest_store)
        end
      end)

      info = accepted(on(info(c)), @dominion)
      {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: 10, owner_id: 900})
      assert progress(info, @dominion) == [1]

      # The same home, in a new session: the quest log is read back from the database.
      relogged = put_in(info.quests, PlayerQuests.load(%{id: c.id}))
      assert progress(relogged, @dominion) == [1]

      {relogged, _} = PlayerQuests.residence_acted(relogged, @mic, %{id: 10, owner_id: 900})
      assert progress(relogged, @dominion) == [1]

      # Another home still counts, once.
      {relogged, _} = PlayerQuests.residence_acted(relogged, @mic, %{id: 11, owner_id: 901})
      assert progress(relogged, @dominion) == [2]
    end
  end

  describe "the quest is a Winterfest daily" do
    test "it is taken while Winterfest is on and refused when it is off", %{character: c} do
      LiveEvents.override("winterfest", :on)
      info = accepted(on(info(c)), @dominion)
      assert QuestLog.quest_state(info.quests, @dominion) == QuestLog.state(:accepted)

      LiveEvents.override("winterfest", :off)

      {off, out} =
        PlayerQuests.accept(info(c), @exile, PlayerQuests.no_item(), %{
          visible_creatures: [@coordinator]
        })

      assert QuestLog.quest_state(off.quests, @exile) == nil
      assert Enum.any?(out, &match?({:player, :server_chat, _}, &1))
    end

    test "a completed carol can be taken again after the daily reset", %{character: c} do
      LiveEvents.override("winterfest", :on)
      before_reset = ~U[2026-12-20T09:00:00Z]
      after_reset = ~U[2026-12-20T10:00:01Z]

      log = QuestLog.new([%{id: @dominion, state: 1, flags: 2, objectives: [0], reset: nil}])

      finished =
        QuestLog.new([
          %{
            id: @dominion,
            state: QuestLog.state(:completed),
            flags: 2,
            objectives: [6],
            reset: QuestLog.next_reset(1, before_reset)
          }
        ])

      assert log.quests[@dominion].state == QuestLog.state(:accepted)

      ctx = %{
        visible_creatures: [@coordinator],
        faction: 166,
        race: c.race,
        class: c.class,
        level: 15
      }

      assert {:error, :not_reset} =
               QuestLog.accept(finished, @dominion, Map.put(ctx, :now, before_reset))

      assert {:ok, retaken, _events} =
               QuestLog.accept(finished, @dominion, Map.put(ctx, :now, after_reset))

      assert QuestLog.quest_state(retaken, @dominion) == QuestLog.state(:accepted)
    end

    test "completing it pays 25 ColdCash", %{character: c} do
      previous = Application.fetch_env(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, DbStore)
      LiveEvents.override("winterfest", :on)

      on_exit(fn ->
        case previous do
          {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
          :error -> Application.delete_env(:bezgelor_world, :quest_store)
        end
      end)

      info = accepted(on(info(c)), @dominion)

      info =
        Enum.reduce(1..6, info, fn n, info ->
          {info, _} = PlayerQuests.residence_acted(info, @mic, %{id: n, owner_id: 100 + n})
          info
        end)

      assert QuestLog.quest_state(info.quests, @dominion) == QuestLog.state(:achieved)

      {info, _out} =
        PlayerQuests.complete(info, @dominion, 0, false, %{visible_creatures: [@coordinator]})

      assert QuestLog.quest_state(info.quests, @dominion) == QuestLog.state(:completed)
      assert Map.get(Inventory.money(c.id), @cold_cash, 0) == 25
    end
  end

  describe "in another player's residence" do
    setup do
      LiveEvents.override("winterfest", :on)

      {:ok, account} =
        Accounts.create_account(
          "carol#{System.unique_integer([:positive])}@test.com",
          "password123"
        )

      realm =
        List.first(Realms.list_realms()) ||
          elem(
            Realms.create_realm(%{
              name: "CarolRealm",
              address: "127.0.0.1",
              port: 24000,
              type: :pve
            }),
            1
          )

      make = fn prefix ->
        {:ok, ch} =
          Characters.create_character(account.id, %{
            realm_id: realm.id,
            name: "#{prefix}#{System.unique_integer([:positive])}",
            sex: 0,
            race: 1,
            class: 1,
            faction_id: 167,
            level: 14,
            world_id: 625,
            world_zone_id: 0,
            location_x: 10.0,
            location_y: 20.0,
            location_z: 30.0
          })

        ch
      end

      host = make.("Host")
      guest = make.("Guest")

      {:ok, host_residence} = Housing.ensure_residence(host)
      {:ok, decor} = Db.insert_decor(host_residence.id, [decor_row()])

      instance_id = 500_000 + System.unique_integer([:positive])

      {:ok, _pid} =
        InstanceSupervisor.start_instance(@house, instance_id, %{
          id: @house,
          name: "Residence test",
          instance: %{owner: {:residence, host_residence.id}}
        })

      key = {@house, instance_id}
      _ = Instance.info(key)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(@house, instance_id)
        Instances.force_reset({@house, instance_id})
      end)

      assert {:ok, props} = call(key, :props)
      assert [unit] = Map.values(props)

      {:ok,
       host: host,
       guest: guest,
       key: key,
       rid: host_residence.id,
       unit: unit,
       decor_id: hd(decor).id}
    end

    defp decor_row do
      %{
        decor_info_id: @microphone_decor,
        decor_type: 4,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        # In the residence's own axes (`Housing.Rules.world_place/3`): the microphone stands at
        # {1522, -700, 1340} in the world, where `join/3` puts the players.
        x: 100.0,
        y: 15.0,
        z: 50.0,
        qx: 0.0,
        qy: 0.0,
        qz: 0.0,
        qw: 1.0
      }
    end

    defp call(key, request),
      do: GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, request})

    defp forwarder(tag) do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    defp join(key, character, conn, position \\ {1522.0, -700.0, 1340.0}) do
      entity = %Entity{
        guid: EntityId.player(character.id),
        type: :player,
        name: character.name,
        level: character.level,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      :ok = Instance.enter(key, entity, character, conn)
      entity.guid
    end

    defp give_quest(character, quest_id) do
      BezgelorWorld.Quest.MemoryStore.save_quest(character.id, %{
        id: quest_id,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })
    end

    test "a guest's song counts the home and the client plays it",
         %{host: host, guest: guest, key: key, unit: unit, rid: rid} do
      give_quest(guest, @dominion)
      conn = forwarder(:guest)
      _ = join(key, host, forwarder(:host))
      guid = join(key, guest, conn)

      assert %{entity: %{creature_id: @mic}} = Instance.get_creature(key, unit)

      Instance.activate_unit(key, guid, unit, :cast, 7)

      # The player's own client made the cast's object (ClientActivateUnitCast carries its id), so the
      # caster is answered with ServerSpellConfirmCast, which starts that object and plays the spell.
      assert_receive {:guest, :server_spell_confirm_cast, data}, 8_000
      assert %{client_cast_id: 7} = BezgelorWorld.Test.SpellPacketDecode.confirm(data)

      # The others in the home are sent the cast as ServerSpellStart, which names the spell: the
      # microphone's activate spell 83519. That is the song they see the caroler play.
      assert_receive {:host, :server_spell_start, start}, 8_000

      assert %{spell4_id: 83_519, caster_id: ^guid} =
               BezgelorWorld.Test.SpellPacketDecode.start(start)

      wait_until(
        fn ->
          BezgelorWorld.Quest.MemoryStore.dump(guest.id).quests[@dominion].objectives == [1]
        end,
        8_000
      )

      quest = BezgelorWorld.Quest.MemoryStore.dump(guest.id).quests[@dominion]
      {:ok, info} = Info.get(@dominion)
      mask = QuestLog.wire_progress(quest, hd(info.objectives), 0)

      # The bit that is set is the visited home's own (`ResidenceSteps.bit/1`), which the client reads
      # to retire that home's microphone; it is the residence's, not the guest's character id.
      assert mask == Bitwise.bsl(1, ResidenceSteps.bit(rid))
      assert [{@objective, {:residence, ^rid, :visited}, _at}] = quest.used_units

      # A second press at the same home counts nothing.
      Instance.activate_unit(key, guid, unit, :cast, 8)
      Process.sleep(400)
      assert BezgelorWorld.Quest.MemoryStore.dump(guest.id).quests[@dominion].objectives == [1]
      assert BezgelorWorld.ScriptCase.script_errors(key) == []
    end

    # The decor's place as the client sends it is in the residence's own axes; the unit a guest sings at has to
    # stand where the client draws the decor (`Housing.Rules.world_place/3`).
    test "a microphone the owner places counts the song of a guest who stands at it",
         %{host: host, guest: guest, key: key, unit: unit, rid: rid, decor_id: decor_id} do
      give_quest(guest, @dominion)
      owner_guid = join(key, host, forwarder(:host))

      entry = %{
        residence: {1, rid},
        id: decor_id,
        decor_type: 4,
        mannequin: 0,
        flags: 0,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: {60.0, 8.0, 101.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        decor_info_id: @microphone_decor,
        active_prop_unit_id: 0,
        parent_id: 0,
        colour_shift: 0,
        use_service_token: false
      }

      session = %{world_id: elem(key, 0), instance_id: elem(key, 1), entity_guid: owner_guid}
      Housing.zone_request(session, {:decor_update, 1, [entry]})
      assert {:ok, %{^decor_id => placed}} = call(key, :props)
      refute placed == unit

      guid = join(key, guest, forwarder(:guest), {1573.0, -707.0, 1380.0})
      Instance.activate_unit(key, guid, placed, :cast, 21)

      wait_until(
        fn ->
          BezgelorWorld.Quest.MemoryStore.dump(guest.id).quests[@dominion].objectives == [1]
        end,
        8_000
      )

      assert BezgelorWorld.ScriptCase.script_errors(key) == []
    end

    test "the owner's own microphone counts nothing", %{host: host, key: key, unit: unit} do
      give_quest(host, @dominion)
      conn = forwarder(:host)
      guid = join(key, host, conn)

      Instance.activate_unit(key, guid, unit, :cast, 9)
      Process.sleep(600)
      assert BezgelorWorld.Quest.MemoryStore.dump(host.id).quests[@dominion].objectives == [0]
      assert BezgelorWorld.ScriptCase.script_errors(key) == []
    end

    test "a home sung in is still counted after the guest logs out and in again",
         %{guest: guest, key: key, unit: unit, rid: rid} do
      previous = Application.fetch_env(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, DbStore)

      on_exit(fn ->
        case previous do
          {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
          :error -> Application.delete_env(:bezgelor_world, :quest_store)
        end
      end)

      DbStore.save_quest(guest.id, %{
        id: @dominion,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

      guid = join(key, guest, forwarder(:guest))
      Instance.activate_unit(key, guid, unit, :cast, 11)
      assert eventually(fn -> guest_progress(guest.id) == [1] end)

      # Out of the world and back in: the zone reads the guest's quest log from the database.
      _ = Instance.leave(key, guid)
      guid = join(key, guest, forwarder(:guest_again))
      assert guest_progress(guest.id) == [1]

      # The same home again counts nothing: the record of it came back with the log.
      Instance.activate_unit(key, guid, unit, :cast, 12)
      Process.sleep(600)
      assert guest_progress(guest.id) == [1]
      assert BezgelorWorld.ScriptCase.script_errors(key) == []
    end
  end

  defp eventually(fun, attempts \\ 100) do
    cond do
      fun.() -> true
      attempts <= 0 -> false
      true -> Process.sleep(100) && eventually(fun, attempts - 1)
    end
  end

  defp guest_progress(character_id) do
    quest =
      character_id
      |> DbStore.load()
      |> QuestLog.new()
      |> Map.get(:quests)
      |> Map.get(@dominion)

    if quest, do: quest.objectives
  end

  defp creature(id), do: elem(BezgelorData.Store.get_creature_full(id), 1)
end
