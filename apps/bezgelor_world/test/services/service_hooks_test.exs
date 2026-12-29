defmodule BezgelorWorld.Zone.ServiceHooksTest do
  @moduledoc """
  What the zone does for the services, driven with a hand-built zone state whose
  one player's connection is the test process: death and wear take durability
  (in a task, outside the zone) and tell the connection; a recall teleports to
  the bind point and starts the cooldown.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.{Accounts, CharacterServices, Characters, Realms, Repo, WriteBehind}
  alias BezgelorWorld.Durability.Wear
  alias BezgelorWorld.Zone.ServiceHooks

  @moduletag :database

  @chest 81_359
  @sword 81_346

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    {:ok, account} =
      Accounts.create_account(
        "hooks#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "Hooks", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Hook#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21
      })

    chest = put_item(character, @chest, 0)
    sword = put_item(character, @sword, 16)
    guid = BezgelorCore.EntityId.player(character.id)

    state = %{
      zone_id: 51,
      instance_id: 1,
      player_info: %{guid => %{character: character, connection: self()}},
      services: ServiceHooks.new()
    }

    {:ok, character: character, chest: chest, sword: sword, guid: guid, state: state}
  end

  defp put_item(character, item_id, slot) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: :equipped,
      bag_index: 0,
      slot: slot,
      quantity: 1,
      max_stack: 1
    })
    |> Repo.insert!()
  end

  # Packets the "connection" (this process) was sent, as {opcode, payload}.
  defp sent(timeout \\ 500) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}} -> [{opcode, payload} | sent(timeout)]
    after
      timeout -> []
    end
  end

  defp durability(item), do: Repo.get(InventoryItem, item.id).durability

  test "a death takes 5% of every durable item and says so", ctx do
    ServiceHooks.died(ctx.state, ctx.guid)
    packets = sent()

    assert [:server_item_durability_update, :server_item_durability_update, :server_combat_log] =
             Enum.map(packets, &elem(&1, 0))

    assert durability(ctx.chest) == 95
    assert durability(ctx.sword) == 95
  end

  test "hits taken wear the armor, one piece per N hits", ctx do
    n = Wear.hits_per_percent()

    state =
      Enum.reduce(1..(n - 1), ctx.state, fn _, state -> ServiceHooks.took_hit(state, ctx.guid) end)

    assert sent(100) == []
    assert durability(ctx.chest) == 100

    state = ServiceHooks.took_hit(state, ctx.guid)
    assert [{:server_item_durability_update, payload}] = sent()
    assert <<id::little-64, _::little-float-32>> = payload
    assert id == ctx.chest.id
    assert durability(ctx.chest) == 99
    assert durability(ctx.sword) == 100
    assert state.services.wear[ctx.guid].taken == 0
  end

  test "hits dealt wear the weapon", ctx do
    n = Wear.hits_per_percent()
    Enum.reduce(1..n, ctx.state, fn _, state -> ServiceHooks.dealt_hit(state, ctx.guid) end)

    assert [{:server_item_durability_update, payload}] = sent()
    assert <<id::little-64, _::little-float-32>> = payload
    assert id == ctx.sword.id
    assert durability(ctx.sword) == 99
    assert durability(ctx.chest) == 100
  end

  test "leaving forgets the wear counters; strangers are ignored", ctx do
    state = ServiceHooks.took_hit(ctx.state, ctx.guid)
    assert state.services.wear[ctx.guid].taken == 1
    assert ServiceHooks.left(state, ctx.guid).services.wear == %{}
    assert ServiceHooks.took_hit(ctx.state, 12_345) == ctx.state
    assert ServiceHooks.left(%{}, ctx.guid) == %{}
  end

  test "a recall teleports to the bind point and starts the cooldown", ctx do
    :ok = CharacterServices.set_bind_point(ctx.character.id, 21)
    ServiceHooks.recall(ctx.state, ctx.guid)

    # Thayd's terminal is at 4261.58, -810.838, -2211.159; the player arrives at the
    # WorldLocation2 row beside it (15408, in WorldZone 2550), on the platform.
    assert_receive {:teleport_to, %{world_id: 51, zone_id: 2550, position: {x, y, z}}}
    assert_in_delta x, 4260.87, 0.01
    assert_in_delta y, -809.87, 0.01
    assert_in_delta z, -2207.74, 0.01

    :ok = WriteBehind.flush(ctx.character.id)
    ready = CharacterServices.get(ctx.character.id).recall_ready_at
    assert DateTime.diff(ready, DateTime.utc_now()) in 1195..1200
  end

  test "a recall without a bind point stays put and says why", ctx do
    ServiceHooks.recall(ctx.state, ctx.guid)
    refute_received {:teleport_to, _}
    assert [{:server_chat, _}] = sent()
    assert CharacterServices.get(ctx.character.id).recall_ready_at == nil
  end

  test "a dead player can't recall and loses no cooldown", ctx do
    :ok = CharacterServices.set_bind_point(ctx.character.id, 21)
    info = ctx.state.player_info[ctx.guid]
    state = put_in(ctx.state, [:player_info, ctx.guid], Map.put(info, :ghost, %{guid: 1}))

    ServiceHooks.recall(state, ctx.guid)
    refute_received {:teleport_to, _}
    assert [{:server_chat, _}] = sent()
    assert CharacterServices.get(ctx.character.id).recall_ready_at == nil
  end
end
