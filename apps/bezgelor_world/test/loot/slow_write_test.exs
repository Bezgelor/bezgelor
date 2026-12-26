defmodule BezgelorWorld.Loot.SlowWriteTest do
  @moduledoc """
  bez-7pn: under disk pressure single writes took 0.4-2.6 s and loot reached the
  client 7 s after the Vacuum key, because the zone waited on each write before
  telling the client. Here every write to a player's bags, currencies and
  character row is made slow inside the database (a trigger that sleeps, in the
  test's sandbox transaction), and the loot, credit and experience packets must
  reach the client before the write that persists them finishes; once the
  character's writer is flushed, the database has them.

  The test's sandbox is one connection shared by every process, so a slow write
  holds it for every reader too (the dev server's pool has ten). Each step
  therefore starts with nothing queued (`WriteBehind.flush/1`) and times only
  its own write.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Loot.{DropLog, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @snowstalker 11_441
  @position {4125.596, -686.9635, -5246.481}
  # How long each slowed write takes.
  @slow_ms 1_500
  # ExpReason KillCreature
  @xp_reason_kill 2

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    DropLog.clear()
    store = Application.get_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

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

    world_id = 970_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "SlowWriteTest"})

    test = self()
    handler = "slow-write-test-#{inspect(self())}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :write_behind, :written],
      fn _event, _m, meta, _ -> send(test, {:written, meta.tag, meta.character_id, now()}) end,
      nil
    )

    on_exit(fn ->
      :telemetry.detach(handler)
      Application.put_env(:bezgelor_world, :quest_store, store)
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
      InstanceSupervisor.stop_instance(world_id, 1)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  defp now, do: System.monotonic_time(:millisecond)

  # Every insert or update of the character's bags, currencies and row sleeps. Only this character's:
  # the writers of earlier tests' players still run and retry (some have no character row, so each
  # attempt fails), and asleep in the trigger they would hold the one shared connection for this
  # test's reads.
  defp slow_disk!(cid) do
    Repo.query!("""
    CREATE OR REPLACE FUNCTION bez_test_slow_write() RETURNS trigger AS $$
    BEGIN PERFORM pg_sleep(#{@slow_ms / 1000}); RETURN NEW; END $$ LANGUAGE plpgsql
    """)

    # (Only the experience columns of the character row: other updates of it, the
    # last-online time of the friends list, stay fast.)
    for {table, events, id} <- [
          {"inventory_items", "INSERT OR UPDATE", "character_id"},
          {"character_currencies", "INSERT OR UPDATE", "character_id"},
          {"characters", "UPDATE OF total_xp, level", "id"}
        ] do
      Repo.query!("""
      CREATE TRIGGER bez_test_slow_#{table} BEFORE #{events} ON #{table}
      FOR EACH ROW WHEN (NEW.#{id} = #{cid}) EXECUTE FUNCTION bez_test_slow_write()
      """)
    end
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, tag, opcode, data, now()})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(zone, p) do
    c = p.character
    conn = connection(:a)

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: elem(zone, 0),
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone, entity, character, conn)
    %{guid: entity.guid, cid: c.id}
  end

  defp spawn_creature(world_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: @snowstalker,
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

    guid
  end

  defp drain do
    receive do
      {:sent, _, _, _, _} -> drain()
    after
      50 -> :ok
    end
  end

  # When the next `opcode` packet reached the client.
  defp sent_at(opcode, timeout \\ 5_000) do
    assert_receive {:sent, :a, ^opcode, _data, at}, timeout
    at
  end

  defp written_at(tag, cid, timeout \\ 10_000) do
    assert_receive {:written, ^tag, ^cid, at}, timeout
    at
  end

  test "loot, credits and experience reach the client before their slow writes finish", ctx do
    p = player("Slowdisk", level: 10)
    cid = p.character.id
    a = join(ctx.zone, p)
    creature = spawn_creature(ctx.world_id)

    kill = fn ->
      {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, creature, a.guid, 100)
    end

    kill.()
    :ok = WriteBehind.flush(cid)
    drain()

    slow_disk!(cid)
    flush_mailbox_written()
    drops = Instance.loot_list(ctx.pid).drops
    [cash] = Enum.filter(drops, &(&1.drop.kind == :cash))
    [gear] = Enum.filter(drops, &(&1.drop.source == :gear))
    gold_before = DbInventory.get_currency(cid, :gold)

    # Experience: the zone tells the client, the character row is written behind.
    asked = now()
    Instance.grant_xp(ctx.zone, a.guid, 250, @xp_reason_kill)
    told = sent_at(:server_experience_gained)
    assert told - asked < @slow_ms
    assert told < written_at(:character, cid)
    assert BezgelorDb.Characters.get_character(cid).total_xp >= 250

    # Credits: the new total is told at once.
    asked = now()
    Instance.loot(ctx.zone, a.guid, {:loot_item, cash.id})
    told = sent_at(:server_combat_reward)
    sent_at(:server_loot_grant)
    assert told - asked < @slow_ms
    assert told < written_at(:currency, cid)
    assert DbInventory.get_currency(cid, :gold) == gold_before + cash.drop.count

    # An item: ServerItemAdd (with the item's guid) before the row exists.
    asked = now()
    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    told = sent_at(:server_item_add)
    sent_at(:server_loot_grant)
    assert told - asked < @slow_ms
    assert told < written_at(:inventory, cid)
    assert Enum.any?(DbInventory.get_items(cid, :bag), &(&1.item_id == gear.drop.item_id))
  end

  test "a second pickup while the first is still being written builds on it", ctx do
    p = player("Stacker", level: 10)
    cid = p.character.id
    a = join(ctx.zone, p)

    for _ <- 1..2 do
      creature = spawn_creature(ctx.world_id)
      {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, creature, a.guid, 100)
    end

    :ok = WriteBehind.flush(cid)
    drain()
    items = Enum.filter(Instance.loot_list(ctx.pid).drops, &(&1.drop.kind == :item))
    assert length(items) == 4

    slow_disk!(cid)
    Instance.loot(ctx.zone, a.guid, :vacuum)

    # One packet per item: a new stack (ServerItemAdd), or, when both kills dropped
    # the same stackable junk, the second tops up the first's stack, which is
    # still only queued (ServerItemStackCountUpdate).
    told = for _ <- items, do: item_packet(10_000)
    stackable = Enum.filter(items, &BezgelorWorld.Inventory.item_info(&1.drop.item_id).stackable?)

    merges =
      length(stackable) - (stackable |> Enum.map(& &1.drop.item_id) |> Enum.uniq() |> length())

    assert Enum.count(told, &(&1 == :server_item_stack_count_update)) == merges

    # Each pickup after the first loaded the bags as the queued one left them
    # (the overlay), not as the database still had them: every item is stored,
    # each stack in its own slot.
    :ok = WriteBehind.flush(cid)
    bag = DbInventory.get_items(cid, :bag)
    assert length(bag) == 4 - merges
    assert bag |> Enum.map(& &1.slot) |> Enum.uniq() |> length() == length(bag)

    counts = fn rows ->
      Enum.reduce(rows, %{}, fn {id, n}, acc -> Map.update(acc, id, n, &(&1 + n)) end)
    end

    assert counts.(Enum.map(bag, &{&1.item_id, &1.quantity})) ==
             counts.(Enum.map(items, &{&1.drop.item_id, &1.drop.count}))
  end

  test "a top-up of a stack whose insert is still queued lands on that row" do
    # 7079: stackable junk (both kills of the test above drop it about one run in three).
    p = player("Topup", level: 10)
    cid = p.character.id
    slow_disk!(cid)

    {:ok, model} =
      BezgelorWorld.Inventory.create(BezgelorWorld.Inventory.load(cid), 7079, 1, :loot)

    {:ok, [%{guid: guid}]} =
      BezgelorWorld.Inventory.commit(model, write_behind: true, emit: false)

    {:ok, model} =
      BezgelorWorld.Inventory.create(BezgelorWorld.Inventory.load(cid), 7079, 1, :loot)

    assert {:ok, [%{guid: ^guid, stack_count: 2}]} =
             BezgelorWorld.Inventory.commit(model, write_behind: true, emit: false)

    :ok = WriteBehind.flush(cid)
    assert [%{id: ^guid, item_id: 7079, quantity: 2}] = DbInventory.get_items(cid, :bag)
  end

  # The opcode of the next item packet the client got (a new stack or a top-up).
  defp item_packet(timeout) do
    receive do
      {:sent, :a, opcode, _data, _at}
      when opcode in [:server_item_add, :server_item_stack_count_update] ->
        opcode
    after
      timeout -> flunk("no item packet within #{timeout} ms")
    end
  end

  defp flush_mailbox_written do
    receive do
      {:written, _, _, _} -> flush_mailbox_written()
    after
      0 -> :ok
    end
  end
end
