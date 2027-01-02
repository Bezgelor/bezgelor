defmodule BezgelorWorld.Zone.WithoutDatabaseTest do
  @moduledoc """
  What one player does while the database does not answer the zone (`Zone.Stored`): the zone and everyone in it go on.
  What needed something that could not be read is refused or waits, and works once the database is back; what the zone
  only had to save is saved by the character's writer.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store

  alias BezgelorDb.{
    CharacterServices,
    Collections,
    GenericUnlocks,
    PetCustomisations,
    Repo,
    WriteBehind
  }

  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{AwayDatabase, CreatureManager, Inventory, SupplySatchel}
  alias BezgelorWorld.Account.Delivery
  alias BezgelorWorld.Loot.Settings
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.{Caster, Prerequisite}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, Stored}

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  # Spell4 78178 (its Spell4Base 54035) summons Creature2 69027.
  @pet_spell 78_178
  @pet_base 54_035
  @pet_creature 69_027
  @other_pet_spell 78_596
  # Its LearnDyeColor effect names a GenericUnlockEntry.
  @dye_spell 46_411
  @flair 5
  # An item that unlocks a pet flair: its spell, and its special's prerequisite (the flair is not unlocked yet).
  @flair_item 90_067
  @flair_spell 87_017
  @flair_prerequisite 43_413
  # Weapon Locker: GiveItemToPlayer.
  @item_spell 55_643
  # "Recall - Transmat" and the bind point in Thayd.
  @recall 8568
  @thayd 21
  @stuck 52_577
  @stuck_paid 53_455
  @snowstalker 11_441
  # A crafting material.
  @ore 81_821
  # 37343 drops "Soul Stone", the item that starts quest 7620.
  @starter_creature 37_343
  @starter_item 20_848

  setup ctx do
    world_id = 966_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Outage"})
    zone = {world_id, 1}

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      Application.delete_env(:bezgelor_world, :database_retry_ms)
      Application.delete_env(:bezgelor_world, :loot)
    end)

    {account, character} = account_with_character()
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    if prepare = ctx[:prepare], do: prepare(prepare, character.id)

    # As map entry does: the bags are read once and kept in memory while the character is in the game.
    DbInventory.seed_session(character.id)
    guid = enter(zone, connection(:actor), character)
    other = enter(zone, connection(:other), create_character!(create_account("other").id))

    away = AwayDatabase.options()
    start_supervised!({Repo, away})

    {:ok,
     zone: zone,
     world_id: world_id,
     pid: pid,
     away: away[:name],
     guid: guid,
     other: other,
     cid: character.id,
     account_id: account.id,
     character: character}
  end

  defp prepare(:pet, cid),
    do: {:ok, _} = Collections.unlock_character_pet(cid, @pet_spell, "test")

  defp prepare(:other_pet, cid),
    do: {:ok, _} = Collections.unlock_character_pet(cid, @other_pet_spell, "test")

  defp prepare(:bound, cid), do: :ok = CharacterServices.set_bind_point(cid, @thayd)

  defp prepare(:full_bags, cid) do
    fill = fn fill, model ->
      case Inventory.create(model, 81_346, 1, :admin) do
        {:ok, model} -> fill.(fill, model)
        {:error, :item_inventory_full} -> model
      end
    end

    {:ok, _} = Inventory.commit(fill.(fill, Inventory.load(cid)))
  end

  # -- the vanity pet --------------------------------------------------------------------

  describe "a vanity pet" do
    @tag prepare: :pet
    test "is not summoned by the button while the pets cannot be read, and the player is told",
         ctx do
      database_away(ctx)
      Instance.vanity_pet_request(ctx.zone, ctx.guid, @pet_base)
      told(ctx, "You cannot summon a pet right now. Try again in a moment.")
      assert pet(ctx) == nil

      database_back(ctx)
      Instance.vanity_pet_request(ctx.zone, ctx.guid, @pet_base)
      assert eventually(fn -> match?(%{spell4_base_id: @pet_base}, pet(ctx)) end)
    end

    @tag prepare: :pet
    test "comes when its cast was on as the database went away, and its button still dismisses it",
         ctx do
      database_away(ctx)
      Instance.summon_vanity_pet(ctx.zone, ctx.guid, @pet_creature)
      goes_on(ctx)
      assert_receive {:sent, :actor, :server_entity_create, _}
      assert %{creature_id: @pet_creature} = pet(ctx)

      database_back(ctx)
      Instance.vanity_pet_request(ctx.zone, ctx.guid, @pet_base)
      assert eventually(fn -> pet(ctx) == nil end)
    end

    @tag prepare: :other_pet
    test "is learnt: saved by the writer, and the client told its place behind the others", ctx do
      database_away(ctx)
      Instance.appearance_effect(ctx.zone, ctx.guid, :unlock_vanity_pet, @pet_spell)
      goes_on(ctx)

      for {opcode, data} <- AbilityPackets.pet_unlock_packets(ctx.character, @pet_spell, 1),
          do: assert_receive({:sent, :actor, ^opcode, ^data}, 3_000)

      assert Collections.get_character_pets(ctx.cid) == [@other_pet_spell, @pet_spell]
    end

    test "flair is unlocked: saved by the writer", ctx do
      database_away(ctx)
      Instance.appearance_effect(ctx.zone, ctx.guid, :unlock_pet_flair, @flair)
      goes_on(ctx)
      assert_receive {:sent, :actor, :server_unlock_pet_flair, _}, 3_000
      assert PetCustomisations.flairs(ctx.cid) == [@flair]
    end
  end

  test "a dye is learnt: saved by the writer", ctx do
    [%{dataBits00: entry}] =
      for e <- Store.get_spell4_effects(@dye_spell), e.effectType == 0x6E, do: e

    database_away(ctx)
    Instance.appearance_effect(ctx.zone, ctx.guid, :learn_dye, entry)
    goes_on(ctx)
    assert_receive {:sent, :actor, :server_generic_unlock_account, _}, 3_000
    assert_receive {:sent, :actor, :server_generic_unlock_result, _}, 3_000
    assert GenericUnlocks.list(ctx.account_id) == [entry]
  end

  # -- what a prerequisite asks of the account and the bags ------------------------------

  describe "a prerequisite" do
    test "on what the account has, unread, lets the item not be used; once read it does", ctx do
      {:ok, [item]} = DbInventory.add_item(ctx.cid, @flair_item, 1)

      use_it = fn ->
        Instance.use_item(
          ctx.zone,
          ctx.guid,
          %{
            spell4_id: @flair_spell,
            tier: 1,
            target_id: 0,
            client_cast_id: 1,
            item_use: %{
              guid: item.id,
              item_id: @flair_item,
              character_id: ctx.cid,
              zone: ctx.zone,
              entity_guid: ctx.guid
            }
          },
          @flair_prerequisite
        )
      end

      database_away(ctx)
      answer = use_it.()
      goes_on(ctx)
      assert answer == :prerequisite
      assert DbInventory.get_items(ctx.cid) |> Enum.any?(&(&1.id == item.id))

      database_back(ctx)
      assert use_it.() == :started
    end

    # Item worn, held, held or banked, held in a number; flair, dye, costume; the account's points.
    @asks %{
      13 => "worn",
      14 => "held",
      246 => "banked",
      51 => "number",
      190 => "flair",
      245 => "dye",
      275 => "costume",
      270 => "points"
    }

    test "is not decided by what was not read", ctx do
      unit = %{type: :player, character_id: ctx.cid, account_id: ctx.account_id}
      conditions = for {type, name} <- @asks, {_, id} <- rows(type), do: {type, name, id}
      assert conditions |> Enum.uniq_by(&elem(&1, 0)) |> length() == map_size(@asks)

      for {type, name, id} <- conditions,
          answer <- answers(id, type, unit),
          do: assert(is_boolean(answer), name)

      DbInventory.items_changed([ctx.cid])
      Repo.put_dynamic_repo(ctx.away)

      for {type, name, id} <- conditions,
          answer <- answers(id, type, unit),
          do: assert(answer == :unhandled, name)
    after
      Repo.put_dynamic_repo(Repo)
    end

    # A row of each comparison.
    defp rows(type) do
      for row <- Store.list(:prerequisites),
          i <- 0..2,
          Map.get(row, :"prerequisiteTypeId#{i}") == type,
          reduce: %{},
          do: (found -> Map.put_new(found, Map.get(row, :"prerequisiteComparisonId#{i}"), row.id))
    end

    defp answers(id, type, unit) do
      {:ok, _flags, conditions} = Prerequisite.trace(id, unit)
      for {{^type, _, _, _}, answer} <- conditions, do: answer
    end
  end

  # -- ways out --------------------------------------------------------------------------

  describe "Recall" do
    @tag prepare: :bound
    test "to a bind point that cannot be read is refused, costs no cooldown and works a moment later",
         ctx do
      cast(ctx, @recall)
      database_away(ctx)
      finish_cast(ctx)
      told(ctx, "You cannot recall right now. Try again in a moment.")
      refute_received {:other, :actor, {:teleport_to, _}}
      assert cooldown(ctx, @recall) == 0
      :ok = WriteBehind.flush(ctx.cid)
      assert CharacterServices.get(ctx.cid).recall_ready_at == nil

      database_back(ctx)
      cast(ctx, @recall)
      finish_cast(ctx)
      assert_receive {:other, :actor, {:teleport_to, %{source: :recall, world_id: 51}}}, 3_000
      assert cooldown(ctx, @recall) > 1_100_000
      :ok = WriteBehind.flush(ctx.cid)

      assert DateTime.diff(CharacterServices.get(ctx.cid).recall_ready_at, DateTime.utc_now()) in 1190..1200
    end
  end

  test "the Stuck window's free death: its cooldown is saved by the writer", ctx do
    cast(ctx, @stuck, %{on_cooldown_spell4_id: @stuck_paid})
    database_away(ctx)
    finish_cast(ctx)
    goes_on(ctx)
    assert {:ok, %{health: 0}} = Instance.get_entity(ctx.zone, ctx.guid)
    :ok = WriteBehind.flush(ctx.cid)

    assert DateTime.diff(CharacterServices.get(ctx.cid).stuck_ready_at, DateTime.utc_now()) in 1190..1200
  end

  # -- items ------------------------------------------------------------------------------

  describe "loot" do
    setup do
      Application.put_env(:bezgelor_world, :loot, %{
        decor: 0.0,
        tiers: %{
          standard: %{
            junk: 1.0,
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
    end

    @cannot_loot "You cannot loot this right now. Try again in a moment."

    test "stays on the ground while the bags cannot be read, said once, and is taken a moment later",
         ctx do
      drops = kill(ctx, @snowstalker) && drops(ctx)
      assert length(drops) > 1
      # A sale, a mail: the bags are no longer in memory.
      DbInventory.items_changed([ctx.cid])
      database_away(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      told(ctx, @cannot_loot)
      refute_received {:sent, :actor, :server_chat, _}
      assert drops(ctx) == drops

      Instance.loot(ctx.zone, ctx.guid, {:loot_item, drops |> hd() |> elem(0)})
      told(ctx, @cannot_loot)
      assert drops(ctx) == drops

      database_back(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      assert drops(ctx) == []
      :ok = WriteBehind.flush(ctx.cid)
      assert held(ctx) == drops |> Enum.map(&elem(&1, 1)) |> Enum.sort()
    end

    test "of which the satchel took a part leaves the rest on the ground", ctx do
      id = five_ore(ctx)
      {nearly_full, _, 0} = SupplySatchel.add(%{}, @ore, SupplySatchel.limit() - 2)
      SupplySatchel.save(ctx.cid, %{}, nearly_full)
      DbInventory.items_changed([ctx.cid])
      :ok = WriteBehind.flush(ctx.cid)
      Process.put(:zone, Process.monitor(ctx.pid))

      # The database goes away between the two reads.
      gone = fn _event, _times, query, _config ->
        if self() == ctx.pid and query.source == "character_supply_satchel",
          do: Repo.put_dynamic_repo(ctx.away)
      end

      :telemetry.attach("satchel read", [:bezgelor_db, :repo, :query], gone, nil)
      on_exit(fn -> :telemetry.detach("satchel read") end)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      told(ctx, @cannot_loot)
      assert drops(ctx) == [{id, @ore, 3}]
      :telemetry.detach("satchel read")

      database_back(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      assert drops(ctx) == []
      :ok = WriteBehind.flush(ctx.cid)
      assert SupplySatchel.count(SupplySatchel.load(ctx.cid), @ore) == SupplySatchel.limit()
      assert Inventory.item_count(Inventory.load(ctx.cid), @ore) == 3
    end

    test "for the satchel stays on the ground whole while the satchel cannot be read", ctx do
      id = five_ore(ctx)
      database_away(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      told(ctx, @cannot_loot)
      assert drops(ctx) == [{id, @ore, 5}]

      database_back(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      assert drops(ctx) == []
      :ok = WriteBehind.flush(ctx.cid)
      assert SupplySatchel.count(SupplySatchel.load(ctx.cid), @ore) == 5
      assert Inventory.item_count(Inventory.load(ctx.cid), @ore) == 0
    end

    @tag prepare: :full_bags
    test "for full bags stays on the ground while no mail can be sent, and comes by mail a moment later",
         ctx do
      drops = kill(ctx, @snowstalker) && drops(ctx)
      database_away(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      told(ctx, @cannot_loot)
      assert drops(ctx) == drops
      assert BezgelorDb.Mail.list_all(ctx.cid) == []

      database_back(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      assert drops(ctx) == []
      assert length(BezgelorDb.Mail.list_all(ctx.cid)) == length(drops)
    end

    test "handed straight to the looter lies on the ground while the bags cannot be read", ctx do
      {:ok, false} = Settings.set_pinatas(false)
      on_exit(&Settings.reset/0)
      DbInventory.items_changed([ctx.cid])
      database_away(ctx)
      kill(ctx, @snowstalker)
      goes_on(ctx)
      assert [_ | _] = drops = drops(ctx)

      database_back(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      assert drops(ctx) == []
      :ok = WriteBehind.flush(ctx.cid)
      assert held(ctx) == drops |> Enum.map(&elem(&1, 1)) |> Enum.sort()
    end

    test "taken while a quest hand-in is being saved comes right after it, and nothing is said",
         ctx do
      drops = kill(ctx, @snowstalker) && drops(ctx)
      saved = save_under_way(ctx)
      Process.put(:zone, Process.monitor(ctx.pid))
      heard()
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      Instance.loot(ctx.zone, ctx.guid, {:loot_item, drops |> hd() |> elem(0)})
      goes_on(ctx)
      assert drops(ctx) == drops

      saved.()
      goes_on(ctx)
      assert drops(ctx) == []
      refute_received {:sent, :actor, :server_chat, _}
    end

    test "that cannot be given after such a save is refused then, said once", ctx do
      drops = kill(ctx, @snowstalker) && drops(ctx)
      DbInventory.items_changed([ctx.cid])
      saved = save_under_way(ctx)
      database_away(ctx)
      Instance.loot(ctx.zone, ctx.guid, :vacuum)
      goes_on(ctx)
      refute_received {:sent, :actor, :server_chat, _}

      saved.()
      told(ctx, @cannot_loot)
      refute_received {:sent, :actor, :server_chat, _}
      assert drops(ctx) == drops
    end

    # A kill whose only drop is five pieces of a crafting material.
    defp five_ore(ctx) do
      kill(ctx, @snowstalker)
      [{id, _, _} | _] = drops(ctx)

      :sys.replace_state(ctx.pid, fn state ->
        entry = state.loot.drops[id]

        %{
          state
          | loot: %{
              state.loot
              | drops: %{id => %{entry | drop: %{entry.drop | item_id: @ore, count: 5}}}
            }
        }
      end)

      id
    end

    # A hand-in that its writer has not stored yet (`Zone.PendingSaves`). The function returned is the writer's answer.
    defp save_under_way(ctx) do
      ref = make_ref()
      since = System.monotonic_time(:millisecond)

      save = %{
        ref: ref,
        what: "a hand-in",
        since: since,
        finish: fn state, _answer -> state end,
        held: []
      }

      :sys.replace_state(ctx.pid, &Map.put(&1, :saving, %{ctx.guid => save}))
      fn -> send(ctx.pid, {:saved, ctx.guid, ref, {:ok, nil}}) end
    end
  end

  test "a kill drops no quest's starting item while the bags cannot be read; the next one does",
       ctx do
    DbInventory.items_changed([ctx.cid])
    database_away(ctx)
    kill(ctx, @starter_creature)
    goes_on(ctx)

    database_back(ctx)
    assert held(ctx) == []
    kill(ctx, @starter_creature)
    goes_on(ctx)
    assert @starter_item in held(ctx)
  end

  describe "an item a spell gives" do
    # (No item was made in this zone yet: it has no ids for new ones at hand.)
    for {what, forget} <- [
          {"the bags can be read", true},
          {"it can have an id, the bags in memory", false}
        ] do
      @tag forget: forget
      test "comes once #{what}", ctx do
        if ctx.forget, do: DbInventory.items_changed([ctx.cid])
        comes_later(ctx)
      end
    end

    defp comes_later(ctx) do
      Application.put_env(:bezgelor_world, :database_retry_ms, 300)
      database_away(ctx)

      Instance.cast_spell(ctx.zone, ctx.guid, %{
        spell4_id: @item_spell,
        target_id: ctx.guid,
        user_initiated: false
      })

      goes_on(ctx)
      refute_received {:sent, :actor, :server_item_add, _}

      AwayDatabase.set(ctx.pid, Repo)
      assert_receive {:sent, :actor, :server_item_add, _}, 5_000
      :ok = WriteBehind.flush(ctx.cid)
      assert [_] = DbInventory.get_items(ctx.cid)
      refute_receive {:sent, :actor, :server_item_add, _}, 700
    end

    test "is saved by the writer, the bags in memory", ctx do
      # The zone keeps a few item ids at hand from an earlier item, the other player's.
      Instance.cast_spell(ctx.zone, ctx.other, %{
        spell4_id: @item_spell,
        target_id: ctx.other,
        user_initiated: false
      })

      assert_receive {:sent, :other, :server_item_add, _}, 5_000
      database_away(ctx)

      Instance.cast_spell(ctx.zone, ctx.guid, %{
        spell4_id: @item_spell,
        target_id: ctx.guid,
        user_initiated: false
      })

      goes_on(ctx)
      assert_received {:sent, :actor, :server_item_add, _}
      :ok = WriteBehind.flush(ctx.cid)
      assert [_] = DbInventory.get_items(ctx.cid)
    end
  end

  describe "what a zone only has to save (Stored.write/4)" do
    test "is told of once it is saved, with its result; one that fails is not", ctx do
      Application.put_env(:bezgelor_db, :write_behind, max_attempts: 1)
      on_exit(fn -> Application.delete_env(:bezgelor_db, :write_behind) end)
      # (Its writer starts with these settings.)
      cid = create_character!(ctx.account_id).id
      test = self()

      saved = fn result ->
        send(test, {:saved, result, PetCustomisations.flairs(cid), Repo.in_transaction?()})
      end

      Stored.write("a refused write", cid, fn -> {:error, :refused} end, saved)
      Stored.write("a flair", cid, fn -> PetCustomisations.unlock_flair(cid, @flair) end, saved)

      Stored.write(
        "the same flair",
        cid,
        fn -> PetCustomisations.unlock_flair(cid, @flair) end,
        saved
      )

      :ok = WriteBehind.flush(cid)

      assert_received {:saved, :ok, [@flair], false}
      assert_received {:saved, :already, [@flair], false}
      refute_received {:saved, _, _, _}
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  defp database_away(ctx) do
    :ok = WriteBehind.flush(ctx.cid)
    AwayDatabase.set(ctx.pid, ctx.away)
    Process.put(:zone, Process.monitor(ctx.pid))
    heard()
  end

  # The zone asks it again at once, whatever its last read did.
  defp database_back(ctx) do
    Application.put_env(:bezgelor_world, :database_retry_ms, 0)
    AwayDatabase.set(ctx.pid, Repo)
  end

  # Everything asked so far is done, and the zone with the other player in it is still there.
  defp goes_on(ctx) do
    ref = Process.get(:zone)

    # (From a process of its own: the call ends with the zone.)
    {:ok, _} = Task.start(fn -> Instance.get_entity(ctx.zone, ctx.other) end)

    # What a cast or a kill sets off comes by messages of its own.
    receive do
      {:DOWN, ^ref, :process, _, reason} ->
        flunk("the zone ended with everyone in it: #{why(reason)}")
    after
      600 -> assert {:ok, _} = Instance.get_entity(ctx.zone, ctx.other)
    end
  end

  defp why({%{__struct__: _} = error, stack}) when is_list(stack) do
    at =
      Enum.find(stack, fn {m, _, _, _} ->
        m != Repo and String.starts_with?(inspect(m), "Bezgelor")
      end)

    "#{Exception.message(error) |> String.slice(0, 60)} #{at && Exception.format_stacktrace_entry(at)}"
  end

  defp why(reason), do: inspect(reason, limit: 8)

  defp told(ctx, text) do
    goes_on(ctx)
    {:server_chat, data} = Delivery.encode(ServerChat.system(text))
    assert_received {:sent, :actor, :server_chat, ^data}
  end

  defp heard do
    receive do
      {:sent, _, _, _} -> heard()
      {:other, _, _} -> heard()
    after
      100 -> :ok
    end
  end

  defp eventually(fun) do
    Enum.find_value(1..100, false, fn _ -> fun.() || (Process.sleep(50) && nil) end)
  end

  defp info(ctx), do: :sys.get_state(ctx.pid).player_info[ctx.guid]
  defp pet(ctx), do: Map.get(info(ctx), :vanity_pet)

  # The items on the ground.
  defp drops(ctx) do
    for {_id, %{drop: %{kind: :item}} = entry} <- Enum.sort(:sys.get_state(ctx.pid).loot.drops),
        do: {entry.id, entry.drop.item_id, entry.drop.count}
  end

  defp held(ctx),
    do: ctx.cid |> Inventory.load() |> Inventory.items() |> Enum.map(& &1.item_id) |> Enum.sort()

  # (Not before the global cooldown of the cast before it is over.)
  defp cast(ctx, spell4_id, more \\ %{}) do
    request = Map.merge(%{spell4_id: spell4_id, tier: 1, target_id: 0, client_cast_id: 1}, more)

    assert eventually(fn ->
             Instance.cast_spell(ctx.zone, ctx.guid, request)
             info(ctx).caster.pending != %{}
           end)
  end

  # The ten seconds of the cast are over.
  defp finish_cast(ctx) do
    assert [cast_id] = Map.keys(info(ctx).caster.pending)
    send(ctx.pid, {:spell_execute, ctx.guid, cast_id})
  end

  defp cooldown(ctx, spell4_id),
    do:
      Map.get(
        Caster.remaining_cooldowns(info(ctx).caster, System.monotonic_time(:millisecond)),
        spell4_id,
        0
      )

  defp kill(ctx, creature_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @pos, ctx.world_id)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: creature_id,
              health: 30,
              max_health: 30,
              level: 10,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    # (From a process of its own: the call ends with the zone.)
    {:ok, task} =
      Task.start(fn -> CreatureManager.damage_creature(ctx.world_id, guid, ctx.guid, 100) end)

    ref = Process.monitor(task)
    assert_receive {:DOWN, ^ref, _, _, _}, 8_000
    true
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, tag, opcode, data})
          other -> send(test, {:other, tag, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, character) do
    guid = EntityId.player(character.id)

    player = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 10,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    map = %{
      id: character.id,
      account_id: character.account_id,
      name: character.name,
      race: 1,
      sex: 0,
      class: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: elem(zone, 0),
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone, player, map, conn)
    guid
  end
end
